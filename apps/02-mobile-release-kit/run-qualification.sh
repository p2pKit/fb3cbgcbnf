#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 16 — verify PR #71 (#70 fix) on
# xtool 9944ec859ee5: structural `xtool sign --verify` for ad-hoc signatures and
# UDIF `.dmg` signatures.
#
# Cases (each prints the exact exit code and the verifier output):
#   A  .app  ad-hoc            (was: CMS error)
#   B  .app  self-signed + hardened runtime   (regression guard, passed in #67)
#   C  .dmg  ad-hoc            (was: "only works on Mach-O binaries")
#   D  bare Mach-O ad-hoc      (was: CMS error)
#   E  iOS .app ad-hoc         (was: CMS error)

set -uo pipefail

: "${EVIDENCE_DIR:?EVIDENCE_DIR is required}"
: "${WORK_DIR:?WORK_DIR is required}"
: "${XCODE_APP_DIR:?XCODE_APP_DIR is required}"
: "${SWIFT_SDK_BUNDLE:?SWIFT_SDK_BUNDLE is required}"
: "${APP_DIR:?APP_DIR is required}"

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

CERT="$WORK_DIR/signer"; mkdir -p "$CERT"
VERIFY="$APP_DIR/verify-codesign.py"

say "# Agent 02 — round 16: PR #71 (#70) verification — ad-hoc + DMG verify"
say ""

probe_sh P90_TOOLS "xtool revision" 60 'xtool --version; rcodesign --version 2>&1 | head -1'

probe_sh P91_BUILD "build the macOS probe .app" 900 '
    d="$WORK_DIR/probeapp"; rm -rf "$d"; mkdir -p "$d/Sources/ProbeKit"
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
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
    printf "version: 1\nbundleID: com.example.probekit\nproduct: ProbeKit\ninfoPath: Info.plist\n" > "$d/xtool.yml"
    cd "$d"
    xtool dev build --triple arm64-apple-macosx26.0 --configuration debug
    find . -maxdepth 4 -name "*.app" -print
'
APP_BUNDLE="$WORK_DIR/probeapp/xtool/ProbeKit.app"

probe_sh P92_A_ADHOC_APP "A: .app ad-hoc sign + --verify" 300 '
    app="'"$APP_BUNDLE"'"
    xtool sign "$app" --adhoc --verify; rc=$?
    echo "verify_exit=$rc"
    echo "--- independent inspection ---"
    python3 "'"$VERIFY"'" "$app" | tail -3
    exit $rc
'

probe_sh P93_B_SELFSIGNED "B: .app self-signed + hardened runtime + --verify (regression)" 600 '
    app="'"$APP_BUNDLE"'"
    cd "'"$CERT"'"
    [ -f cert.pem ] || openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 2 -nodes \
        -subj "/CN=MRK Qualification Test Signer/O=Qualification/C=US" \
        -addext "basicConstraints=critical,CA:false" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
    xtool sign "$app" --signing-cert cert.pem --signing-key key.pem --hardened-runtime --verify; rc=$?
    echo "verify_exit=$rc"
    exit $rc
'

probe_sh P94_C_ADHOC_DMG "C: .dmg ad-hoc sign + --verify" 600 '
    app="'"$APP_BUNDLE"'"
    dmg="'"$WORK_DIR"'/ProbeKit.dmg"
    cd "'"$WORK_DIR"'"
    xtool dmg "$app" --output "$dmg" --volume-name "ProbeKit" >/dev/null
    before=$(stat -c %s "$dmg")
    xtool sign "$dmg" --adhoc --verify; rc=$?
    after=$(stat -c %s "$dmg")
    echo "verify_exit=$rc dmg_delta=$((after - before))"
    echo "--- independent inspection ---"
    python3 "'"$VERIFY"'" "$dmg" | tail -4
    exit $rc
'

probe_sh P95_D_ADHOC_MACHO "D: bare Mach-O ad-hoc sign + --verify" 300 '
    bin="'"$APP_BUNDLE"'/Contents/MacOS/ProbeKit"
    xtool sign "$bin" --adhoc --verify; rc=$?
    echo "verify_exit=$rc"
    python3 "'"$VERIFY"'" "$bin" | grep -E "flags|adhoc|verdict"
    exit $rc
'

probe_sh P96_E_IOS "E: iOS .app ad-hoc sign + --verify" 900 '
    d="$WORK_DIR/probeios"; rm -rf "$d"; mkdir -p "$d/Sources/ProbeKit"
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
<key>CFBundleIdentifier</key><string>com.example.probeios</string>
<key>CFBundleName</key><string>ProbeIOS</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
</dict></plist>
PLIST
    printf "version: 1\nbundleID: com.example.probeios\nproduct: ProbeKit\ninfoPath: Info.plist\n" > "$d/xtool.yml"
    cd "$d"
    xtool dev build --triple arm64-apple-ios --configuration debug >/dev/null
    app=$(find . -maxdepth 4 -name "*.app" | head -1)
    xtool sign "$app" --adhoc --verify; rc=$?
    echo "verify_exit=$rc"
    exit $rc
'

say "## Matrix (exit codes)"
say ""
say "| case | probe | exit |"
say "| --- | --- | --- |"
for pair in "A .app ad-hoc:P92_A_ADHOC_APP" "B .app self-signed+hardened:P93_B_SELFSIGNED" "C .dmg ad-hoc:P94_C_ADHOC_DMG" "D Mach-O ad-hoc:P95_D_ADHOC_MACHO" "E iOS .app ad-hoc:P96_E_IOS"; do
    label=${pair%%:*}; id=${pair##*:}
    say "| $label | \`$id\` | $(rc_of "$id") |"
done
say ""
for id in P92_A_ADHOC_APP P93_B_SELFSIGNED P94_C_ADHOC_DMG P95_D_ADHOC_MACHO P96_E_IOS; do
    say "### $id (exit $(rc_of "$id"))"
    say '```'
    cat "$EVIDENCE_DIR/$id.log" 2>/dev/null
    say '```'
    say ""
done

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 16 complete: $(wc -l < "$PROBES") probes"
exit 0
