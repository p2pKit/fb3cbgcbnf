#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: macOS *Release* build on Ubuntu 24.04 (round 6).
#
# Rounds 1–5 qualified the Debug profile: compile PASS, link PASS with the
# xtool-bundled LLD 21, packaging FAIL. The assignment also asks for a Release
# attempt, which differs materially here (581 crates at opt-level 3, no
# incremental, plus the signed-CLI product graph).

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
bundle_ld64="$SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld"

cat > "$WORK_DIR/clang-darwin-lld21" <<EOF
#!/usr/bin/env bash
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" \\
     -fuse-ld=lld --ld-path="$bundle_ld64" "\$@"
EOF
chmod +x "$WORK_DIR/clang-darwin-lld21"

say "# Agent 02 — Mobile Release Kit: macOS Release build (round 6)"
say ""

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
probe_sh P15A_FRONTEND "build the React/Vite frontend" 900 '
    set -eu
    cd "'"$APP"'/desktop"
    npm ci --ignore-scripts --no-audit --no-fund
    npm run build
    test -f dist/index.html && echo dist-ok
'

export_env='export SDKROOT="'"$macos_sdk"'"; export CC='"$LLVM_HOME"'/bin/clang CXX='"$LLVM_HOME"'/bin/clang++; export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER="'"$WORK_DIR"'/clang-darwin-lld21";'

probe_sh P39_RELEASE_APP "cargo build --release --bin mobile-release-kit-desktop --target aarch64-apple-darwin" 4200 '
    set -eu
    cd "'"$APP"'/desktop/src-tauri"
    '"$export_env"'
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked --release \
        --bin mobile-release-kit-desktop --no-default-features \
        --features desktop-shell,custom-protocol \
        --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/release/mobile-release-kit-desktop
    ls -l "$bin"
    file "$bin"
'

probe_sh P40_RELEASE_CLI "cargo build --release --bin mrk (installed CLI product) --target aarch64-apple-darwin" 2400 '
    set -eu
    cd "'"$APP"'/desktop/src-tauri"
    '"$export_env"'
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked --release \
        --bin mrk --no-default-features --features installed-cli \
        --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/release/mrk
    ls -l "$bin"
    file "$bin"
'

probe_sh P41_RELEASE_FACTS "inspect the release artifacts" 300 '
    d="'"$APP"'/desktop/src-tauri/target/aarch64-apple-darwin/release"
    for f in mobile-release-kit-desktop mrk; do
        [ -f "$d/$f" ] || { echo "$f=absent"; continue; }
        echo "$f bytes=$(stat -c %s "$d/$f")"
        "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$d/$f" | grep -E "MH_MAGIC|platform|minos|sdk " | head -4
    done
'

say "## Release build"
for id in P39_RELEASE_APP P40_RELEASE_CLI P41_RELEASE_FACTS; do
    say "**$id** (exit $(rc_of "$id")):"; say '```'; last_lines "$id" 14; say '```'; say ""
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

echo "round 6 complete: $(wc -l < "$PROBES") probes"
exit 0
