#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 18 — Tauri bundler executable naming.
#
# Round 17 assembled the real app successfully, but `Contents/MacOS/` and
# `CFBundleExecutable` came out as `mrk-macos-xcode-setup` instead of the binary
# supplied with `--binary` (`mobile-release-kit-desktop`).
#
# TauriBundler.swift (4ce75f63) resolves:
#     mainBinaryName = tauri.conf mainBinaryName ?? Cargo default-run ?? first [[bin]] name
# and this crate declares six [[bin]] entries with the first being `mrk-macos-xcode-setup`.
# This round:
#   P111  prove the bundled payload is the supplied binary (symbol/content check)
#   P112  auto-discovery without --binary: what the heuristic looks for
#   P113  bundle with an external --config override (no app edits) -> correct name
#   P114  full re-inspection of the corrected .app + .dmg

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

VERIFY="$APP_DIR/verify-codesign.py"

say "# Agent 02 — round 18: Tauri bundler executable naming"
say ""

probe_sh P120_CLONE "clone app at pinned SHA" 600 '
    set -eu
    rm -rf "$WORK_DIR/app"; git init -q "$WORK_DIR/app"
    git -C "$WORK_DIR/app" remote add origin "'"$APP_REPO"'"
    git -C "$WORK_DIR/app" -c protocol.version=2 fetch -q --depth 1 origin "'"$APP_SHA"'"
    git -C "$WORK_DIR/app" checkout -q --detach FETCH_HEAD
    echo "head=$(git -C "$WORK_DIR/app" rev-parse HEAD)"
    echo "--- Cargo [[bin]] order and default-run ---"
    grep -n "^\[\[bin\]\]" -A 3 "'"$WORK_DIR"'/app/desktop/src-tauri/Cargo.toml" | head -24
    grep -n "default-run" "'"$WORK_DIR"'/app/desktop/src-tauri/Cargo.toml" || echo "default-run=absent"
'
APP="$WORK_DIR/app"

probe_sh P121_TOOLCHAIN "rustc 1.98.1 + Darwin target + frontend build" 1200 '
    set -eu
    rustup toolchain install 1.98.1 --profile minimal --no-self-update
    rustup target add --toolchain 1.98.1 aarch64-apple-darwin
    cd "'"$APP"'/desktop"
    npm ci --ignore-scripts --no-audit --no-fund
    npm run build >/dev/null
    test -f dist/index.html && echo dist-ok
'

probe_sh P122_CARGO_BUILD "cross-compile the app binary (aarch64-apple-darwin, debug)" 2400 '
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
    [ -f "$bin" ] || { echo "binary_missing=$bin"; exit 1; }
    stat -c "built_bytes=%s" "$bin"
    sha256sum "$bin" | cut -d" " -f1 | sed "s/^/built_sha256=/"
    ls -1 target/aarch64-apple-darwin/debug/ | grep -E "^(mrk|mobile-release)" | sed "s/^/debug_artifact=/"
'
BIN="$APP/desktop/src-tauri/target/aarch64-apple-darwin/debug/mobile-release-kit-desktop"

probe_sh P123_PAYLOAD_IDENTITY "is the bundled payload the supplied binary?" 300 '
    app="'"$WORK_DIR"'/app-bundle/Mobile Release Kit.app"
    bin="'"$BIN"'"
    echo "--- built binary symbols (app-specific) ---"
    llvm-nm -gU "$bin" 2>/dev/null | grep -c "mobile_release_kit_desktop" | sed "s/^/nm_matches=/" || true
    echo "--- bundle without any override ---"
    out="'"$WORK_DIR"'/app-bundle"; rm -rf "$out"; mkdir -p "$out"
    cd "'"$APP"'/desktop"
    xtool tauri bundle src-tauri --binary "$bin" --target aarch64-apple-darwin \
        --configuration debug --output "$out" 2>&1 | tail -3
    app=$(find "$out" -maxdepth 1 -name "*.app" | head -1)
    echo "app=$(basename "$app")"
    ls -1 "$app/Contents/MacOS" | sed "s/^/bundle_exe=/"
    exe=$(find "$app/Contents/MacOS" -maxdepth 1 -type f | head -1)
    stat -c "bundled_bytes=%s" "$exe"
    python3 - "$app/Contents/Info.plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
print("CFBundleExecutable =",d.get("CFBundleExecutable"))
print("CFBundleName =",d.get("CFBundleName"))
PY
    echo "--- same code? (symbol present in bundled executable) ---"
    llvm-nm -gU "$exe" 2>/dev/null | grep -c "mobile_release_kit_desktop" | sed "s/^/bundled_nm_matches=/" || true
'

probe_sh P124_AUTODISCOVERY "bundle WITHOUT --binary (what the heuristic searches for)" 300 '
    out="'"$WORK_DIR"'/app-noBin"; rm -rf "$out"; mkdir -p "$out"
    cd "'"$APP"'/desktop"
    xtool tauri bundle src-tauri --target aarch64-apple-darwin \
        --configuration debug --output "$out"; echo "bundler_exit=$?"
    find "$out" -maxdepth 2 -name "*.app" | head -3
'

probe_sh P125_OVERRIDE "bundle with an external --config override (no app edits)" 600 '
    set -u
    printf "%s\n" "{ \"mainBinaryName\": \"mobile-release-kit-desktop\" }" > "$WORK_DIR/override.json"
    echo "override=$(cat "$WORK_DIR/override.json")"
    out="'"$WORK_DIR"'/app-fixed"; rm -rf "$out"; mkdir -p "$out"
    cd "'"$APP"'/desktop"
    xtool tauri bundle src-tauri --config "$WORK_DIR/override.json" \
        --binary "'"$BIN"'" --target aarch64-apple-darwin --configuration debug \
        --output "$out" --dmg --volume-name "Mobile Release Kit" --adhoc --verify
    echo "bundler_exit=$?"
    ls -la "$out"
'

probe_sh P126_FIXED_INSPECT "corrected .app/.dmg inspection" 300 '
    app="'"$WORK_DIR"'/app-fixed/Mobile Release Kit.app"
    dmg="'"$WORK_DIR"'/app-fixed/Mobile Release Kit.dmg"
    [ -d "$app" ] || { echo "app=absent"; exit 1; }
    echo "--- tree ---"
    find "$app" -maxdepth 3 | sed "s|$app|.|" | sort
    exe=$(find "$app/Contents/MacOS" -maxdepth 1 -type f | head -1)
    stat -c "mode=%a size=%s" "$exe"; file "$exe"
    python3 - "$app/Contents/Info.plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleExecutable","CFBundleName","CFBundleIdentifier","CFBundleShortVersionString",
          "LSMinimumSystemVersion","CFBundleIconFile","CFBundlePackageType","CFBundleSupportedPlatforms"):
    print(f"{k} = {d.get(k)!r}")
PY
    echo "--- signature ---"
    python3 "'"$VERIFY"'" "$app" | grep -E "macho=|verdict"
    echo "--- dmg ---"
    if [ -f "$dmg" ]; then
        ls -l "$dmg"
        python3 "'"$APP_DIR"'/verify-dmg.py" "$dmg" "'"$WORK_DIR"'/dmg-fixed.img" | tail -6
        xorriso -indev "'"$WORK_DIR"'/dmg-fixed.img" -find / -exec lsdl 2>&1 | grep -E "Applications|Mobile Release Kit.app|Contents/MacOS" | head -8
        xtool sign "$dmg" --verify; echo "dmg_verify_exit=$?"
    else
        echo "dmg=absent"
    fi
'

say "## Cargo bin order"
say '```'; cat "$EVIDENCE_DIR/P120_CLONE.log" 2>/dev/null | tail -20; say '```'; say ""
say "## Payload identity without override"
say '**P123** (exit $(rc_of P123_PAYLOAD_IDENTITY)):'
say '```'; cat "$EVIDENCE_DIR/P123_PAYLOAD_IDENTITY.log" 2>/dev/null; say '```'; say ""
say "## Auto-discovery"
say '**P124** (exit $(rc_of P124_AUTODISCOVERY)):'
say '```'; cat "$EVIDENCE_DIR/P124_AUTODISCOVERY.log" 2>/dev/null; say '```'; say ""
say "## With mainBinaryName override"
say '**P125** (exit $(rc_of P125_OVERRIDE)):'
say '```'; tail -6 "$EVIDENCE_DIR/P125_OVERRIDE.log" 2>/dev/null; say '```'; say ""
say '**P126** (exit $(rc_of P126_FIXED_INSPECT)):'
say '```'; cat "$EVIDENCE_DIR/P126_FIXED_INSPECT.log" 2>/dev/null; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 18 complete: $(wc -l < "$PROBES") probes"
exit 0
