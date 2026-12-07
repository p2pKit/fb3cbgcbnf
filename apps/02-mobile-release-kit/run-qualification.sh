#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 15 — verify `xtool sign --verify` on bundles.
#
# Runner main @ 1b55527 pins xtool f2b975aa7388 (PR #67), which resolves
# Contents/MacOS/<CFBundleExecutable> before calling `rcodesign verify`.
#
# Matrix measured here (each row: sign, then `--verify`, then independent
# structural inspection via verify-codesign.py):
#   A  .app  ad-hoc
#   B  .app  self-signed PEM + hardened runtime (P64 scenario)
#   C  .app  self-signed PEM + hardened runtime + explicit --timestamp
#   D  .dmg  ad-hoc
#   E  Mach-O binary ad-hoc
#   F  iOS .app ad-hoc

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

say "# Agent 02 — round 15: xtool sign --verify matrix (xtool f2b975aa7388)"
say ""

probe_sh P80_TOOLS "xtool revision" 60 'xtool --version'

probe_sh P81_BUILD "build the macOS probe .app" 900 '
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

probe_sh P82_IDENTITY "ephemeral self-signed identity" 300 '
    set -eu
    cd "'"$CERT"'"
    openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 2 -nodes \
        -subj "/CN=MRK Qualification Test Signer/O=Qualification/C=US" \
        -addext "basicConstraints=critical,CA:false" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
    echo "cert_subject=$(openssl x509 -in cert.pem -noout -subject | sed "s/^subject=//")"
    echo "cert_sha256=$(openssl x509 -in cert.pem -noout -fingerprint -sha256 | cut -d= -f2)"
'

# --- A: ad-hoc bundle -------------------------------------------------------
probe_sh P83_VERIFY_ADHOC_APP "A: .app ad-hoc sign + --verify" 300 '
    app="'"$APP_BUNDLE"'"
    xtool sign "$app" --adhoc --verify; echo "verify_exit=$?"
    echo "--- independent inspection ---"
    python3 "'"$VERIFY"'" "$app" | tail -4
'

# --- B: self-signed + hardened runtime (P64 scenario) -----------------------
probe_sh P84_VERIFY_SELFSIGNED "B: .app self-signed + hardened runtime + --verify" 600 '
    app="'"$APP_BUNDLE"'"
    cd "'"$CERT"'"
    xtool sign "$app" --signing-cert cert.pem --signing-key key.pem --hardened-runtime --verify
    echo "verify_exit=$?"
    echo "--- independent inspection ---"
    python3 "'"$VERIFY"'" "$app" | tail -5
'

# --- C: + explicit TSA timestamp -------------------------------------------
probe_sh P85_VERIFY_TIMESTAMP "C: .app self-signed + hardened + --timestamp + --verify" 600 '
    app="'"$APP_BUNDLE"'"
    cd "'"$CERT"'"
    xtool sign "$app" --signing-cert cert.pem --signing-key key.pem --hardened-runtime --timestamp --verify
    echo "verify_exit=$?"
'

# --- D: dmg -----------------------------------------------------------------
probe_sh P86_VERIFY_DMG "D: .dmg ad-hoc sign + --verify" 600 '
    app="'"$APP_BUNDLE"'"
    dmg="'"$WORK_DIR"'/ProbeKit.dmg"
    cd "'"$WORK_DIR"'"
    xtool dmg "$app" --output "$dmg" --volume-name "ProbeKit" >/dev/null
    before=$(stat -c %s "$dmg")
    xtool sign "$dmg" --adhoc --verify; echo "verify_exit=$?"
    after=$(stat -c %s "$dmg")
    echo "dmg_delta=$((after - before))"
    echo "--- independent inspection ---"
    python3 "'"$VERIFY"'" "$dmg" | tail -6
'

# --- E: bare Mach-O ---------------------------------------------------------
probe_sh P87_VERIFY_MACHO "E: Mach-O binary ad-hoc sign + --verify" 300 '
    bin="'"$APP_BUNDLE"'/Contents/MacOS/ProbeKit"
    [ -f "$bin" ] || { echo "binary=absent"; exit 1; }
    xtool sign "$bin" --adhoc --verify; echo "verify_exit=$?"
    echo "--- independent inspection ---"
    python3 "'"$VERIFY"'" "$bin" | grep -E "signed|flags|adhoc|cms|verdict"
'

# --- F: iOS bundle ----------------------------------------------------------
probe_sh P88_VERIFY_IOS "F: iOS .app ad-hoc sign + --verify" 900 '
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
    [ -n "$app" ] || { echo "app=absent"; exit 1; }
    xtool sign "$app" --adhoc --verify; echo "verify_exit=$?"
    echo "--- independent inspection ---"
    python3 "'"$VERIFY"'" "$app" | tail -4
'

say "## Matrix"
say "| case | probe | exit |"
say "| --- | --- | --- |"
for pair in "A ad-hoc .app:P83_VERIFY_ADHOC_APP" "B self-signed+hardened .app:P84_VERIFY_SELFSIGNED" "C +timestamp .app:P85_VERIFY_TIMESTAMP" "D ad-hoc .dmg:P86_VERIFY_DMG" "E ad-hoc Mach-O:P87_VERIFY_MACHO" "F ad-hoc iOS .app:P88_VERIFY_IOS"; do
    label=${pair%%:*}; id=${pair##*:}
    say "| $label | \`$id\` | $(rc_of "$id") |"
done
say ""

for id in P83_VERIFY_ADHOC_APP P84_VERIFY_SELFSIGNED P85_VERIFY_TIMESTAMP P86_VERIFY_DMG P87_VERIFY_MACHO P88_VERIFY_IOS; do
    say "### $id (exit $(rc_of "$id"))"
    say '```'
    last_lines "$id" 14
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

echo "round 15 complete: $(wc -l < "$PROBES") probes"
exit 0
