#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 13 — signing verification independent of
# `xtool sign --verify` (which round 12 showed is broken for bundles, DMGs and
# ad-hoc Mach-O signatures).
#
# Round 12 results being confirmed/extended here:
#   * ad-hoc + self-signed/hardened signing of a macOS .app  -> worked
#   * `xtool sign --verify` on .app / .dmg / ad-hoc Mach-O   -> failed (rcodesign)
#   * zero-root .dmg with valid koly/CRC-32/blkx             -> worked
# This round signs each target without `--verify`, then inspects the resulting
# signature structures directly (verify-codesign.py): LC_CODE_SIGNATURE ->
# SuperBlob -> CodeDirectory (identifier, flags, CDHash) and CMS presence.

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

say "# Agent 02 — round 13: signing verification independent of rcodesign verify"
say ""

probe_sh P70_BUILD "build the macOS probe .app" 900 '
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

probe_sh P71_ADHOC_SIGN "ad-hoc sign the .app (no --verify) + independent inspection" 300 '
    app="'"$APP_BUNDLE"'"
    [ -d "$app" ] || { echo "app=absent"; exit 1; }
    xtool sign "$app" --adhoc
    echo "--- independent signature inspection ---"
    python3 "'"$VERIFY"'" "$app"
'

probe_sh P72_SELFSIGNED_SIGN "self-signed identity + hardened runtime (no --verify) + inspection" 600 '
    set -eu
    cd "'"$CERT"'"
    [ -f cert.pem ] || openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 2 -nodes \
        -subj "/CN=MRK Qualification Test Signer/O=Qualification/C=US" \
        -addext "basicConstraints=critical,CA:false" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
    [ -f id.p12 ] || openssl pkcs12 -export -inkey key.pem -in cert.pem -out id.p12 \
        -passout pass:test -name "MRK Test" 2>/dev/null
    app="'"$APP_BUNDLE"'"
    xtool sign "$app" --signing-cert cert.pem --signing-key key.pem --hardened-runtime
    echo "--- independent signature inspection ---"
    python3 "'"$VERIFY"'" "$app"
    echo "--- p12 identity path ---"
    xtool sign "$app" --p12 id.p12 --p12-password test
    python3 "'"$VERIFY"'" "$app" | grep -E "identifier|flags|hardened|cms|verdict" || true
'

probe_sh P73_DMG "package + sign the .dmg (no --verify) + independent inspection" 600 '
    app="'"$APP_BUNDLE"'"
    dmg="'"$WORK_DIR"'/ProbeKit.dmg"
    cd "'"$WORK_DIR"'"
    xtool dmg "$app" --output "$dmg" --volume-name "ProbeKit"
    ls -l "$dmg"
    python3 "'"$APP_DIR"'/verify-dmg.py" "$dmg" "'"$WORK_DIR"'/dmg-fork.img" | tail -12
    echo "--- sign the dmg ---"
    before=$(stat -c %s "$dmg")
    xtool sign "$dmg" --adhoc
    after=$(stat -c %s "$dmg")
    echo "dmg_bytes_before=$before after=$after delta=$((after - before))"
    echo "--- independent dmg signature inspection ---"
    python3 "'"$VERIFY"'" "$dmg"
'

probe_sh P74A_CLONE "clone the application at the pinned SHA" 600 '
    set -eu
    rm -rf "$WORK_DIR/app"; git init -q "$WORK_DIR/app"
    git -C "$WORK_DIR/app" remote add origin "https://github.com/Apdelrahman1911/mobile-release-kit.git"
    git -C "$WORK_DIR/app" -c protocol.version=2 fetch -q --depth 1 origin \
        d0e72a06e565d689967f8839e026d40764ea881b
    git -C "$WORK_DIR/app" checkout -q --detach FETCH_HEAD
    git -C "$WORK_DIR/app" rev-parse HEAD
'
probe_sh P74B_TOOLCHAIN "rustc 1.98.1 + Darwin target + frontend build" 1200 '
    set -eu
    rustup toolchain install 1.98.1 --profile minimal --no-self-update
    rustup target add --toolchain 1.98.1 aarch64-apple-darwin
    cd "$WORK_DIR/app/desktop"
    npm ci --ignore-scripts --no-audit --no-fund
    npm run build
    test -f dist/index.html && echo dist-ok
'
probe_sh P74_APP_BINARY "build and sign the application's real Mach-O" 2400 '
    set -u
    macos_sdk=$(find "'"$XCODE_APP_DIR"'/Contents/Developer/Platforms" -maxdepth 5 -type d -name "MacOSX*.sdk" | sort | head -1)
    cat > "$WORK_DIR/clang-darwin" <<EOF
#!/usr/bin/env bash
exec /usr/lib/llvm-20/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" \\
     -fuse-ld=lld --ld-path="'"$SWIFT_SDK_BUNDLE"'/toolset/bin/ld64.lld" "\$@"
EOF
    chmod +x "$WORK_DIR/clang-darwin"
    cd "$WORK_DIR/app/desktop/src-tauri" || exit 1
    export SDKROOT="$macos_sdk" CC=/usr/lib/llvm-20/bin/clang CXX=/usr/lib/llvm-20/bin/clang++
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked --bin mobile-release-kit-desktop \
        --no-default-features --features desktop-shell,custom-protocol \
        --target aarch64-apple-darwin || { echo "cargo_build_failed"; exit 1; }
    bin=target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    echo "bytes=$(stat -c %s "$bin")"
    file "$bin"
    echo "--- ad-hoc sign ---"
    xtool sign "$bin" --adhoc
    python3 "'"$VERIFY"'" "$bin"
    echo "--- test identity + hardened runtime ---"
    xtool sign "$bin" --signing-cert "'"$CERT"'/cert.pem" --signing-key "'"$CERT"'/key.pem" --hardened-runtime
    python3 "'"$VERIFY"'" "$bin"
'

probe_sh P75_IOS "iOS .app ad-hoc sign + independent inspection" 900 '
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
    xtool dev build --triple arm64-apple-ios --configuration debug
    app=$(find . -maxdepth 4 -name "*.app" | head -1)
    echo "app=${app:-absent}"
    [ -n "$app" ] || exit 1
    xtool sign "$app" --adhoc
    python3 "'"$VERIFY"'" "$app"
'

say "## Ad-hoc .app"
say '**P71** (exit $(rc_of P71_ADHOC_SIGN)):'
say '```'; cat "$EVIDENCE_DIR/P71_ADHOC_SIGN.log" 2>/dev/null; say '```'; say ""
say "## Self-signed + hardened runtime .app"
say '**P72** (exit $(rc_of P72_SELFSIGNED_SIGN)):'
say '```'; cat "$EVIDENCE_DIR/P72_SELFSIGNED_SIGN.log" 2>/dev/null; say '```'; say ""
say "## DMG"
say '**P73** (exit $(rc_of P73_DMG)):'
say '```'; cat "$EVIDENCE_DIR/P73_DMG.log" 2>/dev/null; say '```'; say ""
say "## Application binary"
say '**P74** (exit $(rc_of P74_APP_BINARY)):'
say '```'; cat "$EVIDENCE_DIR/P74_APP_BINARY.log" 2>/dev/null; say '```'; say ""
say "## iOS control"
say '**P75** (exit $(rc_of P75_IOS)):'
say '```'; last_lines P75_IOS 14; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 13 complete: $(wc -l < "$PROBES") probes"
exit 0
