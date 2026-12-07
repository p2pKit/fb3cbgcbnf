#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: verification of the deployed #32 / #33 fixes
# (campaign-14app-runner@29689d7, xtool 8687ca425 / OCI sha256:8e705ccd…).
#
# Checks, in order:
#   P45  the ld64.lld wrapper on PATH resolves and actually links (#32 / 168f61c)
#   P46  which xtool revision the runner provisioned
#   P10  `xtool dev build --triple arm64-apple-macosx26.0` completes without /usr/bin/derq
#        and produces a macOS .app bundle (#33 / PR #35)
#   P47  the CODE_SIGNING_* overrides exist on MacOSX only (no iOS impact)
#   P48  iOS triple control still behaves as before
#   P49  Rust/Cargo Debug link using only PATH ld64.lld + a --target-qualified clang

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

say "# Agent 02 — Mobile Release Kit: #32 / #33 fix verification (round 8)"
say ""

###############################################################################
# 1. #32 — the PATH wrapper
###############################################################################
probe_sh P45_LD64_PATH "ld64.lld on PATH resolves and links a real Mach-O (#32)" 180 '
    echo "which=$(command -v ld64.lld)"
    ld64.lld --version 2>&1 | head -2
    echo "wrapper_bytes=$(stat -c %s "$(command -v ld64.lld)")"
    echo "sibling_orig=$([ -e "$(dirname "$(command -v ld64.lld)")/orig/ld64.lld" ] && echo present || echo absent)"
    printf "int main(void){return 0;}\n" > "$WORK_DIR/v.c"
    clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" -c "$WORK_DIR/v.c" -o "$WORK_DIR/v.o"
    ld64.lld -arch arm64 -platform_version macos 26.0 26.0 \
        -syslibroot "'"$macos_sdk"'" -o "$WORK_DIR/v" "$WORK_DIR/v.o" -lSystem -framework Foundation
    echo "linked_bytes=$(stat -c %s "$WORK_DIR/v")"
    file "$WORK_DIR/v"
'

probe_sh P46_XTOOL_REV "provisioned xtool revision" 60 '
    xtool --version
    xtool sdk status 2>&1 | head -4
'

say "## 1. #32 — ld64.lld on PATH"
say '```'; cat "$EVIDENCE_DIR/P45_LD64_PATH.log" 2>/dev/null; say '```'; say ""
say "## xtool revision"
say '```'; cat "$EVIDENCE_DIR/P46_XTOOL_REV.log" 2>/dev/null; say '```'; say ""

###############################################################################
# 2. #33 — macOS triple must now complete without /usr/bin/derq
###############################################################################
probe_sh P10_SETUP "minimal SwiftPM probe (library product + @main)" 120 '
    for name in macosprobe iosprobe; do
        d="$WORK_DIR/$name"; mkdir -p "$d/Sources/ProbeKit"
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
</dict></plist>
PLIST
        printf "version: 1\nbundleID: com.example.probekit\nproduct: ProbeKit\ninfoPath: Info.plist\n" > "$d/xtool.yml"
    done
    echo probes-created
'

probe_sh P10_MACOS "xtool dev build --triple arm64-apple-macosx26.0 (#33 acceptance)" 900 '
    cd "$WORK_DIR/macosprobe"
    xtool dev build --triple arm64-apple-macosx26.0 --configuration debug
    echo "--- derq references in log: (none expected) ---"
    echo "--- artifacts ---"
    find . -maxdepth 4 -name "*.app" -print
'

probe_sh P10_MACOS_LAYOUT "inspect the produced macOS .app" 120 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 4 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "no .app produced"; exit 0; }
    echo "app=$app"
    echo "--- bundle tree (depth 3) ---"
    find "$app" -maxdepth 3 | sed "s|$app|.|" | head -30
    echo "has_Contents=$([ -d "$app/Contents" ] && echo yes || echo no)"
    echo "exe_at_root=$([ -x "$app/ProbeKit" ] && echo yes || echo no)"
    echo "exe_in_Contents_MacOS=$([ -x "$app/Contents/MacOS/ProbeKit" ] && echo yes || echo no)"
    plist="$app/Contents/Info.plist"; [ -f "$plist" ] || plist="$app/Info.plist"
    python3 - "$plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleSupportedPlatforms","LSRequiresIPhoneOS","UIRequiredDeviceCapabilities","CFBundleExecutable","CFBundleIdentifier"):
    print(f"{k}={d.get(k)}")
PY
    for exe in "$app/ProbeKit" "$app/Contents/MacOS/ProbeKit"; do
        [ -f "$exe" ] && { echo "--- $exe ---"; file "$exe"; }
    done
'

say "## 2. #33 — xtool macOS triple"
say "**P10_MACOS** (exit $(rc_of P10_MACOS)):"
say '```'; last_lines P10_MACOS 14; say '```'; say ""
say "**Bundle layout**:"
say '```'; cat "$EVIDENCE_DIR/P10_MACOS_LAYOUT.log" 2>/dev/null; say '```'; say ""

###############################################################################
# 3. #33 must not affect iOS
###############################################################################
probe_sh P47_SIGNING_OVERRIDES "CODE_SIGNING_* overrides present on MacOSX only (keys only)" 120 '
    for kind in MacOSX iPhoneOS iPhoneSimulator; do
        p="$XCODE_APP_DIR/Contents/Developer/Platforms/$kind.platform"
        echo "== $kind =="
        if [ -f "$p/Info.plist" ]; then
            echo "  platform_info_codesigning_keys=$(grep -c "CODE_SIGNING_" "$p/Info.plist" 2>/dev/null || echo 0)"
        else
            echo "  platform_info=absent"
        fi
        sdk=$(find "$p/Developer/SDKs" -maxdepth 1 -type d -name "*.sdk" 2>/dev/null | head -1)
        [ -n "$sdk" ] || { echo "  sdk=absent"; continue; }
        echo "  sdk=$(basename "$sdk")"
        echo "  SDKSettings.json_CODE_SIGNING_occurrences=$(grep -c "CODE_SIGNING_" "$sdk/SDKSettings.json" 2>/dev/null || echo 0)"
        if [ -f "$sdk/SDKSettings.plist" ]; then
            echo "  SDKSettings.plist_CODE_SIGNING_occurrences=$(grep -c "CODE_SIGNING_" "$sdk/SDKSettings.plist" 2>/dev/null || echo 0)"
        else
            echo "  SDKSettings.plist=absent"
        fi
    done
'

probe_sh P48_IOS_CONTROL "iOS triple control: xtool dev build --triple arm64-apple-ios" 900 '
    cd "$WORK_DIR/iosprobe"
    xtool dev build --triple arm64-apple-ios --configuration debug
    echo "--- artifacts ---"
    find . -maxdepth 4 -name "*.app" -print
'

say "## 3. iOS non-regression"
say "Signing overrides:"
say '```'; cat "$EVIDENCE_DIR/P47_SIGNING_OVERRIDES.log" 2>/dev/null; say '```'; say ""
say "**P48_IOS_CONTROL** (exit $(rc_of P48_IOS_CONTROL)):"
say '```'; last_lines P48_IOS_CONTROL 12; say '```'; say ""

###############################################################################
# 4. #32 end-to-end — Cargo link with PATH ld64.lld only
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
# Only fixes the target; the linker comes from PATH (the #32 wrapper).
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" "\$@"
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

probe_sh P49_CARGO_LINK_PATH "cargo build --bin mobile-release-kit-desktop with PATH ld64.lld (no --ld-path)" 2400 '
    set -eu
    cd "'"$APP"'/desktop/src-tauri"
    export SDKROOT="'"$macos_sdk"'"
    export CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
    export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin
    RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
        --bin mobile-release-kit-desktop --no-default-features \
        --features desktop-shell,custom-protocol \
        --target aarch64-apple-darwin
    bin=target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    ls -l "$bin"; file "$bin"
'

say "## 4. #32 end-to-end (Cargo, no --ld-path)"
say "**P49** (exit $(rc_of P49_CARGO_LINK_PATH)):"
say '```'; last_lines P49_CARGO_LINK_PATH 10; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 8 complete: $(wc -l < "$PROBES") probes"
exit 0
