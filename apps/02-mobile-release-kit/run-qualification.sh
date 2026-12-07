#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 14 — finish the signing/DMG verification.
#
# Round 13 established, with independent structural checks:
#   * ad-hoc + self-signed/hardened signing of a macOS .app  -> PASS
#   * the application's real 239 MB Mach-O signed ad-hoc and with the test
#     identity + hardened runtime (flags 0x2 / 0x10000, CMS present)  -> PASS
#   * zero-root .dmg with valid koly/CRC-32/blkx and /Applications symlink -> PASS
#   * `xtool sign --verify` on bundle/DMG/ad-hoc Mach-O -> fails (rcodesign)
# Round 14 closes three loose ends:
#   P76  the DMG signature blob location (between XML and the koly trailer)
#   P77  the `--p12` identity path with a legacy-format PKCS#12
#   P78  iOS bundle CodeResources at the bundle root (verifier coverage)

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

say "# Agent 02 — round 14: DMG signature placement, p12 identity, iOS CodeResources"
say ""

probe_sh P76A_BUILD "build the macOS probe .app" 900 '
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

probe_sh P76_DMG_SIGNATURE "DMG signature blob placement and DER structure" 600 '
    app="'"$APP_BUNDLE"'"
    dmg="'"$WORK_DIR"'/ProbeKit.dmg"
    [ -d "$app" ] || { echo "app=absent"; exit 1; }
    cd "'"$WORK_DIR"'"
    xtool dmg "$app" --output "$dmg" --volume-name "ProbeKit" >/dev/null
    before=$(stat -c %s "$dmg")
    xtool sign "$dmg" --adhoc
    after=$(stat -c %s "$dmg")
    echo "dmg_bytes_before=$before after=$after delta=$((after - before))"
    python3 "'"$VERIFY"'" "$dmg"
    echo "--- raw bytes around the signature ---"
    python3 - "$dmg" <<PY
import struct,sys
d=open(sys.argv[1],"rb").read()
t=len(d)-512
xml_off=struct.unpack(">Q", d[t+216:t+224])[0]
xml_len=struct.unpack(">Q", d[t+224:t+232])[0]
gap_start=xml_off+xml_len
print(f"xml_end={gap_start} trailer_at={t} gap={t-gap_start}")
sig=d[gap_start:t]
print(f"signature_head={sig[:16].hex()} tail={sig[-8:].hex()}")
PY
'

probe_sh P77_P12 "PKCS#12 identity path (legacy encoding)" 600 '
    set -u
    cd "'"$CERT"'"
    [ -f cert.pem ] || openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 2 -nodes \
        -subj "/CN=MRK Qualification Test Signer/O=Qualification/C=US" \
        -addext "basicConstraints=critical,CA:false" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
    echo "openssl=$(openssl version)"
    echo "--- modern (AES/PBES2) p12 ---"
    openssl pkcs12 -export -inkey key.pem -in cert.pem -out modern.p12 -passout pass:test -name "MRK Test" 2>/dev/null
    xtool sign "'"$APP_BUNDLE"'" --p12 modern.p12 --p12-password test; echo "modern_p12_exit=$?"
    echo "--- legacy (RC2/3DES) p12 ---"
    openssl pkcs12 -export -legacy -inkey key.pem -in cert.pem -out legacy.p12 -passout pass:test -name "MRK Test" 2>/dev/null || echo "legacy_export_unavailable"
    if [ -f legacy.p12 ]; then
        xtool sign "'"$APP_BUNDLE"'" --p12 legacy.p12 --p12-password test; echo "legacy_p12_exit=$?"
        python3 "'"$VERIFY"'" "'"$APP_BUNDLE"'" | grep -E "identifier|flags|hardened|adhoc|cms|verdict"
    fi
'

probe_sh P78_IOS_CODERES "iOS bundle CodeResources at the bundle root" 900 '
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
    echo "app=${app:-absent}"
    [ -n "$app" ] || exit 1
    xtool sign "$app" --adhoc
    echo "--- bundle tree after signing ---"
    find "$app" -maxdepth 2 | sed "s|$app|.|" | sort
    python3 "'"$VERIFY"'" "$app"
'

say "## DMG signature placement"
say '**P76** (exit $(rc_of P76_DMG_SIGNATURE)):'
say '```'; cat "$EVIDENCE_DIR/P76_DMG_SIGNATURE.log" 2>/dev/null; say '```'; say ""
say "## p12 identity"
say '**P77** (exit $(rc_of P77_P12)):'
say '```'; cat "$EVIDENCE_DIR/P77_P12.log" 2>/dev/null; say '```'; say ""
say "## iOS CodeResources"
say '**P78** (exit $(rc_of P78_IOS_CODERES)):'
say '```'; cat "$EVIDENCE_DIR/P78_IOS_CODERES.log" 2>/dev/null; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 14 complete: $(wc -l < "$PROBES") probes"
exit 0
