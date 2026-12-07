#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: verification of campaign-14app-runner@7599c33
# (darwin-tools LLD 21 placed ahead of /usr/bin/ld64.lld on PATH, DARWIN_LLD_BIN).
#
# Rounds 1–6 had to pass an explicit `--ld-path=$SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld`
# because the host ld64.lld 20 cannot parse Xcode 27.2 stubs (ios-linux/xtool#32).
# This round checks that the runner-level fix is sufficient without that flag:
#   P42  what the runner now exposes (PATH, DARWIN_LLD_BIN, versions)
#   P43  bare `ld64.lld` on PATH links against MacOSX.sdk
#   P44  Cargo/Rust links with the plain clang driver (no wrapper, no --ld-path)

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

say "# Agent 02 — Mobile Release Kit: LLD 21 PATH fix verification (round 7)"
say ""

probe_sh P42_RUNNER_LINKER "what the runner exposes for Darwin linking" 120 '
    echo "DARWIN_LLD_BIN=${DARWIN_LLD_BIN:-unset}"
    echo "path_ld64=$(command -v ld64.lld)"
    ld64.lld --version 2>&1 | head -2
    echo "path_cc=$(command -v cc)"
    cc --version 2>&1 | head -1
    echo "clang=$(command -v clang)"
'

probe_sh P43_BARE_LD64 "bare ld64.lld from PATH links against MacOSX.sdk (no --ld-path)" 180 '
    printf "int main(void){return 0;}\n" > "$WORK_DIR/c.c"
    clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" -c "$WORK_DIR/c.c" -o "$WORK_DIR/c.o"
    ld64.lld -arch arm64 -platform_version macos 26.0 26.0 \
        -syslibroot "'"$macos_sdk"'" -o "$WORK_DIR/c" "$WORK_DIR/c.o" -lSystem -framework Foundation
    echo "linked=$(stat -c %s "$WORK_DIR/c")"
    file "$WORK_DIR/c"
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
'
probe_sh P15A_FRONTEND "build the React/Vite frontend" 900 '
    set -eu
    cd "'"$APP"'/desktop"
    npm ci --ignore-scripts --no-audit --no-fund
    npm run build
    test -f dist/index.html && echo dist-ok
'

probe_sh P44_APP_LINK_DEFAULT "cargo build (debug) with the plain clang driver and PATH ld64.lld" 2400 '
    set -eu
    cd "'"$APP"'/desktop/src-tauri"
    export SDKROOT="'"$macos_sdk"'"
    export CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
    # No --ld-path, no wrapper: rustc -> clang -> ld64.lld (from PATH).
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$LLVM_HOME/bin/clang
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
        --bin mobile-release-kit-desktop --no-default-features \
        --features desktop-shell,custom-protocol \
        --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    ls -l "$bin"
    file "$bin"
'

say "## 1. Runner linker exposure"
say '```'; cat "$EVIDENCE_DIR/P42_RUNNER_LINKER.log" 2>/dev/null; say '```'; say ""

say "## 2. Bare ld64.lld from PATH"
say "**P43** (exit $(rc_of P43_BARE_LD64)):"
say '```'; last_lines P43_BARE_LD64 8; say '```'; say ""

say "## 3. Application link with no --ld-path override"
say "**P44** (exit $(rc_of P44_APP_LINK_DEFAULT)):"
say '```'; last_lines P44_APP_LINK_DEFAULT 12; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 7 complete: $(wc -l < "$PROBES") probes"
exit 0
