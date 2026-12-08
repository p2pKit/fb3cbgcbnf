#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 17 — real Tauri .app/.dmg on Ubuntu.
#
# xtool 4ce75f63 (PR #78) adds `xtool tauri bundle`: assemble a LaunchServices-valid
# macOS .app from a cross-compiled Cargo binary plus tauri.conf.json, sign it, and
# wrap it in a zero-root .dmg — with zero application-source edits.
#
# This round builds the REAL `mobile-release-kit-desktop` for aarch64-apple-darwin,
# bundles it twice (ad-hoc and certificate-backed + hardened runtime), and asserts
# the bundle/plist/icon/dmg facts the platform claims.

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
    timeout --signal=TERM --kill-after=60 "$tmo" bash -c "$script" >"$log" 2>&1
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
VERIFY="$APP_DIR/verify-codesign.py"

say "# Agent 02 — round 17: real Tauri .app/.dmg on Ubuntu (xtool 4ce75f63)"
say ""

###############################################################################
probe_sh P100_TOOLS "tool inventory" 120 '
    xtool --version
    echo "rcodesign=$(command -v rcodesign) $(rcodesign --version 2>&1 | head -1)"
    echo "xorriso=$(command -v xorriso) $(xorriso --version 2>&1 | head -1)"
    openssl version
    xtool tauri bundle --help 2>&1 | head -25
'

probe_sh P101_CLONE "clone the application at the pinned SHA (read-only)" 600 '
    set -eu
    rm -rf "$WORK_DIR/app"; git init -q "$WORK_DIR/app"
    git -C "$WORK_DIR/app" remote add origin "'"$APP_REPO"'"
    git -C "$WORK_DIR/app" -c protocol.version=2 fetch -q --depth 1 origin "'"$APP_SHA"'"
    git -C "$WORK_DIR/app" checkout -q --detach FETCH_HEAD
    echo "head=$(git -C "$WORK_DIR/app" rev-parse HEAD)"
    echo "dirty=$(git -C "$WORK_DIR/app" status --porcelain | wc -l)"
'
APP="$WORK_DIR/app"

probe_sh P102_TOOLCHAIN "rustc 1.98.1 + Darwin target + frontend build" 1200 '
    set -eu
    rustup toolchain install 1.98.1 --profile minimal --no-self-update
    rustup target add --toolchain 1.98.1 aarch64-apple-darwin
    cd "'"$APP"'/desktop"
    npm ci --ignore-scripts --no-audit --no-fund
    npm run build
    test -f dist/index.html && echo dist-ok
'

probe_sh P103_CARGO_BUILD "cross-compile mobile-release-kit-desktop (aarch64-apple-darwin, debug)" 2400 '
    set -eu
    macos_sdk=$(find "'"$XCODE_APP_DIR"'/Contents/Developer/Platforms" -maxdepth 5 -type d -name "MacOSX*.sdk" | sort | head -1)
    echo "macos_sdk=$macos_sdk"
    [ -n "$macos_sdk" ] || { echo "no MacOSX*.sdk in the store"; exit 1; }
    cat > "$WORK_DIR/clang-darwin" <<EOF
#!/usr/bin/env bash
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" \\
     -fuse-ld=lld --ld-path="'"$SWIFT_SDK_BUNDLE"'/toolset/bin/ld64.lld" "\$@"
EOF
    chmod +x "$WORK_DIR/clang-darwin"
    cd "'"$APP"'/desktop/src-tauri"
    export SDKROOT="$macos_sdk" CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
        --bin mobile-release-kit-desktop --no-default-features \
        --features desktop-shell,custom-protocol --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    ls -l "$bin"; file "$bin"
'

BIN="$APP/desktop/src-tauri/target/aarch64-apple-darwin/debug/mobile-release-kit-desktop"

probe_sh P104_BUNDLE_ADHOC "xtool tauri bundle --dmg --adhoc --verify" 900 '
    set -u
    bin="'"$BIN"'"
    [ -f "$bin" ] || { echo "binary=absent"; exit 1; }
    out="'"$WORK_DIR"'/out-adhoc"; rm -rf "$out"; mkdir -p "$out"
    cd "'"$APP"'/desktop"
    xtool tauri bundle src-tauri --binary "$bin" --target aarch64-apple-darwin \
        --configuration debug --output "$out" --dmg --volume-name "Mobile Release Kit" \
        --adhoc --verify
    echo "--- output ---"
    ls -la "$out"
'

probe_sh P105_APP_INSPECT "assembled .app structure, plist, icon, executable" 300 '
    app="'"$WORK_DIR"'/out-adhoc/Mobile Release Kit.app"
    [ -d "$app" ] || { echo "app=absent"; find "'"$WORK_DIR"'/out-adhoc" -maxdepth 2; exit 1; }
    echo "--- tree ---"
    find "$app" -maxdepth 3 | sed "s|$app|.|" | sort | head -30
    echo "--- executable ---"
    exe=$(find "$app/Contents/MacOS" -maxdepth 1 -type f | head -1)
    echo "exe=${exe#$app}"
    stat -c "mode=%a size=%s" "$exe"
    file "$exe"
    echo "--- Info.plist ---"
    python3 - "$app/Contents/Info.plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleIdentifier","CFBundleShortVersionString","CFBundleVersion",
          "LSMinimumSystemVersion","CFBundleIconFile","CFBundlePackageType",
          "CFBundleExecutable","CFBundleName","CFBundleSupportedPlatforms"):
    print(f"{k} = {d.get(k)!r}")
PY
    echo "--- PkgInfo ---"
    [ -f "$app/Contents/PkgInfo" ] && { printf "pkg_info=%s hex=%s\n" "$(cat "$app/Contents/PkgInfo")" "$(od -An -tx1 "$app/Contents/PkgInfo" | tr -d " \n")"; } || echo "pkg_info=absent"
    echo "--- Resources ---"
    ls -l "$app/Contents/Resources" 2>/dev/null | head
    icns="$app/Contents/Resources/icon.icns"
    if [ -f "$icns" ]; then
        echo "icns_bytes=$(stat -c %s "$icns")"
        python3 - "$icns" <<PY
import struct,sys
d=open(sys.argv[1],"rb").read()
print("icns_magic=",d[0:4])
print("icns_declared_length=",struct.unpack(">I",d[4:8])[0],"actual=",len(d))
PY
    else
        echo "icon.icns=absent"
    fi
'

probe_sh P106_APP_SIGNATURE "independent signature inspection of the .app" 300 '
    app="'"$WORK_DIR"'/out-adhoc/Mobile Release Kit.app"
    python3 "'"$VERIFY"'" "$app"
    echo "--- explicit xtool sign --verify ---"
    xtool sign "$app" --verify; echo "verify_exit=$?"
'

probe_sh P107_DMG_INSPECT "assembled .dmg: koly, contents, /Applications, verify" 600 '
    dmg="'"$WORK_DIR"'/out-adhoc/Mobile Release Kit.dmg"
    [ -f "$dmg" ] || { echo "dmg=absent"; ls -la "'"$WORK_DIR"'/out-adhoc"; exit 1; }
    ls -l "$dmg"
    python3 "'"$APP_DIR"'/verify-dmg.py" "$dmg" "'"$WORK_DIR"'/dmg-app.img" | tail -14
    echo "--- volume contents ---"
    xorriso -indev "'"$WORK_DIR"'/dmg-app.img" -find / -exec lsdl 2>&1 | grep -E "Applications|Mobile Release Kit|Contents/MacOS" | head -12
    echo "--- xtool sign --verify (dmg) ---"
    xtool sign "$dmg" --verify; echo "verify_exit=$?"
'

probe_sh P108_CERT_IDENTITY "ephemeral self-signed identity" 300 '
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

probe_sh P109_BUNDLE_CERT "bundle + sign with identity, hardened runtime, TSA, --verify" 900 '
    set -u
    bin="'"$BIN"'"
    out="'"$WORK_DIR"'/out-cert"; rm -rf "$out"; mkdir -p "$out"
    cd "'"$APP"'/desktop"
    xtool tauri bundle src-tauri --binary "$bin" --target aarch64-apple-darwin \
        --configuration debug --output "$out" --dmg --volume-name "Mobile Release Kit" \
        --signing-cert "'"$CERT"'/cert.pem" --signing-key "'"$CERT"'/key.pem" \
        --hardened-runtime --timestamp --verify
    echo "bundler_exit=$?"
    ls -la "$out"
'

probe_sh P110_CERT_INSPECT "certificate-backed .app/.dmg inspection and verify" 600 '
    app="'"$WORK_DIR"'/out-cert/Mobile Release Kit.app"
    dmg="'"$WORK_DIR"'/out-cert/Mobile Release Kit.dmg"
    [ -d "$app" ] || { echo "app=absent"; exit 1; }
    echo "--- app signature ---"
    python3 "'"$VERIFY"'" "$app" | grep -E "identifier|flags|adhoc|hardened|cms|cdhash|verdict"
    echo "--- explicit verify (app) ---"
    xtool sign "$app" --verify; echo "app_verify_exit=$?"
    if [ -f "$dmg" ]; then
        echo "--- dmg ---"
        ls -l "$dmg"
        python3 "'"$APP_DIR"'/verify-dmg.py" "$dmg" "'"$WORK_DIR"'/dmg-cert.img" | tail -8
        xtool sign "$dmg" --verify; echo "dmg_verify_exit=$?"
    else
        echo "dmg=absent"
    fi
'

say "## Tool inventory"
say '```'; last_lines P100_TOOLS 16; say '```'; say ""
say "## Build"
say "**P101** (exit $(rc_of P101_CLONE)):"
say '```'; cat "$EVIDENCE_DIR/P101_CLONE.log" 2>/dev/null; say '```'; say ""
say "**P103 cargo** (exit $(rc_of P103_CARGO_BUILD)):"
say '```'; last_lines P103_CARGO_BUILD 6; say '```'; say ""
say "## Ad-hoc bundle"
say "**P104** (exit $(rc_of P104_BUNDLE_ADHOC)):"
say '```'; cat "$EVIDENCE_DIR/P104_BUNDLE_ADHOC.log" 2>/dev/null; say '```'; say ""
say "**P105 app inspect**:"
say '```'; cat "$EVIDENCE_DIR/P105_APP_INSPECT.log" 2>/dev/null; say '```'; say ""
say "**P106 signature**:"
say '```'; cat "$EVIDENCE_DIR/P106_APP_SIGNATURE.log" 2>/dev/null; say '```'; say ""
say "**P107 dmg**:"
say '```'; cat "$EVIDENCE_DIR/P107_DMG_INSPECT.log" 2>/dev/null; say '```'; say ""
say "## Certificate-backed bundle"
say "**P109** (exit $(rc_of P109_BUNDLE_CERT)):"
say '```'; cat "$EVIDENCE_DIR/P109_BUNDLE_CERT.log" 2>/dev/null; say '```'; say ""
say "**P110 inspect**:"
say '```'; cat "$EVIDENCE_DIR/P110_CERT_INSPECT.log" 2>/dev/null; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 17 complete: $(wc -l < "$PROBES") probes"
exit 0
