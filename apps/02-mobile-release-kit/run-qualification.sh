#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: macOS link (round 5).
#
# Round 4 proved the important linker fact:
#   * Ubuntu ld64.lld 20.1.2 rejects Xcode 27.2 stubs ("unknown architecture
#     arm64e.x1-macos"), while the xtool darwin-tools bundle ships LLD 21.1.6,
#     which parses them and links a valid ARM64 Mach-O executable for both
#     macOS and iOS.
#
# Round 4's application link then failed with "must specify -platform_version"
# because the wrapper passed only --ld-path (no -fuse-ld), so clang drove the
# external linker in generic rather than Darwin mode.
#
# Round 5 uses `-fuse-ld=lld --ld-path=<bundle ld64.lld>` and re-attempts the
# application link, then checks whether a produced Mach-O can be executed at all
# on Linux (it cannot).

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
bundle_ld64="$SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld"

cat > "$WORK_DIR/clang-darwin-lld21" <<EOF
#!/usr/bin/env bash
# Darwin link driver: clang driver semantics + the pinned darwin-tools LLD 21.
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" \\
     -fuse-ld=lld --ld-path="$bundle_ld64" "\$@"
EOF
chmod +x "$WORK_DIR/clang-darwin-lld21"

say "# Agent 02 — Mobile Release Kit: macOS link (round 5)"
say ""

probe_sh P34_WRAPPER "wrapper sanity: trivial Darwin link through clang + bundled LLD 21" 180 '
    printf "int main(void){return 0;}\n" > "$WORK_DIR/w.c"
    "'"$WORK_DIR"'/clang-darwin-lld21" -arch arm64 -mmacosx-version-min=26.0 \
        -o "$WORK_DIR/w" "$WORK_DIR/w.c" -lSystem -framework Foundation
    echo "linked=$(stat -c %s "$WORK_DIR/w")"
    file "$WORK_DIR/w" 2>/dev/null || true
'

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

probe_sh P35_APP_LINK "cargo build --bin mobile-release-kit-desktop (clang + bundled LLD 21)" 2400 '
    set -eu
    cd "'"$APP"'/desktop/src-tauri"
    export SDKROOT="'"$macos_sdk"'"
    export CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin-lld21
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
        --bin mobile-release-kit-desktop --no-default-features \
        --features desktop-shell,custom-protocol \
        --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    ls -l "$bin"
    file "$bin"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$bin" | head -16
'

probe_sh P36_BINARY_FACTS "inspect the produced macOS binary (arch, platform, size, dSYM)" 600 '
    bin="'"$APP"'/desktop/src-tauri/target/aarch64-apple-darwin/debug/mobile-release-kit-desktop"
    [ -f "$bin" ] || { echo "binary_absent"; exit 0; }
    echo "bytes=$(stat -c %s "$bin")"
    echo "sha256=$(sha256sum "$bin" | cut -d\" \" -f1)"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$bin" | grep -E "MH_MAGIC|filetype|LC_BUILD_VERSION|platform|minos|sdk " | head -10
    echo "linked_frameworks:"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --dylibs-used "$bin" 2>/dev/null | head -20
    dsymutil "$bin" -o "$WORK_DIR/app.dSYM" >/dev/null 2>&1 && echo "dsym_files=$(find "$WORK_DIR/app.dSYM" -type f | wc -l)" || echo "dsymutil=failed"
'

probe_sh P37_EXEC_ON_LINUX "can the macOS binary execute on Ubuntu? (expected: no)" 120 '
    bin="'"$APP"'/desktop/src-tauri/target/aarch64-apple-darwin/debug/mobile-release-kit-desktop"
    [ -f "$bin" ] || { echo "binary_absent"; exit 0; }
    "$bin" 2>&1 | head -3
    echo "exec_exit=$?"
'

probe_sh P38_TEST_LINK "cargo test --lib --no-run with the same linker (test harness link)" 1800 '
    set -u
    cd "'"$APP"'/desktop/src-tauri"
    export SDKROOT="'"$macos_sdk"'"
    export CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin-lld21
    RUSTUP_TOOLCHAIN=1.98.1 cargo test --locked --lib --no-default-features \
        --target aarch64-apple-darwin --no-run
'

say "## Probes"
for id in P34_WRAPPER P35_APP_LINK P36_BINARY_FACTS P37_EXEC_ON_LINUX P38_TEST_LINK; do
    say "**$id** (exit $(rc_of "$id")):"; say '```'; last_lines "$id" 16; say '```'; say ""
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

echo "round 5 complete: $(wc -l < "$PROBES") probes"
exit 0
