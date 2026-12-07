#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: round 9 — close the two observations from round 8.
#
# Round 8 verified:
#   * #32 wrapper: `ld64.lld` on PATH is LLD 21.1.6 and links a real Mach-O (PASS).
#   * #33: `/usr/bin/derq` is no longer spawned; `xtool dev build --triple
#     arm64-apple-macosx26.0` reports "Build complete!" (PASS on the DER step).
#   * iOS control now produces `xtool/ProbeKit.app` (no regression).
# Round 8 left two precise questions:
#   1. macOS packaging then failed looking for
#      `.build/out/Products/Debug-iphoneos/ProbeKit-App` — i.e. the product path
#      still uses the iOS name for a macOS triple. This round records what Swift
#      Build actually emitted under `.build/out/Products`.
#   2. Cargo still linked with GNU `ld` because plain clang does not choose
#      `ld64.lld` from PATH. This round links with `-fuse-ld=lld` (no --ld-path).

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

say "# Agent 02 — round 9: macOS product path + Cargo -fuse-ld=lld"
say ""

probe_sh P46_XTOOL_REV "provisioned xtool revision" 60 'xtool --version'

###############################################################################
# 1. What does Swift Build emit for the macOS triple?
###############################################################################
probe_sh P10_SETUP "minimal SwiftPM probe (library product + @main)" 120 '
    d="$WORK_DIR/macosprobe"; mkdir -p "$d/Sources/ProbeKit"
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
    echo probes-created
'

probe_sh P10_MACOS "xtool dev build --triple arm64-apple-macosx26.0" 900 '
    cd "$WORK_DIR/macosprobe"
    xtool dev build --triple arm64-apple-macosx26.0 --configuration debug
    echo "--- artifacts ---"
    find . -maxdepth 4 -name "*.app" -print
'

probe_sh P50_PRODUCTS_TREE "what Swift Build actually emitted for the macOS triple" 120 '
    cd "$WORK_DIR/macosprobe"
    echo "== .build/out/Products =="
    ls -1 .build/out/Products 2>/dev/null || echo "(absent)"
    echo
    echo "== .build/out/Products/* (recursive, depth 3) =="
    find .build/out/Products -maxdepth 3 2>/dev/null | head -40
    echo
    echo "== any ProbeKit-App binaries =="
    find .build -maxdepth 6 -name "ProbeKit-App*" -type f 2>/dev/null | head -10
    echo
    echo "== any xtool .app already assembled =="
    find . -maxdepth 3 -name "*.app" -print 2>/dev/null
'

say "## 1. macOS product path"
say "**P10_MACOS** (exit $(rc_of P10_MACOS)):"
say '```'; last_lines P10_MACOS 8; say '```'; say ""
say "**Emitted products**:"
say '```'; cat "$EVIDENCE_DIR/P50_PRODUCTS_TREE.log" 2>/dev/null; say '```'; say ""

###############################################################################
# 2. Which CODE_SIGNING keys exist per platform (names only)
###############################################################################
probe_sh P47_SIGNING_KEYS "CODE_SIGNING_* key paths per platform (names only)" 120 '
    for kind in MacOSX iPhoneOS iPhoneSimulator; do
        p="$XCODE_APP_DIR/Contents/Developer/Platforms/$kind.platform"
        echo "== $kind =="
        sdk=$(find "$p/Developer/SDKs" -maxdepth 1 -type d -name "*.sdk" 2>/dev/null | head -1)
        [ -n "$sdk" ] || { echo "  sdk=absent"; continue; }
        echo "  sdk=$(basename "$sdk")"
        if [ -f "$sdk/SDKSettings.json" ]; then
            echo "  SDKSettings.json keys:"
            jq -r "paths(scalars) as \$p | select((\$p|join(\".\"))|test(\"CODE_SIGNING\")) | \"    \(\$p|join(\".\"))\"" \
               "$sdk/SDKSettings.json" 2>/dev/null | head -8
        fi
        if [ -f "$p/Info.plist" ]; then
            echo "  platform Info.plist keys:"
            python3 - "$p/Info.plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
def walk(o,pre=""):
    if isinstance(o,dict):
        for k,v in o.items():
            if "CODE_SIGNING" in str(k): print("    "+pre+str(k)+"="+repr(v))
            else: walk(v,pre+str(k)+".")
for root in ("DefaultProperties","OverrideProperties"):
    walk(d.get(root,{}),root+".")
PY
        fi
    done
'

say "## 2. Signing override keys"
say '```'; cat "$EVIDENCE_DIR/P47_SIGNING_KEYS.log" 2>/dev/null; say '```'; say ""

###############################################################################
# 3. Cargo link with -fuse-ld=lld (PATH ld64.lld, no --ld-path)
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
# Target-only shim; linker selection is left to clang (-fuse-ld=lld), which
# resolves ld64.lld from PATH (the deployed #32 wrapper -> LLD 21).
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" -fuse-ld=lld "\$@"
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
probe_sh P51_CARGO_LINK_FUSELD "cargo build (debug) with clang -fuse-ld=lld and PATH ld64.lld" 2400 '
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

say "## 3. Cargo with -fuse-ld=lld"
say "**P51** (exit $(rc_of P51_CARGO_LINK_FUSELD)):"
say '```'; last_lines P51_CARGO_LINK_FUSELD 10; say '```'; say ""

{
    echo ""
    echo "## Probe ledger"
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s."
} >> "$SUMMARY"

echo "round 9 complete: $(wc -l < "$PROBES") probes"
exit 0
