#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 12 — general Linux signing + zero-root .dmg.
#
# Pinned: xtool 01c30fb464 (PR #63) adds `xtool sign <path>` (adhoc / PEM cert+key /
# p12 / hardened runtime / verify) and `xtool dmg <app>` (xorriso HFS+ image wrapped
# in a pure-Swift Apple UDIF `koly` container with XML `blkx` + CRC-32).
#
# This round verifies, on ubuntu-24.04 with extract_macos_sdk=true:
#   P60  tool inventory (xtool, rcodesign, xorriso, openssl)
#   P61  macOS .app built by xtool
#   P62  `xtool sign --help` / `xtool dmg --help` contract
#   P63  ad-hoc sign + verify the .app (independent rcodesign verify too)
#   P64  ephemeral self-signed PEM cert/key + --hardened-runtime + verify (+ p12 path)
#   P65  zero-root `xtool dmg <app>`
#   P66  DMG structural verification: koly trailer, XML blkx, CRC-32, volume contents
#   P67  `xtool sign <dmg>` + verify
#   P68  the application's own Mach-O signed ad-hoc and with the test identity
#   P69  iOS control: ad-hoc signing of an iOS .app still works

set -uo pipefail

: "${EVIDENCE_DIR:?EVIDENCE_DIR is required}"
: "${WORK_DIR:?WORK_DIR is required}"
: "${XCODE_APP_DIR:?XCODE_APP_DIR is required}"
: "${SWIFT_SDK_BUNDLE:?SWIFT_SDK_BUNDLE is required}"
: "${APP_DIR:?APP_DIR is required}"

APP_REPO="https://github.com/Apdelrahman1911/mobile-release-kit.git"
APP_SHA="d0e72a06e565d689967f8839e026d40764ea881b"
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

platforms="$XCODE_APP_DIR/Contents/Developer/Platforms"
macos_sdk=$(find "$platforms" -maxdepth 5 -type d -name 'MacOSX*.sdk' 2>/dev/null | sort | head -1)
CERT="$WORK_DIR/signer"; mkdir -p "$CERT"

say "# Agent 02 — round 12: signing + zero-root .dmg (xtool 01c30fb464)"
say ""

###############################################################################
probe_sh P60_TOOLS "tool inventory" 120 '
    xtool --version
    echo "rcodesign=$(command -v rcodesign) $(rcodesign --version 2>&1 | head -1)"
    echo "xorriso=$(command -v xorriso) $(xorriso --version 2>&1 | head -1)"
    echo "openssl=$(openssl version)"
    echo "ld64=$(command -v ld64.lld) $(ld64.lld --version 2>&1 | head -1)"
'

probe_sh P61_BUILD_APP "build the macOS .app with xtool" 900 '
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

probe_sh P62_CLI_CONTRACT "xtool sign / dmg help" 120 '
    xtool sign --help 2>&1 | head -40
    echo "=================="
    xtool dmg --help 2>&1 | head -20
'

APP_BUNDLE="$WORK_DIR/probeapp/xtool/ProbeKit.app"

probe_sh P63_ADHOC "ad-hoc sign + verify the .app" 300 '
    app="'"$APP_BUNDLE"'"
    [ -d "$app" ] || { echo "app=absent"; exit 1; }
    xtool sign "$app" --adhoc --verify
    echo "--- independent rcodesign verify ---"
    rcodesign verify "$app" 2>&1 | tail -12
    echo "--- signature files ---"
    find "$app" -name "_CodeSignature" -o -name "CodeResources" | head
'

probe_sh P64_SELFSIGNED "ephemeral self-signed identity + hardened runtime + verify" 600 '
    set -eu
    cd "'"$CERT"'"
    openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 2 -nodes \
        -subj "/CN=MRK Qualification Test Signer/O=Qualification/C=US" \
        -addext "basicConstraints=critical,CA:false" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
    openssl pkcs12 -export -inkey key.pem -in cert.pem -out id.p12 -passout pass:test -name "MRK Test" 2>/dev/null
    echo "cert_subject=$(openssl x509 -in cert.pem -noout -subject | sed "s/^subject=//")"
    echo "cert_sha256=$(openssl x509 -in cert.pem -noout -fingerprint -sha256 | cut -d= -f2)"
    app="'"$APP_BUNDLE"'"
    xtool sign "$app" --signing-cert cert.pem --signing-key key.pem --hardened-runtime --verify
    echo "--- independent rcodesign verify ---"
    rcodesign verify "$app" 2>&1 | tail -12
    echo "--- hardened runtime flag (CS_RUNTIME) ---"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$app/Contents/MacOS/ProbeKit" 2>/dev/null | grep -A3 "LC_CODE_SIGNATURE" | head -5
    rcodesign print-signature-info "$app" 2>/dev/null | grep -iE "flags|runtime|identifier|team" | head -8 || true
    echo "--- p12 path ---"
    xtool sign "$app" --p12 id.p12 --p12-password test --verify
'

probe_sh P65_DMG "zero-root xtool dmg" 600 '
    app="'"$APP_BUNDLE"'"
    [ -d "$app" ] || { echo "app=absent"; exit 1; }
    cd "'"$WORK_DIR"'"
    id -u
    xtool dmg "$app" --output "'"$WORK_DIR"'/ProbeKit.dmg" --volume-name "ProbeKit"
    ls -l "'"$WORK_DIR"'/ProbeKit.dmg"
    file "'"$WORK_DIR"'/ProbeKit.dmg" 2>/dev/null || true
'

probe_sh P66_DMG_VERIFY "UDIF structure: koly, XML blkx, CRC-32, volume contents" 600 '
    dmg="'"$WORK_DIR"'/ProbeKit.dmg"
    raw="'"$WORK_DIR"'/dmg-fork.img"
    [ -f "$dmg" ] || { echo "dmg=absent"; exit 1; }
    python3 "'"$APP_DIR"'/verify-dmg.py" "$dmg" "$raw"
    echo "--- volume contents (xorriso) ---"
    xorriso -indev "$raw" -ls / 2>&1 | tail -15 || true
    echo "--- deep listing (symlinks/attributes) ---"
    xorriso -indev "$raw" -find / -exec lsdl 2>&1 | head -20 || true
    echo "--- Applications symlink target ---"
    xorriso -indev "$raw" -ls / 2>&1 | grep -i applications || echo "(not listed by -ls)"
    xorriso -indev "$raw" -find / -name Applications -exec lsdl 2>&1 | head -5 || true
    echo "--- app payload inside the image ---"
    xorriso -indev "$raw" -find / -name "ProbeKit*" 2>&1 | head -8 || true
'

probe_sh P67_DMG_SIGN "sign + verify the .dmg" 600 '
    dmg="'"$WORK_DIR"'/ProbeKit.dmg"
    [ -f "$dmg" ] || { echo "dmg=absent"; exit 1; }
    xtool sign "$dmg" --adhoc --verify
    echo "--- rcodesign verify ---"
    rcodesign verify "$dmg" 2>&1 | tail -8 || true
'

###############################################################################
# The application's own Mach-O
###############################################################################
probe_sh APP_CLONE "clone app at pinned SHA" 600 '
    set -eu
    rm -rf "$WORK_DIR/app"; git init -q "$WORK_DIR/app"
    git -C "$WORK_DIR/app" remote add origin "'"$APP_REPO"'"
    git -C "$WORK_DIR/app" -c protocol.version=2 fetch -q --depth 1 origin "'"$APP_SHA"'"
    git -C "$WORK_DIR/app" checkout -q --detach FETCH_HEAD
    git -C "$WORK_DIR/app" rev-parse HEAD
'
APP="$WORK_DIR/app"
cat > "$WORK_DIR/clang-darwin" <<EOF
#!/usr/bin/env bash
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" \\
     -fuse-ld=lld --ld-path="$SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld" "\$@"
EOF
chmod +x "$WORK_DIR/clang-darwin"

probe_sh P13_RUSTUP "rustc 1.98.1 + aarch64-apple-darwin" 600 '
    rustup toolchain install 1.98.1 --profile minimal --no-self-update
    rustup target add --toolchain 1.98.1 aarch64-apple-darwin
'
probe_sh P15A_FRONTEND "build the React/Vite frontend" 900 '
    set -eu
    cd "'"$APP"'/desktop"
    npm ci --ignore-scripts --no-audit --no-fund
    npm run build
    test -f dist/index.html && echo dist-ok
'
probe_sh P68_APP_BINARY "build the app's macOS binary and sign it" 2400 '
    set -eu
    cd "'"$APP"'/desktop/src-tauri"
    export SDKROOT="'"$macos_sdk"'"
    export CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
        --bin mobile-release-kit-desktop --no-default-features \
        --features desktop-shell,custom-protocol --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    ls -l "$bin"; file "$bin"
    echo "--- ad-hoc sign + verify ---"
    xtool sign "$bin" --adhoc --verify
    echo "--- rcodesign verify ---"
    rcodesign verify "$bin" 2>&1 | tail -8
    echo "--- test identity + hardened runtime ---"
    xtool sign "$bin" --signing-cert "'"$CERT"'/cert.pem" --signing-key "'"$CERT"'/key.pem" \
        --hardened-runtime --verify
    echo "--- signature size ---"
    ls -l "$bin"
'

###############################################################################
# iOS control
###############################################################################
probe_sh P69_IOS_SIGN "iOS .app ad-hoc signing control" 900 '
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
    xtool sign "$app" --adhoc --verify
    rcodesign verify "$app" 2>&1 | tail -8
'

say "## Tools"
say '```'; cat "$EVIDENCE_DIR/P60_TOOLS.log" 2>/dev/null; say '```'; say ""
say "## CLI contract"
say '```'; last_lines P62_CLI_CONTRACT 22; say '```'; say ""
say "## Build"
say '**P61** (exit $(rc_of P61_BUILD_APP)):'
say '```'; last_lines P61_BUILD_APP 6; say '```'; say ""
say "## Ad-hoc signing"
say '**P63** (exit $(rc_of P63_ADHOC)):'
say '```'; cat "$EVIDENCE_DIR/P63_ADHOC.log" 2>/dev/null; say '```'; say ""
say "## Self-signed + hardened runtime"
say '**P64** (exit $(rc_of P64_SELFSIGNED)):'
say '```'; cat "$EVIDENCE_DIR/P64_SELFSIGNED.log" 2>/dev/null; say '```'; say ""
say "## DMG"
say '**P65** (exit $(rc_of P65_DMG)):'
say '```'; cat "$EVIDENCE_DIR/P65_DMG.log" 2>/dev/null; say '```'; say ""
say "**P66 structure** (exit $(rc_of P66_DMG_VERIFY)):"
say '```'; cat "$EVIDENCE_DIR/P66_DMG_VERIFY.log" 2>/dev/null; say '```'; say ""
say "**P67 dmg signing** (exit $(rc_of P67_DMG_SIGN)):"
say '```'; cat "$EVIDENCE_DIR/P67_DMG_SIGN.log" 2>/dev/null; say '```'; say ""
say "## Application binary signing"
say '**P68** (exit $(rc_of P68_APP_BINARY)):'
say '```'; last_lines P68_APP_BINARY 24; say '```'; say ""
say "## iOS control"
say '**P69** (exit $(rc_of P69_IOS_SIGN)):'
say '```'; last_lines P69_IOS_SIGN 12; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 12 complete: $(wc -l < "$PROBES") probes"
exit 0
