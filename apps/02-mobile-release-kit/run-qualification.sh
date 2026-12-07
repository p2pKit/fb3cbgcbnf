#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: macOS build & automated-test qualification on
# Ubuntu 24.04, executed by campaign-14app-runner.yml in
# ios-linux/ios-linux-qualification (where the pinned platform credentials live).
#
# Assigned question: can the *macOS* version of Mobile Release Kit be built and
# tested on Ubuntu 24.04 using xtool 4af76c88 + LLVM/Clang 20 + Swift 6.4.3 and
# the encrypted Xcode 27.2 (27B52) store, with extract_macos_sdk=true?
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
BUDGET_SECONDS="${QUAL_BUDGET_SECONDS:-5700}"   # stay inside the 120 min job cap

mkdir -p "$EVIDENCE_DIR" "$WORK_DIR"
PROBES="$EVIDENCE_DIR/probes.tsv"
: > "$PROBES"
SUMMARY="$EVIDENCE_DIR/SUMMARY.md"

say() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }

remaining() { echo $(( BUDGET_SECONDS - ( $(date +%s) - START_EPOCH ) )); }

# Run one probe: id, human description, timeout seconds, command...
probe() {
    local id=$1 desc=$2 tmo=$3
    shift 3
    local log="$EVIDENCE_DIR/$id.log"
    local start end rc
    start=$(date +%s)
    timeout --signal=TERM --kill-after=30 "$tmo" "$@" >"$log" 2>&1
    rc=$?
    end=$(date +%s)
    printf '%s\t%s\t%s\t%s\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$PROBES"
    printf '| `%s` | %s | %ss | %s |\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$SUMMARY.probes"
    return 0
}

# Same, but the command is a shell string (needs pipes/redirections).
probe_sh() {
    local id=$1 desc=$2 tmo=$3 script=$4
    local log="$EVIDENCE_DIR/$id.log"
    local start end rc
    start=$(date +%s)
    timeout --signal=TERM --kill-after=30 "$tmo" bash -c "$script" >"$log" 2>&1
    rc=$?
    end=$(date +%s)
    printf '%s\t%s\t%s\t%s\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$PROBES"
    printf '| `%s` | %s | %ss | %s |\n' "$id" "$rc" "$(( end - start ))" "$desc" >> "$SUMMARY.probes"
    return 0
}

first_lines() { head -n "${2:-12}" "$EVIDENCE_DIR/$1.log" 2>/dev/null || true; }
last_lines()  { tail -n "${2:-12}" "$EVIDENCE_DIR/$1.log" 2>/dev/null || true; }

###############################################################################
say "# Agent 02 — Mobile Release Kit: macOS build on Ubuntu 24.04"
say ""
say "Run: \`${GITHUB_RUN_ID:-local}\` attempt \`${GITHUB_RUN_ATTEMPT:-0}\` · phase \`${QUAL_PHASE:-}\` · extract_macos_sdk \`${EXTRACT_MACOS_SDK:-}\`"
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
    command -v xtool  && xtool --version
    command -v swift  && swift --version
    command -v clang  && clang --version | head -2
    command -v ld64.lld && ld64.lld --version
    command -v llvm-libtool-darwin
    command -v dsymutil
    command -v rustc && rustc -V
    command -v cargo && cargo -V
    python3 -V
    node -v || true
    [ -n "${XTOOL_BIN:-}" ] && echo "XTOOL_BIN=$XTOOL_BIN"
'

say "## 0. Environment"
say ""
say '```'
cat "$EVIDENCE_DIR/env.txt"
say '```'
say ""
say "Toolchain:" 
say '```'
cat "$EVIDENCE_DIR/ENV_TOOLS.log" 2>/dev/null | sed -n '1,40p'
say '```'
say ""

###############################################################################
# 1. P08 — does the encrypted Xcode 27.2 store contain MacOSX.platform / SDKs?
#    Names, versions and sizes only. No SDK bytes are read into evidence.
###############################################################################
platforms="$XCODE_APP_DIR/Contents/Developer/Platforms"
macos_sdk=""
macos_sdk_count=0

probe_sh P08_PLATFORMS "enumerate platform directories in the decrypted store" 120 '
    set -u
    p="$XCODE_APP_DIR/Contents/Developer/Platforms"
    echo "platform_directories:"
    ls -1 "$p" 2>/dev/null || echo "(none)"
    echo
    echo "sdk_directories:"
    find "$p" -maxdepth 5 -type d -name "*.sdk" 2>/dev/null | sed "s|$XCODE_APP_DIR/||" | sort
    echo
    echo "macosx_platform_present=$([ -e "$p/MacOSX.platform" ] && echo yes || echo no)"
    echo "macosx_sdk_count=$(find "$p" -maxdepth 5 -type d -name "MacOSX*.sdk" 2>/dev/null | wc -l)"
    echo "iphoneos_sdk_count=$(find "$p" -maxdepth 5 -type d -name "iPhoneOS*.sdk" 2>/dev/null | wc -l)"
    echo "iphonesim_sdk_count=$(find "$p" -maxdepth 5 -type d -name "iPhoneSimulator*.sdk" 2>/dev/null | wc -l)"
'

if [[ -e "$platforms/MacOSX.platform" ]]; then
    macos_sdk_count=$(find "$platforms" -maxdepth 5 -type d -name 'MacOSX*.sdk' 2>/dev/null | wc -l)
    macos_sdk=$(find "$platforms" -maxdepth 5 -type d -name 'MacOSX*.sdk' 2>/dev/null | sort | head -1)
fi

probe_sh P08_METADATA "macOS SDK metadata (canonical name, version, size only)" 120 '
    set -u
    sdk="$1"
    [ -n "$sdk" ] || { echo "no MacOSX*.sdk present"; exit 0; }
    echo "sdk_dirname=$(basename "$sdk")"
    echo "sdk_size_bytes=$(du -sb "$sdk" 2>/dev/null | cut -f1)"
    if [ -f "$sdk/SDKSettings.json" ]; then
        python3 - "$sdk/SDKSettings.json" <<PY
import json,sys
d=json.load(open(sys.argv[1]))
for k in ("CanonicalName","Version","DisplayName","MinimumSDKVersion","MaximumDeploymentTarget"):
    if k in d: print(f"{k}={d[k]}")
PY
    else
        echo "SDKSettings.json=absent"
    fi
    echo "libSystem.tbd=$([ -f "$sdk/usr/lib/libSystem.tbd" ] && echo present || echo absent)"
    echo "appkit_framework_stub=$([ -f "$sdk/System/Library/Frameworks/AppKit.framework/AppKit.tbd" ] && echo present || echo absent)"
    echo "foundation_headers=$([ -d "$sdk/System/Library/Frameworks/Foundation.framework/Headers" ] && echo present || echo absent)"
' _ "$macos_sdk"

say "## 1. P08 — encrypted Xcode 27.2 store inventory (macOS SDK preserved?)"
say ""
say '```'
cat "$EVIDENCE_DIR/P08_PLATFORMS.log" 2>/dev/null
say '```'
say ""
say '```'
cat "$EVIDENCE_DIR/P08_METADATA.log" 2>/dev/null
say '```'
say ""

###############################################################################
# 2. P09 — what Apple triples did `xtool sdk install --slim` actually export?
###############################################################################
probe_sh P09_TRIPLES "xtool darwin artifactbundle target triples" 120 '
    set -u
    meta="$SWIFT_SDK_BUNDLE/swift-sdk.json"
    echo "bundle=$SWIFT_SDK_BUNDLE"
    [ -f "$meta" ] || { echo "swift-sdk.json absent"; exit 0; }
    echo "schemaVersion=$(python3 -c "import json;print(json.load(open(\"$meta\")).get(\"schemaVersion\",\"?\"))")"
    echo "target_triples:"
    python3 - "$meta" <<PY
import json,sys
d=json.load(open(sys.argv[1]))
for t in sorted(d.get("targetTriples",{})):
    v=d["targetTriples"][t]
    print(f"  {t} -> {v.get(\"sdkRootPath\",\"?\")}")
PY
    echo "macos_triples_present=$(python3 - "$meta" <<PY
import json,sys
d=json.load(open(sys.argv[1]))
print("yes" if any("macos" in t for t in d.get("targetTriples",{})) else "no")
PY
)"
'

say "## 2. P09 — xtool Darwin SDK bundle triples"
say ""
say '```'
cat "$EVIDENCE_DIR/P09_TRIPLES.log" 2>/dev/null
say '```'
say ""

###############################################################################
# 3. P10 — xtool macOS target capability, with an iOS control
###############################################################################
probe_sh P10_SETUP "create minimal SwiftPM probes (macOS + iOS control) in WORK_DIR" 120 '
    set -eu
    for name in macroprobe macprobe; do
        d="$WORK_DIR/$name"
        mkdir -p "$d/Sources/$name"
        cat > "$d/Package.swift" <<SWIFT
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "$name",
    targets: [.executableTarget(name: "$name")]
)
SWIFT
        cat > "$d/Sources/$name/main.swift" <<SWIFT
import Foundation
print("probe-ok", CommandLine.arguments.count)
SWIFT
    done
    echo "probes created under $WORK_DIR"
'

# Control: iOS triple must work in this harness (rules out a broken harness).
probe_sh P10_IOS_CONTROL "xtool dev build --triple arm64-apple-ios (control)" 900 '
    cd "$WORK_DIR/macroprobe"
    xtool dev build --triple arm64-apple-ios --configuration debug
    echo "---"
    find . -maxdepth 3 -name "*.app" -o -maxdepth 3 -name "macroprobe" | head
'

probe_sh P10_MACOS "xtool dev build --triple arm64-apple-macosx26.0" 900 '
    cd "$WORK_DIR/macprobe"
    xtool dev build --triple arm64-apple-macosx26.0 --configuration debug
    echo "--- artifact layout ---"
    find . -maxdepth 4 -name "*.app" | head
'

say "## 3. P10 — xtool macOS target"
say ""
say "iOS control (proves the harness works):"
say ""
say '```'
last_lines P10_IOS_CONTROL 16
say '```'
say ""
say "macOS triple:"
say ""
say '```'
last_lines P10_MACOS 20
say '```'
say ""

###############################################################################
# 4. Clone the application at the pinned revision (read-only)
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
    echo "clean=$(git -C "$WORK_DIR/app" status --porcelain | wc -l) dirty entries"
'

APP="$WORK_DIR/app"
app_ok=0
[[ -d "$APP/.git" ]] && [[ "$(git -C "$APP" rev-parse HEAD 2>/dev/null)" == "$APP_SHA" ]] && app_ok=1

###############################################################################
# 5. Native dependency probes: Objective-C / Mach-O / Swift against the real SDK
###############################################################################
objc_src="$APP/desktop/native/macos-installed-native/src/xcode_self.m"
[[ -f "$objc_src" ]] || objc_src=$(find "$APP/desktop/native" -name '*.m' 2>/dev/null | head -1)

probe_sh P11_OBJC_NOSDK "clang -target arm64-apple-macosx26.0 WITHOUT the SDK" 120 '
    clang -target arm64-apple-macosx26.0 -c "'"$objc_src"'" -o "$WORK_DIR/nosdk.o"
'

if [[ -n "$macos_sdk" ]]; then
    probe_sh P11_OBJC_SDK "clang -target arm64-apple-macosx26.0 -isysroot <MacOSX.sdk> on a real app .m file" 180 '
        clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" -c "'"$objc_src"'" -o "$WORK_DIR/withsdk.o"
        echo "object_written=$(stat -c %s "$WORK_DIR/withsdk.o" 2>/dev/null)"
        "$LLVM_HOME/bin/llvm-objdump" --macho --private-headers "$WORK_DIR/withsdk.o" 2>/dev/null | head -8
    '
    probe_sh P11_LINK_SDK "ld64.lld Mach-O link with -syslibroot (libSystem + Foundation)" 180 '
        set -eu
        printf "int main(void){return 0;}\n" > "$WORK_DIR/t.c"
        clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" -c "$WORK_DIR/t.c" -o "$WORK_DIR/t.o"
        ld64.lld -arch arm64 -platform_version macos 26.0 26.0 \
            -syslibroot "'"$macos_sdk"'" -o "$WORK_DIR/t" "$WORK_DIR/t.o" -lSystem -framework Foundation
        echo "linked_binary_bytes=$(stat -c %s "$WORK_DIR/t")"
        file "$WORK_DIR/t" 2>/dev/null || true
        "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$WORK_DIR/t" 2>/dev/null | head -12
    '
    probe_sh P11_LIBTOOL_DSYM "llvm-libtool-darwin + dsymutil on the linked Mach-O" 180 '
        set -u
        [[ -f "$WORK_DIR/t" ]] || { echo "no linked binary from P11_LINK_SDK"; exit 0; }
        llvm-libtool-darwin -static -o "$WORK_DIR/libprobe.a" "$WORK_DIR/t.o" && echo "static_lib_ok"
        dsymutil "$WORK_DIR/t" -o "$WORK_DIR/t.dSYM" && echo "dsymutil_ok=$(find "$WORK_DIR/t.dSYM" -type f | wc -l) files"
    '
    probe_sh P12_SWIFT_MACOS "swiftc 6.4.3 cross-compile to arm64-apple-macosx26.0 with the xtool bundle" 300 '
        set -u
        res=$(python3 - "'"$SWIFT_SDK_BUNDLE"'/swift-sdk.json" <<PY
import json,sys
d=json.load(open(sys.argv[1]))
t=d.get("targetTriples",{}).get("arm64-apple-macosx",{}) or d.get("targetTriples",{}).get("arm64-apple-macosx26.0",{})
print(t.get("swiftResourcesPath",""))
PY
)
        echo "swiftResourcesPath=$res"
        [ -n "$res" ] || { echo "no macOS triple in the artifactbundle -> Linux swiftc cannot target macOS"; exit 0; }
        printf "import Foundation\nprint(\"swift-macos-probe\")\n" > "$WORK_DIR/s.swift"
        swiftc -target arm64-apple-macosx26.0 -sdk "'"$macos_sdk"'" \
            -resource-dir "'"$SWIFT_SDK_BUNDLE"'/$res" -typecheck "$WORK_DIR/s.swift"
    '
else
    probe_sh P11_OBJC_SDK "skipped: no MacOSX*.sdk in the decrypted store" 5 'echo "skipped"'
    probe_sh P11_LINK_SDK "skipped: no MacOSX*.sdk in the decrypted store" 5 'echo "skipped"'
    probe_sh P11_LIBTOOL_DSYM "skipped: no MacOSX*.sdk in the decrypted store" 5 'echo "skipped"'
    probe_sh P12_SWIFT_MACOS "skipped: no MacOSX*.sdk in the decrypted store" 5 'echo "skipped"'
fi

say "## 4. Native dependencies against the real store"
say ""
say '```'
say "--- P11_OBJC_NOSDK (no SDK, expected failure) ---"
last_lines P11_OBJC_NOSDK 6
say ""
say "--- P11_OBJC_SDK (with MacOSX.sdk) ---"
last_lines P11_OBJC_SDK 10
say ""
say "--- P11_LINK_SDK ---"
last_lines P11_LINK_SDK 14
say ""
say "--- P11_LIBTOOL_DSYM ---"
last_lines P11_LIBTOOL_DSYM 8
say ""
say "--- P12_SWIFT_MACOS ---"
last_lines P12_SWIFT_MACOS 12
say '```'
say ""

###############################################################################
# 6. The application's own macOS build (cargo, rustc 1.98.1 tuple)
###############################################################################
if (( app_ok == 1 )); then
    rust_sdk_env=""
    [[ -n "$macos_sdk" ]] && rust_sdk_env="export SDKROOT='$macos_sdk'; export CC=$LLVM_HOME/bin/clang; export CXX=$LLVM_HOME/bin/clang++;"

    probe_sh P13_RUSTUP "install the exact reviewed rustc 1.98.1 + Darwin targets" 600 '
        rustup toolchain install 1.98.1 --profile minimal --no-self-update
        rustup target add --toolchain 1.98.1 aarch64-apple-darwin x86_64-apple-darwin
        rustup target list --toolchain 1.98.1 --installed
        RUSTUP_TOOLCHAIN=1.98.1 rustc -V
    '

    probe_sh P14_CARGO_CHECK "cargo check --lib --target aarch64-apple-darwin (SDKROOT=MacOSX.sdk)" 1800 '
        cd "'"$APP"'/desktop/src-tauri"
        '"$rust_sdk_env"'
        RUSTUP_TOOLCHAIN=1.98.1 cargo check --locked --lib --no-default-features \
            --target aarch64-apple-darwin
    '

    probe_sh P15_CARGO_BUILD_APP "cargo build --bin mobile-release-kit-desktop --target aarch64-apple-darwin" 2400 '
        cd "'"$APP"'/desktop/src-tauri"
        '"$rust_sdk_env"'
        RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
            --bin mobile-release-kit-desktop --no-default-features \
            --features desktop-shell,custom-protocol \
            --target aarch64-apple-darwin
        echo "--- artifact ---"
        ls -l target/aarch64-apple-darwin/debug/mobile-release-kit-desktop 2>/dev/null || true
        file target/aarch64-apple-darwin/debug/mobile-release-kit-desktop 2>/dev/null || true
    '

    probe_sh P16_CARGO_TEST "cargo test --lib --target aarch64-apple-darwin (compile-only attempt)" 1200 '
        cd "'"$APP"'/desktop/src-tauri"
        '"$rust_sdk_env"'
        RUSTUP_TOOLCHAIN=1.98.1 cargo test --locked --lib --no-default-features \
            --target aarch64-apple-darwin --no-run
    '

    say "## 5. Application macOS build (cargo / rustc 1.98.1)"
    say ""
    say '```'
    say "--- P13 rustup ---"
    last_lines P13_RUSTUP 6
    say ""
    say "--- P14 cargo check ---"
    last_lines P14_CARGO_CHECK 18
    say ""
    say "--- P15 cargo build (app binary) ---"
    last_lines P15_CARGO_BUILD_APP 18
    say ""
    say "--- P16 cargo test --no-run ---"
    last_lines P16_CARGO_TEST 10
    say '```'
    say ""
else
    say "## 5. Application macOS build — SKIPPED (clone failed)"
    say ""
fi

###############################################################################
# 7. Packaging and signing capability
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
    if [ -x node_modules/.bin/tauri ]; then node_modules/.bin/tauri --version; else echo "tauri-cli=not-installed (npm ci not run)"; fi
    echo "---"
    grep -n "\"bundle\"\|targets" src-tauri/tauri.conf.json | head -12 || true
'

say "## 6. Packaging and signing capability"
say ""
say '```'
cat "$EVIDENCE_DIR/P17_PACKAGING.log" 2>/dev/null
say ""
say "--- app-owned Darwin guard ---"
cat "$EVIDENCE_DIR/P17_DARWIN_GUARD.log" 2>/dev/null
say ""
say "--- tauri bundler ---"
cat "$EVIDENCE_DIR/P17_TAURI_BUNDLE.log" 2>/dev/null
say '```'
say ""

###############################################################################
# 8. Existing automated tests on Ubuntu 24.04
###############################################################################
if (( app_ok == 1 )); then
    probe_sh P18_PY_INSTALL "install the Python test dependency set" 600 '
        cd "'"$APP"'"
        python3 -m pip install --quiet --disable-pip-version-check -e ".[test]"
        python3 -c "import mobile_release, jsonschema; print(\"imports-ok\")"
    '

    probe_sh P19_PY_UNIT "python -m unittest discover tests/unit (ubuntu-24.04)" 1800 '
        cd "'"$APP"'"
        PYTHONPATH="src:." PYTHONDONTWRITEBYTECODE=1 \
            python3 -B -m unittest discover -s tests/unit -t . -p "test_*.py"
    '

    probe_sh P20_PY_MACOS_GATED "python -m unittest discover tests/desktop -p test_macos_*.py (macOS-gated, informational)" 1200 '
        cd "'"$APP"'"
        PYTHONPATH="src:." PYTHONDONTWRITEBYTECODE=1 \
            python3 -B -m unittest discover -s tests/desktop -t . -p "test_macos_*.py"
    '

    probe_sh P21_NODE "node desktop suite (requires node >= 24 for --test-isolation)" 1200 '
        cd "'"$APP"'/desktop"
        v=$(node -p "process.versions.node" 2>/dev/null || echo none)
        echo "node=$v"
        major=${v%%.*}
        if [ "$major" = "none" ] || [ "$major" -lt 24 ]; then
            echo "skipped: node $v does not support --test-isolation=none (app pins 24.20.0)"
            exit 0
        fi
        npm ci --ignore-scripts --no-audit --no-fund >/dev/null 2>&1
        npm test
    '

    say "## 7. Automated tests on ubuntu-24.04"
    say ""
    say "| probe | exit | result |"
    say "| --- | --- | --- |"
    for id in P18_PY_INSTALL P19_PY_UNIT P20_PY_MACOS_GATED P21_NODE; do
        rc=$(awk -F'\t' -v k="$id" '$1==k{print $2}' "$PROBES")
        line=$(grep -E '^(Ran |OK|FAILED|# (tests|pass|fail)|skipped:)' "$EVIDENCE_DIR/$id.log" 2>/dev/null | tr '\n' ' ')
        say "| \`$id\` | ${rc:-?} | ${line:-see log} |"
    done
    say ""
    say "Python unit tail:"
    say ""
    say '```'
    last_lines P19_PY_UNIT 12
    say '```'
    say ""
    say "Node tail:"
    say ""
    say '```'
    last_lines P21_NODE 15
    say '```'
    say ""
fi

###############################################################################
# 9. Wrap-up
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
} 2>/dev/null >> "$SUMMARY"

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
