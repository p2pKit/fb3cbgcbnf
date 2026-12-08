#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 19 — verify #80 fix (PR #79, xtool ab23a29a).
#
# Both paths must now work with ZERO --config override and ZERO app-source edits:
#   P130  auto-discovery: `xtool tauri bundle src-tauri --target … --configuration debug
#         --dmg --adhoc --verify` (no --binary, no --config)
#   P133  explicit `--binary` + PEM identity + --hardened-runtime --timestamp --dmg --verify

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

CERT="$WORK_DIR/signer"; mkdir -p "$CERT"
VERIFY="$APP_DIR/verify-codesign.py"

say "# Agent 02 — round 19: #80 fix verification (xtool ab23a29a)"
say ""

probe_sh P130_TOOLS "xtool revision" 60 'xtool --version'

probe_sh P131_CLONE "clone app at pinned SHA" 600 '
    set -eu
    rm -rf "$WORK_DIR/app"; git init -q "$WORK_DIR/app"
    git -C "$WORK_DIR/app" remote add origin "'"$APP_REPO"'"
    git -C "$WORK_DIR/app" -c protocol.version=2 fetch -q --depth 1 origin "'"$APP_SHA"'"
    git -C "$WORK_DIR/app" checkout -q --detach FETCH_HEAD
    echo "head=$(git -C "$WORK_DIR/app" rev-parse HEAD) dirty=$(git -C "$WORK_DIR/app" status --porcelain | wc -l)"
    echo "--- [package] name / default-run / src/main.rs ---"
    sed -n "/^\[package\]/,/^\[/p" "'"$WORK_DIR"'/app/desktop/src-tauri/Cargo.toml" | grep -E "^(name|default-run)" || true
    ls -l "'"$WORK_DIR"'/app/desktop/src-tauri/src/main.rs" | sed "s/^/src_main=yes /"
'
APP="$WORK_DIR/app"

probe_sh P132_TOOLCHAIN "rustc 1.98.1 + Darwin target + frontend build" 1200 '
    set -eu
    rustup toolchain install 1.98.1 --profile minimal --no-self-update
    rustup target add --toolchain 1.98.1 aarch64-apple-darwin
    cd "'"$APP"'/desktop"
    npm ci --ignore-scripts --no-audit --no-fund
    npm run build >/dev/null
    test -f dist/index.html && echo dist-ok
'

probe_sh P133_CARGO_BUILD "cross-compile the app binary (aarch64-apple-darwin, debug)" 2400 '
    set -eu
    macos_sdk=$(find "'"$XCODE_APP_DIR"'/Contents/Developer/Platforms" -maxdepth 5 -type d -name "MacOSX*.sdk" | sort | head -1)
    echo "macos_sdk=$macos_sdk"
    cat > "$WORK_DIR/clang-darwin" <<EOF
#!/usr/bin/env bash
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" \\
     -fuse-ld=lld --ld-path="'"$SWIFT_SDK_BUNDLE"'/toolset/bin/ld64.lld" "\$@"
EOF
    chmod +x "$WORK_DIR/clang-darwin"
    cd "'"$APP"'/desktop/src-tauri"
    export SDKROOT="$macos_sdk" CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked --bin mobile-release-kit-desktop \
        --no-default-features --features desktop-shell,custom-protocol \
        --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    [ -f "$bin" ] || { echo "binary_missing"; exit 1; }
    stat -c "built_bytes=%s" "$bin"
    ls -1 target/aarch64-apple-darwin/debug/ | grep -E "^(mrk-|mobile-release)" | sed "s/^/artifact=/" || true
'
BIN="$APP/desktop/src-tauri/target/aarch64-apple-darwin/debug/mobile-release-kit-desktop"

probe_sh P134_AUTODISCOVERY "auto-discovery bundle: no --binary, no --config" 900 '
    out="'"$WORK_DIR"'/out-auto"; rm -rf "$out"; mkdir -p "$out"
    cd "'"$APP"'/desktop"
    xtool tauri bundle src-tauri --target aarch64-apple-darwin --configuration debug \
        --output "$out" --dmg --volume-name "Mobile Release Kit" --adhoc --verify
    echo "bundler_exit=$?"
    ls -la "$out"
'

probe_sh P135_AUTO_INSPECT "auto-discovered .app/.dmg inspection" 300 '
    app="'"$WORK_DIR"'/out-auto/Mobile Release Kit.app"
    dmg="'"$WORK_DIR"'/out-auto/Mobile Release Kit.dmg"
    [ -d "$app" ] || { echo "app=absent"; exit 1; }
    echo "--- tree ---"
    find "$app" -maxdepth 3 | sed "s|$app|.|" | sort
    exe=$(find "$app/Contents/MacOS" -maxdepth 1 -type f | head -1)
    echo "executable=${exe#$app}"
    stat -c "mode=%a size=%s" "$exe"; file "$exe"
    python3 - "$app/Contents/Info.plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleExecutable","CFBundleName","CFBundleIdentifier","CFBundleShortVersionString",
          "LSMinimumSystemVersion","CFBundleIconFile","CFBundlePackageType"):
    print(f"{k} = {d.get(k)!r}")
PY
    echo "pkg_info=$(cat "$app/Contents/PkgInfo" 2>/dev/null)"
    echo "--- signature ---"
    python3 "'"$VERIFY"'" "$app" | grep -E "macho=|verdict"
    echo "xtool_verify:"; xtool sign "$app" --verify; echo "app_verify_exit=$?"
    echo "--- dmg ---"
    if [ -f "$dmg" ]; then
        ls -l "$dmg"
        python3 "'"$APP_DIR"'/verify-dmg.py" "$dmg" "'"$WORK_DIR"'/dmg-auto.img" | tail -6
        xorriso -indev "'"$WORK_DIR"'/dmg-auto.img" -find / -exec lsdl 2>&1 | grep -E "Applications|Mobile Release Kit.app|Contents/MacOS" | head -6
        xtool sign "$dmg" --verify; echo "dmg_verify_exit=$?"
    else
        echo "dmg=absent"
    fi
'

probe_sh P136_IDENTITY "ephemeral self-signed identity" 300 '
    set -eu
    cd "'"$CERT"'"
    openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 2 -nodes \
        -subj "/CN=MRK Qualification Test Signer/O=Qualification/C=US" \
        -addext "basicConstraints=critical,CA:false" \
        -addext "keyUsage=critical,digitalSignature" \
        -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
    echo "cert_subject=$(openssl x509 -in cert.pem -noout -subject | sed "s/^subject=//")"
'

probe_sh P137_EXPLICIT_BINARY "explicit --binary + PEM + hardened + TSA + --dmg + --verify" 900 '
    out="'"$WORK_DIR"'/out-bin"; rm -rf "$out"; mkdir -p "$out"
    cd "'"$APP"'/desktop"
    xtool tauri bundle src-tauri --binary "'"$BIN"'" --target aarch64-apple-darwin \
        --configuration debug --output "$out" --dmg --volume-name "Mobile Release Kit" \
        --signing-cert "'"$CERT"'/cert.pem" --signing-key "'"$CERT"'/key.pem" \
        --hardened-runtime --timestamp --verify
    echo "bundler_exit=$?"
    ls -la "$out"
'

probe_sh P138_BIN_INSPECT "explicit-binary .app/.dmg inspection" 300 '
    app="'"$WORK_DIR"'/out-bin/Mobile Release Kit.app"
    dmg="'"$WORK_DIR"'/out-bin/Mobile Release Kit.dmg"
    [ -d "$app" ] || { echo "app=absent"; exit 1; }
    exe=$(find "$app/Contents/MacOS" -maxdepth 1 -type f | head -1)
    echo "executable=${exe#$app}"
    stat -c "mode=%a size=%s" "$exe"
    python3 - "$app/Contents/Info.plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleExecutable","CFBundleName","CFBundleIdentifier","CFBundleShortVersionString","LSMinimumSystemVersion"):
    print(f"{k} = {d.get(k)!r}")
PY
    echo "--- signature ---"
    python3 "'"$VERIFY"'" "$app" | grep -E "macho=|flags|adhoc|hardened|cms|verdict"
    xtool sign "$app" --verify; echo "app_verify_exit=$?"
    echo "--- dmg ---"
    if [ -f "$dmg" ]; then
        ls -l "$dmg"
        python3 "'"$APP_DIR"'/verify-dmg.py" "$dmg" "'"$WORK_DIR"'/dmg-bin.img" | tail -6
        xtool sign "$dmg" --verify; echo "dmg_verify_exit=$?"
    else
        echo "dmg=absent"
    fi
'

say "## xtool"
say '```'; cat "$EVIDENCE_DIR/P130_TOOLS.log" 2>/dev/null; say '```'; say ""
say "## Cargo inputs"
say '```'; cat "$EVIDENCE_DIR/P131_CLONE.log" 2>/dev/null | tail -8; say '```'; say ""
say "## 1) Auto-discovery (no --binary, no --config)"
say "**P134** (exit $(rc_of P134_AUTODISCOVERY)):"
say '```'; last_lines P134_AUTODISCOVERY 8; say '```'; say ""
say "**P135 inspect**:"
say '```'; cat "$EVIDENCE_DIR/P135_AUTO_INSPECT.log" 2>/dev/null; say '```'; say ""
say "## 2) Explicit --binary + PEM + hardened + TSA"
say "**P137** (exit $(rc_of P137_EXPLICIT_BINARY)):"
say '```'; last_lines P137_EXPLICIT_BINARY 8; say '```'; say ""
say "**P138 inspect**:"
say '```'; cat "$EVIDENCE_DIR/P138_BIN_INSPECT.log" 2>/dev/null; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 19 complete: $(wc -l < "$PROBES") probes"
exit 0
