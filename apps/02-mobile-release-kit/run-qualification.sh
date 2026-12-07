#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 10 — verify #39 (macOS .app assembly).
#
# xtool ce76264829ca (PR #40 / eeb1eba1) claims the Swift Build product path for a
# macOS triple now resolves to out/Products/<Config>, so `xtool dev build --triple
# arm64-apple-macosx26.0` should produce a .app bundle. This round verifies:
#   P52  the bundle exists and its full tree/layout
#   P53  Info.plist platform keys (CFBundleSupportedPlatforms, LSRequiresIPhoneOS, …)
#   P54  the executable is a macOS Mach-O with LC_BUILD_VERSION platform macos
#   P55  iOS control still produces a proper iOS bundle (no regression)

set -uo pipefail

: "${EVIDENCE_DIR:?EVIDENCE_DIR is required}"
: "${WORK_DIR:?WORK_DIR is required}"
: "${XCODE_APP_DIR:?XCODE_APP_DIR is required}"
: "${SWIFT_SDK_BUNDLE:?SWIFT_SDK_BUNDLE is required}"
: "${APP_DIR:?APP_DIR is required}"

LLVM_HOME="${LLVM_HOME:-/usr/lib/llvm-20}"
START_EPOCH=$(date +%s)

mkdir -p "$EVIDENCE_DIR" "$WORK_DIR"
PROBES="$EVIDENCE_DIR/probes.tsv"; : > "$PROBES"
SUMMARY="$EVIDENCE_DIR/SUMMARY.md"; : > "$SUMMARY"; : > "$SUMMARY.probes"
say() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }
probe_sh() {
    local id=$1 desc=$2 tmo=$3 script=$4
    local log="$EVIDENCE_DIR/$id.log" start end rc
    start=$(date +%s)
    timeout --signal=TERM --kill-after=30 "$tmo" bash -c "$script" >"$log" 2>&1
    rc=$?; end=$(date +%s)
    printf '%s\t%s\t%s\t%s\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$PROBES"
    printf '| `%s` | %s | %ss | %s |\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$SUMMARY.probes"
    return 0
}
last_lines() { tail -n "${2:-12}" "$EVIDENCE_DIR/$1.log" 2>/dev/null || true; }
rc_of() { awk -F'\t' -v k="$1" '$1==k{print $2}' "$PROBES" | tail -1; }

say "# Agent 02 — round 10: #39 macOS .app verification"
say ""

probe_sh P46_XTOOL_REV "provisioned xtool revision (expect ce76264829ca)" 60 '
    xtool --version
    command -v xtool
'

probe_sh P45_LD64_QUICK "ld64.lld on PATH still resolves to LLD 21" 60 '
    command -v ld64.lld && ld64.lld --version 2>&1 | head -1
'

###############################################################################
# Probe packages (library product + @main, macOS and iOS variants)
###############################################################################
probe_sh P10_SETUP "create macOS and iOS SwiftPM probes" 120 '
    for name in macosprobe iosprobe; do
        d="$WORK_DIR/$name"; mkdir -p "$d/Sources/ProbeKit"
        cat > "$d/Package.swift" <<SWIFT
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "ProbeKit",
    products: [.library(name: "ProbeKit", targets: ["ProbeKit"])],
    targets: [.target(name: "ProbeKit", path: "Sources/ProbeKit")]
)
SWIFT
        cat > "$d/Sources/ProbeKit/Probe.swift" <<SWIFT
import Foundation

@main
struct ProbeApp {
    static func main() { print("probe") }
}
SWIFT
        cat > "$d/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.example.probekit</string>
<key>CFBundleName</key><string>ProbeKit</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
</dict></plist>
PLIST
        printf "version: 1\nbundleID: com.example.probekit\nproduct: ProbeKit\ninfoPath: Info.plist\n" > "$d/xtool.yml"
    done
    echo probes-created
'

probe_sh P10_MACOS "xtool dev build --triple arm64-apple-macosx26.0 (#39 acceptance)" 900 '
    cd "$WORK_DIR/macosprobe"
    xtool dev build --triple arm64-apple-macosx26.0 --configuration debug
    echo "--- reported output ---"
    find . -maxdepth 4 -name "*.app" -print
'

probe_sh P52_MACOS_TREE "macOS .app existence and layout" 120 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 4 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "app=absent"; exit 0; }
    echo "app=${app#$WORK_DIR/}"
    echo "top_level:"; ls -1 "$app" | sed "s/^/  /"
    echo "tree_depth4:"
    find "$app" -maxdepth 4 | sed "s|$app|.|" | sort | head -40
    echo "has_Contents=$([ -d "$app/Contents" ] && echo yes || echo no)"
    echo "exe_at_root=$([ -x "$app/ProbeKit" ] && echo yes || echo no)"
    echo "exe_in_Contents_MacOS=$([ -x "$app/Contents/MacOS/ProbeKit" ] && echo yes || echo no)"
    echo "contents_info_plist=$([ -f "$app/Contents/Info.plist" ] && echo yes || echo no)"
    echo "root_info_plist=$([ -f "$app/Info.plist" ] && echo yes || echo no)"
    echo "pkg_info=$([ -f "$app/Contents/PkgInfo" ] && echo yes || echo no)"
    echo "bundle_bytes=$(du -sb "$app" | cut -f1)"
'

probe_sh P53_MACOS_PLIST "macOS Info.plist platform keys" 120 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 4 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "app=absent"; exit 0; }
    plist="$app/Contents/Info.plist"; [ -f "$plist" ] || plist="$app/Info.plist"
    echo "plist=${plist#$WORK_DIR/}"
    python3 - "$plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleSupportedPlatforms","LSRequiresIPhoneOS","UIRequiredDeviceCapabilities",
          "CFBundleExecutable","CFBundleIdentifier","CFBundlePackageType","CFBundleName",
          "LSMinimumSystemVersion","DTSDKName","DTPlatformName","BuildMachineOSBuild"):
    print(f"{k} = {d.get(k)!r}")
print("all_keys =", sorted(d.keys()))
PY
'

probe_sh P54_MACOS_EXEC "the packaged executable is a macOS Mach-O" 180 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 4 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "app=absent"; exit 0; }
    exe=""
    for c in "$app/Contents/MacOS/ProbeKit" "$app/ProbeKit"; do [ -f "$c" ] && exe="$c" && break; done
    [ -n "$exe" ] || { echo "executable=absent"; find "$app" -type f -perm -u+x | head -5; exit 0; }
    echo "executable=${exe#$WORK_DIR/}"
    file "$exe"
    echo "bytes=$(stat -c %s "$exe")"
    echo "--- LC_BUILD_VERSION / mach header ---"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$exe" 2>/dev/null | grep -E "MH_MAGIC|filetype|platform|minos|sdk |LC_BUILD_VERSION" | head -8
    echo "--- dylibs (first 8) ---"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --dylibs-used "$exe" 2>/dev/null | head -8
'

probe_sh P55_IOS_CONTROL "iOS control: bundle exists with iOS platform keys" 900 '
    cd "$WORK_DIR/iosprobe"
    xtool dev build --triple arm64-apple-ios --configuration debug
    app=$(find . -maxdepth 4 -name "*.app" | head -1)
    echo "app=${app:-absent}"
    [ -n "$app" ] || exit 0
    ls -1 "$app" | sed "s/^/  /"
    plist="$app/Info.plist"; [ -f "$plist" ] || plist="$app/Contents/Info.plist"
    python3 - "$plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleSupportedPlatforms","LSRequiresIPhoneOS","UIRequiredDeviceCapabilities","CFBundleExecutable"):
    print(f"{k} = {d.get(k)!r}")
PY
'

say "## xtool"
say '```'; cat "$EVIDENCE_DIR/P46_XTOOL_REV.log" "$EVIDENCE_DIR/P45_LD64_QUICK.log" 2>/dev/null; say '```'; say ""

say "## macOS build (#39 acceptance)"
say "**P10_MACOS** (exit $(rc_of P10_MACOS)):"
say '```'; last_lines P10_MACOS 10; say '```'; say ""
say "**Bundle layout**:"
say '```'; cat "$EVIDENCE_DIR/P52_MACOS_TREE.log" 2>/dev/null; say '```'; say ""
say "**Info.plist**:"
say '```'; cat "$EVIDENCE_DIR/P53_MACOS_PLIST.log" 2>/dev/null; say '```'; say ""
say "**Executable**:"
say '```'; cat "$EVIDENCE_DIR/P54_MACOS_EXEC.log" 2>/dev/null; say '```'; say ""

say "## iOS non-regression"
say "**P55_IOS_CONTROL** (exit $(rc_of P55_IOS_CONTROL)):"
say '```'; cat "$EVIDENCE_DIR/P55_IOS_CONTROL.log" 2>/dev/null; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 10 complete: $(wc -l < "$PROBES") probes"
exit 0
