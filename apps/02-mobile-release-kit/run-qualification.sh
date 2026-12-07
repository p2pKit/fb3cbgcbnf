#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 11 — verify #44 (LaunchServices-valid macOS .app).
#
# Pinned xtool d3a10c399 (PR #45) claims: Contents/MacOS/<exec>, Contents/Info.plist,
# Contents/Resources/, Contents/Frameworks/, Contents/PkgInfo,
# @executable_path/../Frameworks rpath, LSMinimumSystemVersion, iOS-only keys stripped.
# This round verifies each claim on cmacosprobe and re-checks the iOS control.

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

say "# Agent 02 — round 11: #44 macOS bundle layout verification"
say ""

probe_sh P46_XTOOL_REV "provisioned xtool revision (expect d3a10c399)" 60 '
    xtool --version
'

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
        mkdir -p "$d/Resources"
        printf 'probe-resource\n' > "$d/Resources/probe.txt"
        cat > "$d/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.example.probekit</string>
<key>CFBundleName</key><string>ProbeKit</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
        printf "version: 1\nbundleID: com.example.probekit\nproduct: ProbeKit\ninfoPath: Info.plist\n" > "$d/xtool.yml"
    done
    echo probes-created
'

probe_sh P10_MACOS "xtool dev build --triple arm64-apple-macosx26.0 (#44 acceptance)" 900 '
    cd "$WORK_DIR/macosprobe"
    xtool dev build --triple arm64-apple-macosx26.0 --configuration debug
    echo "--- reported output ---"
    find . -maxdepth 4 -name "*.app" -print
'

probe_sh P52_MACOS_TREE "macOS .app tree and macOS layout requirements" 120 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 4 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "app=absent"; exit 0; }
    echo "app=${app#$WORK_DIR/}"
    echo "top_level:"; ls -1 "$app" | sed "s/^/  /"
    echo "tree_depth5:"
    find "$app" -maxdepth 5 | sed "s|$app|.|" | sort | head -40
    echo "has_Contents=$([ -d "$app/Contents" ] && echo yes || echo no)"
    echo "has_Contents_MacOS=$([ -d "$app/Contents/MacOS" ] && echo yes || echo no)"
    echo "has_Contents_Resources=$([ -d "$app/Contents/Resources" ] && echo yes || echo no)"
    echo "has_Contents_Frameworks=$([ -d "$app/Contents/Frameworks" ] && echo yes || echo no)"
    echo "has_Contents_Info_plist=$([ -f "$app/Contents/Info.plist" ] && echo yes || echo no)"
    echo "has_Contents_PkgInfo=$([ -f "$app/Contents/PkgInfo" ] && echo yes || echo no)"
    echo "root_info_plist_leaked=$([ -f "$app/Info.plist" ] && echo yes || echo no)"
    echo "root_exe_leaked=$([ -f "$app/ProbeKit" ] && echo yes || echo no)"
    echo "bundle_bytes=$(du -sb "$app" | cut -f1)"
    if [ -f "$app/Contents/PkgInfo" ]; then
        echo "PkgInfo_hex=$(od -An -tx1 "$app/Contents/PkgInfo" | tr -d " \n")"
        echo "PkgInfo_text=$(cat "$app/Contents/PkgInfo")"
    fi
'

probe_sh P53_MACOS_PLIST "Contents/Info.plist platform shaping" 120 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 4 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "app=absent"; exit 0; }
    plist="$app/Contents/Info.plist"
    [ -f "$plist" ] || { echo "Contents/Info.plist=absent"; exit 0; }
    python3 - "$plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
ios_only=["MinimumOSVersion","UIDeviceFamily","UILaunchScreen",
          "UISupportedInterfaceOrientations","UISupportedInterfaceOrientations~ipad"]
for k in ("CFBundleSupportedPlatforms","CFBundleExecutable","CFBundleIdentifier",
          "CFBundlePackageType","LSMinimumSystemVersion","DTSDKName","DTPlatformName",
          "LSRequiresIPhoneOS","UIRequiredDeviceCapabilities"):
    print(f"{k} = {d.get(k)!r}")
print("--- ios_only_keys_present =", [k for k in ios_only if k in d])
print("all_keys =", sorted(d.keys()))
PY
'

probe_sh P54_MACOS_EXEC "Contents/MacOS executable: Mach-O, platform, rpath" 180 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 4 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "app=absent"; exit 0; }
    exe=$(find "$app/Contents/MacOS" -maxdepth 1 -type f 2>/dev/null | head -1)
    [ -n "$exe" ] || { echo "no executable under Contents/MacOS"; exit 0; }
    echo "exe=${exe#$WORK_DIR/}"
    file "$exe"
    echo "bytes=$(stat -c %s "$exe")"
    echo "--- build version / header ---"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$exe" 2>/dev/null | grep -E "MH_MAGIC|filetype|platform|minos|sdk " | head -6
    echo "--- LC_RPATH ---"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$exe" 2>/dev/null | grep -A2 "LC_RPATH" | grep "path" || echo "(no LC_RPATH)"
    echo "--- dylibs (first 6) ---"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --dylibs-used "$exe" 2>/dev/null | head -6
'

probe_sh P56_BUNDLE_STRUCTURE "CFBundleExecutable resolves inside Contents/MacOS" 120 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 4 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "app=absent"; exit 0; }
    python3 - "$app" <<PY
import os,plistlib,sys
app=sys.argv[1]
plist=os.path.join(app,"Contents","Info.plist")
d=plistlib.load(open(plist,"rb"))
exe=d.get("CFBundleExecutable")
p=os.path.join(app,"Contents","MacOS",exe or "")
print("CFBundleExecutable =",exe)
print("executable_present =",os.path.isfile(p))
print("executable_mode =",oct(os.stat(p).st_mode & 0o777) if os.path.exists(p) else None)
print("layout_valid =", os.path.isdir(os.path.join(app,"Contents")) and os.path.isfile(plist) and os.path.isfile(p))
print("resources_dir =", os.path.isdir(os.path.join(app,"Contents","Resources")))
PY
'

probe_sh P55_IOS_CONTROL "iOS control: bundle, plist and layout unchanged" 900 '
    cd "$WORK_DIR/iosprobe"
    xtool dev build --triple arm64-apple-ios --configuration debug
    app=$(find . -maxdepth 4 -name "*.app" | head -1)
    echo "app=${app:-absent}"
    [ -n "$app" ] || exit 0
    echo "top_level:"; ls -1 "$app" | sed "s/^/  /"
    plist="$app/Info.plist"; [ -f "$plist" ] || plist="$app/Contents/Info.plist"
    python3 - "$plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleSupportedPlatforms","LSRequiresIPhoneOS","UIRequiredDeviceCapabilities","CFBundleExecutable"):
    print(f"{k} = {d.get(k)!r}")
PY
'

say "## xtool"
say '```'; cat "$EVIDENCE_DIR/P46_XTOOL_REV.log" 2>/dev/null; say '```'; say ""
say "## macOS build (#44 acceptance)"
say "**P10_MACOS** (exit $(rc_of P10_MACOS)):"
say '```'; last_lines P10_MACOS 6; say '```'; say ""
say "**Tree**:"
say '```'; cat "$EVIDENCE_DIR/P52_MACOS_TREE.log" 2>/dev/null; say '```'; say ""
say "**Info.plist**:"
say '```'; cat "$EVIDENCE_DIR/P53_MACOS_PLIST.log" 2>/dev/null; say '```'; say ""
say "**Executable**:"
say '```'; cat "$EVIDENCE_DIR/P54_MACOS_EXEC.log" 2>/dev/null; say '```'; say ""
say "**Structure**:"
say '```'; cat "$EVIDENCE_DIR/P56_BUNDLE_STRUCTURE.log" 2>/dev/null; say '```'; say ""
say "## iOS non-regression"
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

echo "round 11 complete: $(wc -l < "$PROBES") probes"
exit 0
