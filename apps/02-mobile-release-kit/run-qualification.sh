#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: macOS link qualification on Ubuntu 24.04 (round 4).
#
# Rounds 1–3 established:
#   * the store really contains MacOSX.platform / MacOSX.sdk (macosx27.2),
#   * the whole app compiles for aarch64-apple-darwin (cargo check = PASS, and the
#     Objective-C sources compile to ARM64 Mach-O objects),
#   * the LINK fails because the ld64.lld that is first on PATH (Ubuntu LLVM 20)
#     cannot parse Xcode 27.2 `.tbd` stubs: "unknown architecture arm64e.x1-macos".
#     The same LLD also rejects the iPhoneOS stubs (arm64e.x1-ios), yet xtool's own
#     iOS builds link inside this campaign — so xtool's bundled ld64.lld
#     (darwin-tools 1.1.0, $SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld) is presumed to
#     parse the new spelling.
#
# Round 4 tests exactly that: does the xtool-bundled linker parse the stubs, and if
# so, does the application link for macOS on Ubuntu 24.04?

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
ios_sdk="${SDKROOT_IOS:-}"
bundle_ld64="$SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld"

say "# Agent 02 — Mobile Release Kit: macOS link on Ubuntu 24.04 (round 4)"
say ""

###############################################################################
# 1. Which linkers exist, and what do they claim?
###############################################################################
probe_sh P26_LINKERS "linker inventory: Ubuntu LLVM 20 vs xtool darwin-tools bundle" 120 '
    echo "path_ld64=$(command -v ld64.lld)"
    echo "path_ld64_version=$("'$LLVM_HOME'"/bin/ld64.lld --version | head -1)"
    echo
    echo "bundle_toolset_bin:"
    ls -1 "'"$SWIFT_SDK_BUNDLE"'/toolset/bin" 2>/dev/null || echo "(no toolset/bin)"
    echo
    echo "bundle_ld64=$([ -x "'"$bundle_ld64"'" ] && echo present || echo absent)"
    "'"$bundle_ld64"'" --version 2>&1 | head -3 || true
'

say "## 1. Linker inventory"
say '```'; cat "$EVIDENCE_DIR/P26_LINKERS.log" 2>/dev/null; say '```'; say ""

###############################################################################
# 2. Minimal Mach-O link with each linker, macOS and iOS stubs
###############################################################################
probe_sh P27_MIN_LINK_SYSTEM "minimal link with Ubuntu ld64.lld (macOS stubs)" 120 '
    printf "int main(void){return 0;}\n" > "$WORK_DIR/a.c"
    clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" -c "$WORK_DIR/a.c" -o "$WORK_DIR/a.o"
    "'"$LLVM_HOME"'/bin/ld64.lld" -arch arm64 -platform_version macos 26.0 26.0 \
        -syslibroot "'"$macos_sdk"'" -o "$WORK_DIR/a.sys" "$WORK_DIR/a.o" -lSystem
    echo "linked=$(stat -c %s "$WORK_DIR/a.sys")"
'

if [[ -x "$bundle_ld64" ]]; then
    probe_sh P28_MIN_LINK_BUNDLE "minimal link with xtool bundle ld64.lld (macOS stubs)" 180 '
        [ -f "$WORK_DIR/a.o" ] || { printf "int main(void){return 0;}\n" > "$WORK_DIR/a.c"; \
            clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" -c "$WORK_DIR/a.c" -o "$WORK_DIR/a.o"; }
        "'"$bundle_ld64"'" -arch arm64 -platform_version macos 26.0 26.0 \
            -syslibroot "'"$macos_sdk"'" -o "$WORK_DIR/a.bundle" "$WORK_DIR/a.o" -lSystem -framework Foundation
        echo "linked=$(stat -c %s "$WORK_DIR/a.bundle")"
        "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$WORK_DIR/a.bundle" | head -10
    '
    probe_sh P28_MIN_LINK_BUNDLE_IOS "minimal link with xtool bundle ld64.lld (iPhoneOS stubs, control)" 180 '
        sdk="'"$ios_sdk"'"
        [ -n "$sdk" ] || { echo "no SDKROOT_IOS"; exit 0; }
        printf "int main(void){return 0;}\n" > "$WORK_DIR/b.c"
        clang -target arm64-apple-ios15.0 -isysroot "$sdk" -c "$WORK_DIR/b.c" -o "$WORK_DIR/b.o"
        "'"$bundle_ld64"'" -arch arm64 -platform_version ios 15.0 15.0 \
            -syslibroot "$sdk" -o "$WORK_DIR/b.ios" "$WORK_DIR/b.o" -lSystem
        echo "linked=$(stat -c %s "$WORK_DIR/b.ios")"
    '
else
    probe_sh P28_MIN_LINK_BUNDLE "skipped: no bundled ld64.lld" 5 'echo skipped'
    probe_sh P28_MIN_LINK_BUNDLE_IOS "skipped: no bundled ld64.lld" 5 'echo skipped'
fi

say "## 2. Minimal Mach-O link per linker"
for id in P27_MIN_LINK_SYSTEM P28_MIN_LINK_BUNDLE P28_MIN_LINK_BUNDLE_IOS; do
    say "**$id** (exit $(rc_of "$id")):"; say '```'; last_lines "$id" 12; say '```'; say ""
done

###############################################################################
# 3. Application link with the bundled linker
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

probe_sh P13_RUSTUP "rustc 1.98.1 + aarch64-apple-darwin" 600 '
    rustup toolchain install 1.98.1 --profile minimal --no-self-update
    rustup target add --toolchain 1.98.1 aarch64-apple-darwin
    RUSTUP_TOOLCHAIN=1.98.1 rustc -V
'
probe_sh P15A_FRONTEND "build the React/Vite frontend (tauri needs dist/)" 900 '
    set -eu
    cd "'"$APP"'/desktop"
    npm ci --ignore-scripts --no-audit --no-fund
    npm run build
    test -f dist/index.html && echo dist-ok
'

if [[ -x "$bundle_ld64" ]]; then
    cat > "$WORK_DIR/clang-darwin-bundle" <<EOF
#!/usr/bin/env bash
# Darwin link driver using the pinned xtool darwin-tools linker.
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" \
     --ld-path="$bundle_ld64" "\$@"
EOF
    chmod +x "$WORK_DIR/clang-darwin-bundle"
fi

probe_sh P29_APP_LINK_BUNDLE "cargo build --bin mobile-release-kit-desktop with the xtool bundle linker" 2400 '
    set -eu
    cd "'"$APP"'/desktop/src-tauri"
    export SDKROOT="'"$macos_sdk"'"
    export CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin-bundle
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
        --bin mobile-release-kit-desktop --no-default-features \
        --features desktop-shell,custom-protocol \
        --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    ls -l "$bin"
    file "$bin"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$bin" | head -14
'

probe_sh P30_APP_LINK_VERBOSE "diagnose the app link if it still fails (last 40 linker lines)" 120 '
    log="'"$EVIDENCE_DIR"'/P29_APP_LINK_BUNDLE.log"
    [ -f "$log" ] || { echo "no log"; exit 0; }
    grep -nE "error: linking|unknown architecture|malformed|undefined symbol|could not load TAPI|ld64.lld: error" "$log" | head -20
'

say "## 3. Application macOS link"
for id in P13_RUSTUP P15A_FRONTEND P29_APP_LINK_BUNDLE P30_APP_LINK_VERBOSE; do
    say "**$id** (exit $(rc_of "$id")):"; say '```'; last_lines "$id" 16; say '```'; say ""
done

###############################################################################
# 4. Post-link capability: dsymutil / libtool / size of the product
###############################################################################
probe_sh P31_DSYM_TOOLING "dsymutil + llvm-libtool-darwin on the produced macOS binary" 300 '
    bin="'"$APP"'/desktop/src-tauri/target/aarch64-apple-darwin/debug/mobile-release-kit-desktop"
    [ -f "$bin" ] || { echo "no binary (link did not produce one)"; exit 0; }
    dsymutil "$bin" -o "$WORK_DIR/app.dSYM" && echo "dsymutil_ok $(find "$WORK_DIR/app.dSYM" -type f | wc -l) files"
    llvm-libtool-darwin -static -o "$WORK_DIR/libapp.a" "$bin" 2>&1 | head -3 || true
    echo "binary_bytes=$(stat -c %s "$bin")"
'

say "## 4. Post-link tooling"
say '```'; cat "$EVIDENCE_DIR/P31_DSYM_TOOLING.log" 2>/dev/null; say '```'; say ""

###############################################################################
{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 4 complete: $(wc -l < "$PROBES") probes"
exit 0
