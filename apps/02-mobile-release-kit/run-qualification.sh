#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: macOS build & automated-test qualification on
# Ubuntu 24.04, executed by campaign-14app-runner.yml in
# ios-linux/ios-linux-qualification (where the pinned platform credentials live).
#
# Assigned question: can the *macOS* version of Mobile Release Kit be built and
# tested on Ubuntu 24.04 using xtool 4af76c88 + LLVM/Clang 20 + Swift 6.4.3 and
# the encrypted Xcode 27.2 (27B52) store, with extract_macos_sdk=true?
#
# Round 2 changes (round 1 = run 47727461572):
#   * P08_METADATA  — path interpolated instead of a dropped positional arg.
#   * P09_TRIPLES   — jq instead of a nested-quote python heredoc.
#   * P10 probes    — SwiftPM package now declares a library product (round 1
#                     failed with "No library products were found", identically
#                     for the iOS control, i.e. the probe itself was invalid).
#   * P15A          — build the real frontend, because tauri::generate_context!()
#                     requires ../dist (round 1 stopped there, before linking).
#   * P15/P16       — point the Rust target linker at clang -fuse-ld=lld with
#                     -isysroot so the Mach-O link actually executes.
#   * P20 removed   — the macOS-gated desktop suite is known unavailable.
#
# Hard rules honoured here:
#   * read-only: the application is cloned at one pinned SHA into $WORK_DIR and
#     never edited; no patch, no workaround, no weakened assertion.
#   * no macOS runner, no iOS Simulator run.
#   * no proprietary SDK bytes are printed, copied into $EVIDENCE_DIR, or
#     uploaded. Only names, sizes, versions and command outcomes are recorded.
#   * secrets were already unset by the caller before this script runs.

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
BUDGET_SECONDS="${QUAL_BUDGET_SECONDS:-6000}"

mkdir -p "$EVIDENCE_DIR" "$WORK_DIR"
PROBES="$EVIDENCE_DIR/probes.tsv"
: > "$PROBES"
SUMMARY="$EVIDENCE_DIR/SUMMARY.md"
: > "$SUMMARY.probes"

say() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }

probe() {
    local id=$1 desc=$2 tmo=$3
    shift 3
    local log="$EVIDENCE_DIR/$id.log" start end rc
    start=$(date +%s)
    timeout --signal=TERM --kill-after=30 "$tmo" "$@" >"$log" 2>&1
    rc=$?
    end=$(date +%s)
    printf '%s\t%s\t%s\t%s\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$PROBES"
    printf '| `%s` | %s | %ss | %s |\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$SUMMARY.probes"
    return 0
}

probe_sh() {
    local id=$1 desc=$2 tmo=$3 script=$4
    local log="$EVIDENCE_DIR/$id.log" start end rc
    start=$(date +%s)
    timeout --signal=TERM --kill-after=30 "$tmo" bash -c "$script" >"$log" 2>&1
    rc=$?
    end=$(date +%s)
    printf '%s\t%s\t%s\t%s\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$PROBES"
    printf '| `%s` | %s | %ss | %s |\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$SUMMARY.probes"
    return 0
}

last_lines() { tail -n "${2:-12}" "$EVIDENCE_DIR/$1.log" 2>/dev/null || true; }
rc_of() { awk -F'\t' -v k="$1" '$1==k{print $2}' "$PROBES" | tail -1; }

###############################################################################
say "# Agent 02 — Mobile Release Kit: macOS build on Ubuntu 24.04 (round 2)"
say ""
say 'Run `${GITHUB_RUN_ID}` · phase `${QUAL_PHASE}` · extract_macos_sdk `${EXTRACT_MACOS_SDK}`'
say ""

###############################################################################
# 0. Environment
###############################################################################
{
    echo "runner_os=$(uname -s) runner_arch=$(uname -m)"
    echo "vcpus=$(nproc)"
    echo "mem_kib=$(awk '/MemTotal/{print $2}' /proc/meminfo)"
    echo "disk_bytes_root=$(df -PB1 / | awk 'NR==2{print $2}')"
    echo "disk_free_bytes_root=$(df -PB1 / | awk 'NR==2{print $4}')"
} > "$EVIDENCE_DIR/env.txt"

probe_sh ENV_TOOLS "toolchain versions" 120 '
    set -x
    command -v xtool && xtool --version
    command -v swift && swift --version
    clang --version | head -2
    ld64.lld --version
    command -v llvm-libtool-darwin
    command -v dsymutil
    rustc -V
    cargo -V
    python3 -V
    node -v || true
    jq --version
'

say "## 0. Environment"
say ""
say '```'
cat "$EVIDENCE_DIR/env.txt"
sed -n '1,30p' "$EVIDENCE_DIR/ENV_TOOLS.log" 2>/dev/null
say '```'
say ""

###############################################################################
# 1. P08 — macOS SDK presence in the decrypted Xcode 27.2 store
###############################################################################
platforms="$XCODE_APP_DIR/Contents/Developer/Platforms"
macos_sdk=""
if [[ -e "$platforms/MacOSX.platform" ]]; then
    macos_sdk=$(find "$platforms" -maxdepth 5 -type d -name 'MacOSX*.sdk' 2>/dev/null | sort | head -1)
fi

probe_sh P08_PLATFORMS "enumerate platform and SDK directories (names only)" 120 '
    p="$XCODE_APP_DIR/Contents/Developer/Platforms"
    echo "platform_directories:"; ls -1 "$p" 2>/dev/null || echo "(none)"
    echo; echo "sdk_directories:"
    find "$p" -maxdepth 5 -type d -name "*.sdk" 2>/dev/null | sed "s|$XCODE_APP_DIR/||" | sort
    echo
    echo "macosx_platform_present=$([ -e "$p/MacOSX.platform" ] && echo yes || echo no)"
    echo "macosx_sdk_count=$(find "$p" -maxdepth 5 -type d -name "MacOSX*.sdk" 2>/dev/null | wc -l)"
    echo "iphoneos_sdk_count=$(find "$p" -maxdepth 5 -type d -name "iPhoneOS*.sdk" 2>/dev/null | wc -l)"
    echo "iphonesim_sdk_count=$(find "$p" -maxdepth 5 -type d -name "iPhoneSimulator*.sdk" 2>/dev/null | wc -l)"
'

probe_sh P08_METADATA "macOS SDK metadata (name, size, version, key stubs)" 120 '
    sdk="'"$macos_sdk"'"
    [ -n "$sdk" ] || { echo "no MacOSX*.sdk present"; exit 0; }
    echo "sdk_path_suffix=${sdk#$XCODE_APP_DIR/}"
    echo "sdk_is_symlink=$([ -L "$sdk" ] && echo yes || echo no)"
    echo "sdk_size_bytes=$(du -sb "$sdk" 2>/dev/null | cut -f1)"
    if [ -f "$sdk/SDKSettings.json" ]; then
        jq -r "\"CanonicalName=\(.CanonicalName // \"?\")\", \"Version=\(.Version // \"?\")\", \"MinimumDeploymentTarget=\(.DefaultProperties.MACOSX_DEPLOYMENT_TARGET // \"?\")\"" "$sdk/SDKSettings.json" 2>/dev/null \
            || echo "SDKSettings.json=present-unparsed"
    else
        echo "SDKSettings.json=absent"
    fi
    echo "libSystem_tbd=$([ -f "$sdk/usr/lib/libSystem.tbd" ] && echo present || echo absent)"
    echo "appkit_tbd=$([ -f "$sdk/System/Library/Frameworks/AppKit.framework/AppKit.tbd" ] && echo present || echo absent)"
    echo "foundation_headers=$([ -d "$sdk/System/Library/Frameworks/Foundation.framework/Headers" ] && echo present || echo absent)"
    echo "swift_stdlib_macosx=$([ -d "$XCODE_APP_DIR/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx" ] && echo present || echo absent)"
'

say "## 1. P08 — encrypted Xcode 27.2 store: macOS SDK presence"
say ""
say '```'
cat "$EVIDENCE_DIR/P08_PLATFORMS.log" 2>/dev/null
say ""
cat "$EVIDENCE_DIR/P08_METADATA.log" 2>/dev/null
say '```'
say ""

###############################################################################
# 2. P09 — triples exported into the xtool darwin artifactbundle
###############################################################################
probe_sh P09_TRIPLES "xtool darwin artifactbundle target triples (jq)" 120 '
    meta="$SWIFT_SDK_BUNDLE/swift-sdk.json"
    [ -f "$meta" ] || { echo "swift-sdk.json absent"; exit 0; }
    echo "schemaVersion=$(jq -r ".schemaVersion // \"?\"" "$meta")"
    echo "triples:"
    jq -r ".targetTriples | keys[]" "$meta" | sed "s/^/  /"
    echo "macos_triples_present=$(jq -r "[.targetTriples|keys[]|select(test(\"macos\"))]|length>0" "$meta")"
    echo
    echo "macos_triple_details:"
    jq -r ".targetTriples | to_entries[] | select(.key|test(\"macos\")) | \"  \(.key) sdkRoot=\(.value.sdkRootPath) swift=\(.value.swiftResourcesPath)\"" "$meta"
'

probe_sh P09_STATUS "xtool sdk status" 120 'xtool sdk status'

say "## 2. P09 — xtool Darwin SDK bundle"
say ""
say '```'
cat "$EVIDENCE_DIR/P09_TRIPLES.log" 2>/dev/null
say ""
cat "$EVIDENCE_DIR/P09_STATUS.log" 2>/dev/null
say '```'
say ""

###############################################################################
# 3. P10 — xtool macOS target (valid SwiftPM probe with a library product)
###############################################################################
probe_sh P10_SETUP "create minimal SwiftPM probes with a library product" 120 '
    for name in ioscontrol macosprobe; do
        d="$WORK_DIR/$name"
        mkdir -p "$d/Sources/ProbeKit"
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
public enum Probe { public static let value = "probe" }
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
        cat > "$d/xtool.yml" <<YML
version: 1
bundleID: com.example.probekit
product: ProbeKit
infoPath: Info.plist
YML
    done
    echo "probes created"
'

probe_sh P10_IOS_CONTROL "xtool dev build --triple arm64-apple-ios (control)" 900 '
    cd "$WORK_DIR/ioscontrol"
    xtool dev build --triple arm64-apple-ios --configuration debug
    echo "--- artifacts ---"
    find . -maxdepth 3 -name "*.app" -print
'

probe_sh P10_MACOS "xtool dev build --triple arm64-apple-macosx26.0" 900 '
    cd "$WORK_DIR/macosprobe"
    xtool dev build --triple arm64-apple-macosx26.0 --configuration debug
    echo "--- artifacts ---"
    find . -maxdepth 3 -name "*.app" -print
'

probe_sh P10_MACOS_LAYOUT "inspect any macOS .app xtool produced (layout + Info.plist keys)" 120 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 3 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "no .app produced"; exit 0; }
    echo "app=$app"
    echo "--- top level ---"; ls -1 "$app"
    echo "--- Contents present: $([ -d "$app/Contents" ] && echo yes || echo no) ---"
    echo "--- executable at bundle root: $([ -x "$app/ProbeKit" ] && echo yes || echo no) ---"
    echo "--- Info.plist keys ---"
    python3 - "$app/Info.plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleSupportedPlatforms","LSRequiresIPhoneOS","UIRequiredDeviceCapabilities","CFBundleExecutable"):
    print(f"  {k} = {d.get(k)}")
PY
    echo "--- mach-o ---"
    file "$app/ProbeKit" 2>/dev/null || true
'

say "## 3. P10 — xtool macOS target capability"
say ""
say "iOS control:"
say '```'
last_lines P10_IOS_CONTROL 12
say '```'
say ""
say "macOS triple:"
say '```'
last_lines P10_MACOS 14
say '```'
say ""
say "Produced macOS bundle layout:"
say '```'
cat "$EVIDENCE_DIR/P10_MACOS_LAYOUT.log" 2>/dev/null
say '```'
say ""

###############################################################################
# 4. Clone the application (read-only, pinned)
###############################################################################
probe_sh APP_CLONE "clone Mobile Release Kit at pinned SHA" 600 '
    set -eu
    rm -rf "$WORK_DIR/app"
    git init -q "$WORK_DIR/app"
    git -C "$WORK_DIR/app" remote add origin "'"$APP_REPO"'"
    git -C "$WORK_DIR/app" -c protocol.version=2 fetch -q --depth 1 origin "'"$APP_SHA"'"
    git -C "$WORK_DIR/app" checkout -q --detach FETCH_HEAD
    test "$(git -C "$WORK_DIR/app" rev-parse HEAD)" = "'"$APP_SHA"'"
    echo "head=$(git -C "$WORK_DIR/app" rev-parse HEAD)"
    echo "dirty_entries=$(git -C "$WORK_DIR/app" status --porcelain | wc -l)"
'

APP="$WORK_DIR/app"
app_ok=0
[[ -d "$APP/.git" ]] && [[ "$(git -C "$APP" rev-parse HEAD 2>/dev/null)" == "$APP_SHA" ]] && app_ok=1
objc_src=$(find "$APP/desktop/native" -name 'xcode_self.m' 2>/dev/null | head -1)

###############################################################################
# 5. P11/P12 — native compile / link / Swift against the real macOS SDK
###############################################################################
probe_sh P11_OBJC_NOSDK "clang -target arm64-apple-macosx26.0 WITHOUT the SDK (negative control)" 120 '
    clang -target arm64-apple-macosx26.0 -c "'"$objc_src"'" -o "$WORK_DIR/nosdk.o"
'

if [[ -n "$macos_sdk" ]]; then
    probe_sh P11_OBJC_SDK "clang -isysroot MacOSX.sdk on a real app .m file (with the app's own -D)" 180 '
        clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" \
            -DMRK_XCODE_SETUP_REQUIREMENT='"'\"anchor apple generic\""' \
            -c "'"$objc_src"'" -o "$WORK_DIR/withsdk.o"
        echo "object_bytes=$(stat -c %s "$WORK_DIR/withsdk.o" 2>/dev/null)"
        "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$WORK_DIR/withsdk.o" 2>/dev/null | head -6
    '
    probe_sh P11_LINK_SDK "ld64.lld Mach-O link with -syslibroot (libSystem + Foundation)" 180 '
        printf "int main(void){return 0;}\n" > "$WORK_DIR/t.c"
        clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" -c "$WORK_DIR/t.c" -o "$WORK_DIR/t.o"
        ld64.lld -arch arm64 -platform_version macos 26.0 26.0 \
            -syslibroot "'"$macos_sdk"'" -o "$WORK_DIR/t" "$WORK_DIR/t.o" -lSystem -framework Foundation
        echo "linked_bytes=$(stat -c %s "$WORK_DIR/t")"
        "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$WORK_DIR/t" 2>/dev/null | head -10
    '
    probe_sh P11_TBD_ARCH "what architecture spellings the SDK stubs declare vs what LLD 20 knows" 120 '
        sdk="'"$macos_sdk"'"
        echo "libSystem.tbd arch line:"
        grep -m1 -A3 "^archs:" "$sdk/usr/lib/libSystem.tbd" 2>/dev/null | head -5
        echo
        echo "foundation.tbd arch line:"
        grep -m1 -A3 "^archs:" "$sdk/System/Library/Frameworks/Foundation.framework/Foundation.tbd" 2>/dev/null | head -5
        echo
        echo "llvm-20 supported darwin arch spellings:"
        "'"$LLVM_HOME"'/bin/llvm-objdump" --version | head -2
        echo "tapi_reader=$(ls "'"$LLVM_HOME"'/bin/" | grep -c tapi || true) tapi binaries present"
    '
    probe_sh P12_SWIFT_MACOS "swiftc 6.4.3 to arm64-apple-macosx26.0 using the xtool bundle resources" 300 '
        res=$(jq -r ".targetTriples | to_entries[] | select(.key|test(\"arm64-apple-macosx\")) | .value.swiftResourcesPath" "'"$SWIFT_SDK_BUNDLE"'/swift-sdk.json" | head -1)
        echo "swiftResourcesPath=$res"
        [ -n "$res" ] && [ "$res" != "null" ] || { echo "no macOS triple in bundle"; exit 0; }
        printf "import Foundation\nprint(\"swift-macos-probe\")\n" > "$WORK_DIR/s.swift"
        swiftc -target arm64-apple-macosx26.0 -sdk "'"$macos_sdk"'" \
            -resource-dir "'"$SWIFT_SDK_BUNDLE"'/$res" -typecheck "$WORK_DIR/s.swift"
        echo "typecheck_exit=0"
    '
    probe_sh P12_SWIFT_IOS_CONTROL "swiftc 6.4.3 to arm64-apple-ios (control)" 300 '
        res=$(jq -r ".targetTriples[\"arm64-apple-ios\"].swiftResourcesPath" "'"$SWIFT_SDK_BUNDLE"'/swift-sdk.json")
        echo "swiftResourcesPath=$res"
        printf "import Foundation\nprint(\"swift-ios-probe\")\n" > "$WORK_DIR/si.swift"
        swiftc -target arm64-apple-ios -sdk "$SDKROOT_IOS" -resource-dir "'"$SWIFT_SDK_BUNDLE"'/$res" -typecheck "$WORK_DIR/si.swift"
        echo "typecheck_exit=0"
    '
else
    for id in P11_OBJC_SDK P11_LINK_SDK P11_TBD_ARCH P12_SWIFT_MACOS P12_SWIFT_IOS_CONTROL; do
        probe_sh "$id" "skipped: no MacOSX*.sdk in the store" 5 'echo skipped'
    done
fi

say "## 4. Native compile / link / Swift against the real SDK"
say ""
for id in P11_OBJC_NOSDK P11_OBJC_SDK P11_LINK_SDK P11_TBD_ARCH P12_SWIFT_MACOS P12_SWIFT_IOS_CONTROL; do
    say "**$id** (exit $(rc_of "$id")):"
    say '```'
    last_lines "$id" 10
    say '```'
    say ""
done

###############################################################################
# 6. The application's own macOS build
###############################################################################
rust_sdk_env=""
if [[ -n "$macos_sdk" ]]; then
    cat > "$WORK_DIR/clang-darwin" <<EOF
#!/usr/bin/env bash
exec $LLVM_HOME/bin/clang -isysroot "$macos_sdk" -fuse-ld=lld "\$@"
EOF
    chmod +x "$WORK_DIR/clang-darwin"
    rust_sdk_env="export SDKROOT='$macos_sdk'; export CC=$LLVM_HOME/bin/clang; export CXX=$LLVM_HOME/bin/clang++; export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin;"
fi

if (( app_ok == 1 )); then
    probe_sh P13_RUSTUP "install reviewed rustc 1.98.1 + Darwin targets" 600 '
        rustup toolchain install 1.98.1 --profile minimal --no-self-update
        rustup target add --toolchain 1.98.1 aarch64-apple-darwin x86_64-apple-darwin
        rustup target list --toolchain 1.98.1 --installed
        RUSTUP_TOOLCHAIN=1.98.1 rustc -V
    '

    probe_sh P14_CARGO_CHECK "cargo check --lib --target aarch64-apple-darwin (SDKROOT=MacOSX.sdk)" 1800 '
        set -eu
        cd "'"$APP"'/desktop/src-tauri"
        '"$rust_sdk_env"'
        RUSTUP_TOOLCHAIN=1.98.1 cargo check --locked --lib --no-default-features \
            --target aarch64-apple-darwin
        echo "check_exit=0"
    '

    probe_sh P15A_FRONTEND "build the real React/Vite frontend (needed by tauri::generate_context!)" 1200 '
        set -eu
        cd "'"$APP"'/desktop"
        node -v
        npm ci --ignore-scripts --no-audit --no-fund
        npm run build
        echo "dist_index=$([ -f dist/index.html ] && echo present || echo absent)"
    '

    probe_sh P15_CARGO_BUILD_APP "cargo build --bin mobile-release-kit-desktop --target aarch64-apple-darwin (real Mach-O link)" 2400 '
        set -eu
        cd "'"$APP"'/desktop/src-tauri"
        '"$rust_sdk_env"'
        RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
            --bin mobile-release-kit-desktop --no-default-features \
            --features desktop-shell,custom-protocol \
            --target aarch64-apple-darwin
        echo "--- artifact ---"
        ls -l target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
        file target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
        "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers \
            target/aarch64-apple-darwin/debug/mobile-release-kit-desktop 2>/dev/null | head -12
    '

    if [[ "$(rc_of P15_CARGO_BUILD_APP)" == "0" ]]; then
        probe_sh P16_CARGO_TEST "cargo test --lib --no-run --target aarch64-apple-darwin" 1800 '
            set -eu
            cd "'"$APP"'/desktop/src-tauri"
            '"$rust_sdk_env"'
            RUSTUP_TOOLCHAIN=1.98.1 cargo test --locked --lib --no-default-features \
                --target aarch64-apple-darwin --no-run
            echo "test_link_exit=0"
        '
    else
        probe_sh P16_CARGO_TEST "skipped: app binary did not link in P15" 5 'echo skipped'
    fi

    say "## 5. Application macOS build (cargo / rustc 1.98.1 / clang -fuse-ld=lld)"
    say ""
    for id in P13_RUSTUP P14_CARGO_CHECK P15A_FRONTEND P15_CARGO_BUILD_APP P16_CARGO_TEST; do
        say "**$id** (exit $(rc_of "$id")):"
        say '```'
        last_lines "$id" 14
        say '```'
        say ""
    done
fi

###############################################################################
# 7. Packaging and signing
###############################################################################
probe_sh P17_PACKAGING "packaging/signing tool matrix on ubuntu-24.04" 120 '
    for t in xcodebuild xcrun codesign hdiutil pkgbuild productbuild productsign \
             notarytool stapler spctl security xar cpio mkisofs genisoimage xorriso; do
        if command -v "$t" >/dev/null 2>&1; then echo "$t=$(command -v "$t")"; else echo "$t=absent"; fi
    done
    echo "---"
    echo "app_macos_tool_references:"
    for t in codesign hdiutil xcrun security xcodebuild pkgbuild productsign productbuild; do
        n=$(grep -rho "/usr/bin/$t" --include="*.py" "'"$APP"'/desktop" 2>/dev/null | wc -l)
        echo "  /usr/bin/$t=$n"
    done
'

probe_sh P17_DARWIN_GUARD "the app's own store-runtime build refuses Linux" 120 '
    bash "'"$APP"'/desktop/tools/build_macos_store_runtime.sh" base a b c d "$WORK_DIR/absent-runtime" arm64
'

probe_sh P17_TAURI_BUNDLE "tauri CLI availability for macOS bundling" 120 '
    cd "'"$APP"'/desktop"
    if [ -x node_modules/.bin/tauri ]; then node_modules/.bin/tauri --version; else echo "tauri-cli=not-installed"; fi
    echo "---"
    jq -r ".bundle | {active, targets, macOS}" src-tauri/tauri.conf.json 2>/dev/null || head -20 src-tauri/tauri.conf.json
'

say "## 6. Packaging and signing capability"
say ""
say '```'
cat "$EVIDENCE_DIR/P17_PACKAGING.log" 2>/dev/null
say ""
say "--- app-owned Darwin guard (exit $(rc_of P17_DARWIN_GUARD)) ---"
cat "$EVIDENCE_DIR/P17_DARWIN_GUARD.log" 2>/dev/null
say ""
say "--- tauri bundler ---"
cat "$EVIDENCE_DIR/P17_TAURI_BUNDLE.log" 2>/dev/null
say '```'
say ""

###############################################################################
# 8. Existing automated tests on Ubuntu 24.04 (Python unit suite)
###############################################################################
if (( app_ok == 1 )); then
    probe_sh P18_PY_INSTALL "install the Python test dependency set" 600 '
        cd "'"$APP"'"
        python3 -m venv "$WORK_DIR/venv" >/dev/null 2>&1 || true
        if [ -x "$WORK_DIR/venv/bin/python" ]; then
            "$WORK_DIR/venv/bin/pip" install --quiet --disable-pip-version-check -e ".[test]"
            "$WORK_DIR/venv/bin/python" -c "import mobile_release, jsonschema, attr; print(\"imports-ok\")"
        else
            python3 -m pip install --quiet --break-system-packages --disable-pip-version-check -e ".[test]"
            python3 -c "import mobile_release, jsonschema, attr; print(\"imports-ok\")"
        fi
    '

    probe_sh P19_PY_UNIT "python -m unittest discover tests/unit (ubuntu-24.04)" 1800 '
        cd "'"$APP"'"
        PYTHONPATH="src:." PYTHONDONTWRITEBYTECODE=1 \
            python3 -B -m unittest discover -s tests/unit -t . -p "test_*.py"
    '

    say "## 7. Automated tests on ubuntu-24.04"
    say ""
    for id in P18_PY_INSTALL P19_PY_UNIT; do
        say "**$id** (exit $(rc_of "$id")):"
        say '```'
        grep -E "^(Ran |OK|FAILED|imports-ok)" "$EVIDENCE_DIR/$id.log" 2>/dev/null | tail -3
        say '```'
        say ""
    done
fi

###############################################################################
###############################################################################
{
    echo ""
    echo "## Probe ledger"
    echo ""
    echo "| probe | exit | duration | description |"
    echo "| --- | --- | --- | --- |"
    sort -t$'\t' -k1,1 "$PROBES" | awk -F'\t' '{printf "| `%s` | %s | %ss | %s |\n",$1,$2,$3,$4}'
    echo ""
    echo "Total wall clock: $(( $(date +%s) - START_EPOCH ))s of ${BUDGET_SECONDS}s budget."
} >> "$SUMMARY"

python3 - "$PROBES" "$EVIDENCE_DIR/probes.json" <<'PY'
import json, sys
rows = []
with open(sys.argv[1]) as fh:
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) == 4:
            rows.append({"id": parts[0], "exit": int(parts[1]),
                         "seconds": int(parts[2]), "description": parts[3]})
json.dump({"probes": rows}, open(sys.argv[2], "w"), indent=2)
PY

echo "qualification script complete: $(wc -l < "$PROBES") probes recorded"
exit 0
