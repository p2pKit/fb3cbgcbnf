#!/usr/bin/env bash
# Agent 02 — Mobile Release Kit: macOS build qualification on Ubuntu 24.04 (round 3).
#
# Round 3 exists to close the three questions left open by rounds 1–2:
#   * does the app's Objective-C compile cleanly against the store's MacOSX.sdk
#     once the app's own -D is supplied (round 2 lost the quoting to the shell)?
#   * does the *application's* own Mach-O link fail on the Xcode 27.2 stub format
#     when rustc is pointed at clang -fuse-ld=lld (round 2's wrapper dropped
#     --target, so clang rejected -arch before reaching the linker)?
#   * is the Xcode 27.2 macOS .tbd failure specific to the macOS SDK, i.e. does
#     the same LLD parse the iPhoneOS stubs (which xtool builds use daily)?
#
# Everything else (xtool macOS triple, store inventory, packaging) is re-run so
# this round is self-contained evidence.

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
PROBES="$EVIDENCE_DIR/probes.tsv"; : > "$PROBES"
SUMMARY="$EVIDENCE_DIR/SUMMARY.md"; : > "$SUMMARY"; : > "$SUMMARY.probes"

say() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }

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

say "# Agent 02 — Mobile Release Kit: macOS build on Ubuntu 24.04 (round 3)"
say ""

###############################################################################
# 0. Environment
###############################################################################
{ echo "runner_os=$(uname -s) runner_arch=$(uname -m)"
  echo "vcpus=$(nproc)"
  echo "mem_kib=$(awk '/MemTotal/{print $2}' /proc/meminfo)"
  echo "disk_free_bytes_root=$(df -PB1 / | awk 'NR==2{print $4}')"; } > "$EVIDENCE_DIR/env.txt"

probe_sh ENV_TOOLS "toolchain versions" 120 '
    xtool --version; swift --version | head -2; clang --version | head -1
    ld64.lld --version; rustc -V; python3 -V
'

say "## 0. Environment"
say '```'; cat "$EVIDENCE_DIR/env.txt"; sed -n '1,12p' "$EVIDENCE_DIR/ENV_TOOLS.log"; say '```'; say ""

###############################################################################
# 1. Store + SDK inventory
###############################################################################
platforms="$XCODE_APP_DIR/Contents/Developer/Platforms"
macos_sdk=$(find "$platforms" -maxdepth 5 -type d -name 'MacOSX*.sdk' 2>/dev/null | sort | head -1)
ios_sdk="${SDKROOT_IOS:-}"

probe_sh P08_PLATFORMS "platform + SDK directory inventory (names only)" 120 '
    p="$XCODE_APP_DIR/Contents/Developer/Platforms"
    ls -1 "$p" 2>/dev/null
    find "$p" -maxdepth 5 -type d -name "*.sdk" 2>/dev/null | sed "s|$XCODE_APP_DIR/||" | sort
'

probe_sh P08_METADATA "macOS SDK version/size/stub presence" 120 '
    sdk="'"$macos_sdk"'"
    echo "sdk_suffix=${sdk#$XCODE_APP_DIR/}"
    echo "sdk_bytes=$(du -sb "$sdk" | cut -f1)"
    jq -r "\"canonical=\(.CanonicalName) version=\(.Version)\"" "$sdk/SDKSettings.json" 2>/dev/null || echo "canonical=?"
    echo "libSystem_tbd=$([ -f "$sdk/usr/lib/libSystem.tbd" ] && echo present || echo absent)"
    echo "appkit_tbd=$([ -f "$sdk/System/Library/Frameworks/AppKit.framework/AppKit.tbd" ] && echo present || echo absent)"
'

probe_sh P09_TRIPLES "xtool artifactbundle triples" 120 '
    jq -r ".targetTriples|keys[]" "'"$SWIFT_SDK_BUNDLE"'/swift-sdk.json" | sed "s/^/  /"
'

say "## 1. Store / SDK"
say '```'
cat "$EVIDENCE_DIR/P08_PLATFORMS.log" "$EVIDENCE_DIR/P08_METADATA.log" "$EVIDENCE_DIR/P09_TRIPLES.log" 2>/dev/null
say '```'; say ""

###############################################################################
# 2. P10 — xtool macOS triple, with a probe that has a real entry point
###############################################################################
probe_sh P10_SETUP "SwiftPM probes with a library product and @main entry point" 120 '
    for name in ioscontrol macosprobe; do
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

probe_sh P10_IOS_CONTROL "xtool dev build --triple arm64-apple-ios (control)" 900 '
    cd "$WORK_DIR/ioscontrol"
    xtool dev build --triple arm64-apple-ios --configuration debug
    echo "--- artifacts ---"; find . -maxdepth 3 -name "*.app" -print
'

probe_sh P10_MACOS "xtool dev build --triple arm64-apple-macosx26.0" 900 '
    cd "$WORK_DIR/macosprobe"
    xtool dev build --triple arm64-apple-macosx26.0 --configuration debug
    echo "--- artifacts ---"; find . -maxdepth 3 -name "*.app" -print
'

probe_sh P10_MACOS_LAYOUT "any macOS .app produced by xtool: layout + Info.plist" 120 '
    app=$(find "$WORK_DIR/macosprobe" -maxdepth 3 -name "*.app" | head -1)
    [ -n "$app" ] || { echo "no .app produced"; exit 0; }
    ls -1 "$app"
    echo "has_Contents=$([ -d "$app/Contents" ] && echo yes || echo no)"
    python3 - "$app/Info.plist" <<PY
import plistlib,sys
d=plistlib.load(open(sys.argv[1],"rb"))
for k in ("CFBundleSupportedPlatforms","LSRequiresIPhoneOS","UIRequiredDeviceCapabilities"):
    print(f"{k}={d.get(k)}")
PY
'

say "## 2. xtool macOS triple"
say '```'
say "--- iOS control (exit $(rc_of P10_IOS_CONTROL)) ---"; last_lines P10_IOS_CONTROL 8
say "--- macOS (exit $(rc_of P10_MACOS)) ---"; last_lines P10_MACOS 12
say "--- layout ---"; cat "$EVIDENCE_DIR/P10_MACOS_LAYOUT.log" 2>/dev/null
say '```'; say ""

###############################################################################
# 3. Objective-C: negative control, then with the SDK and the app's own -D
###############################################################################
probe_sh APP_CLONE "clone app at pinned SHA" 600 '
    set -eu
    rm -rf "$WORK_DIR/app"; git init -q "$WORK_DIR/app"
    git -C "$WORK_DIR/app" remote add origin "'"$APP_REPO"'"
    git -C "$WORK_DIR/app" -c protocol.version=2 fetch -q --depth 1 origin "'"$APP_SHA"'"
    git -C "$WORK_DIR/app" checkout -q --detach FETCH_HEAD
    test "$(git -C "$WORK_DIR/app" rev-parse HEAD)" = "'"$APP_SHA"'"
    echo "head=$(git -C "$WORK_DIR/app" rev-parse HEAD) dirty=$(git -C "$WORK_DIR/app" status --porcelain | wc -l)"
'
APP="$WORK_DIR/app"
app_ok=0; [[ -d "$APP/.git" ]] && app_ok=1

objc_native="$APP/desktop/native/macos-installed-native/src/native.m"
objc_self="$APP/desktop/native/macos-installed-native/src/xcode_self.m"
printf '#define MRK_XCODE_SETUP_REQUIREMENT "anchor apple generic"\n' > "$WORK_DIR/app-defs.h"

probe_sh P11_OBJC_NOSDK "negative control: clang -target arm64-apple-macosx without a sysroot" 120 '
    clang -target arm64-apple-macosx26.0 -c "'"$objc_native"'" -o "$WORK_DIR/nosdk.o"
'

probe_sh P11_OBJC_SDK "clang -isysroot MacOSX.sdk on the app's native.m (Foundation/AppKit)" 180 '
    set -eu
    clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" \
        -c "'"$objc_native"'" -o "$WORK_DIR/native.o"
    echo "object_bytes=$(stat -c %s "$WORK_DIR/native.o")"
    "'"$LLVM_HOME"'/bin/llvm-objdump" --macho --private-headers "$WORK_DIR/native.o" | head -8
'

probe_sh P11_OBJC_SDK_XCODE "clang + the app's own required -D on xcode_self.m" 180 '
    set -eu
    clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" \
        -include "$WORK_DIR/app-defs.h" \
        -c "'"$objc_self"'" -o "$WORK_DIR/xcode_self.o"
    echo "object_bytes=$(stat -c %s "$WORK_DIR/xcode_self.o")"
'

say "## 3. Objective-C against the real macOS SDK"
for id in P11_OBJC_NOSDK P11_OBJC_SDK P11_OBJC_SDK_XCODE; do
    say "**$id** (exit $(rc_of "$id")):"; say '```'; last_lines "$id" 8; say '```'; say ""
done

###############################################################################
# 4. Linker: macOS stubs vs iOS stubs (same ld64.lld, same host)
###############################################################################
probe_sh P11_LINK_MACOS "ld64.lld mdash Mach-O link against MacOSX.sdk (-lSystem -framework Foundation)" 180 '
    printf "int main(void){return 0;}\n" > "$WORK_DIR/t.c"
    clang -target arm64-apple-macosx26.0 -isysroot "'"$macos_sdk"'" -c "$WORK_DIR/t.c" -o "$WORK_DIR/t.o"
    ld64.lld -arch arm64 -platform_version macos 26.0 26.0 \
        -syslibroot "'"$macos_sdk"'" -o "$WORK_DIR/t" "$WORK_DIR/t.o" -lSystem -framework Foundation
    echo "linked_bytes=$(stat -c %s "$WORK_DIR/t")"
'

probe_sh P24_LINK_IOS_CONTROL "ld64.lld Mach-O link against iPhoneOS.sdk (control)" 180 '
    sdk="'"$ios_sdk"'"
    [ -n "$sdk" ] || { echo "no SDKROOT_IOS"; exit 0; }
    printf "int main(void){return 0;}\n" > "$WORK_DIR/ti.c"
    clang -target arm64-apple-ios15.0 -isysroot "$sdk" -c "$WORK_DIR/ti.c" -o "$WORK_DIR/ti.o"
    ld64.lld -arch arm64 -platform_version ios 15.0 15.0 \
        -syslibroot "$sdk" -o "$WORK_DIR/ti" "$WORK_DIR/ti.o" -lSystem
    echo "linked_bytes=$(stat -c %s "$WORK_DIR/ti")"
'

probe_sh P25_TBD_ARCH_TOKENS "architecture tokens declared by the macOS vs iOS libSystem stubs" 120 '
    # Extract only architecture identifiers from the first lines of each stub.
    for kind in macos ios; do
        case $kind in
            macos) f="'"$macos_sdk"'/usr/lib/libSystem.tbd";;
            ios)   f="'"$ios_sdk"'/usr/lib/libSystem.tbd";;
        esac
        echo "$kind stub:"
        if [ -f "$f" ]; then
            head -n 12 "$f" | grep -oE "[a-z0-9_]+-[a-z0-9]+|\barm64e[a-z0-9._-]*" | sort -u | sed "s/^/  /"
        else
            echo "  absent"
        fi
    done
'

say "## 4. Linker boundary"
for id in P11_LINK_MACOS P24_LINK_IOS_CONTROL P25_TBD_ARCH_TOKENS; do
    say "**$id** (exit $(rc_of "$id")):"; say '```'; last_lines "$id" 12; say '```'; say ""
done

###############################################################################
# 5. The application's own macOS link
###############################################################################
cat > "$WORK_DIR/clang-darwin" <<EOF
#!/usr/bin/env bash
exec $LLVM_HOME/bin/clang --target=arm64-apple-macosx26.0 -isysroot "$macos_sdk" -fuse-ld=lld "\$@"
EOF
chmod +x "$WORK_DIR/clang-darwin"

if (( app_ok == 1 )); then
    probe_sh P13_RUSTUP "rustc 1.98.1 + Darwin targets" 600 '
        rustup toolchain install 1.98.1 --profile minimal --no-self-update
        rustup target add --toolchain 1.98.1 aarch64-apple-darwin
        RUSTUP_TOOLCHAIN=1.98.1 rustc -V
    '
    probe_sh P15A_FRONTEND "build the React/Vite frontend (tauri::generate_context! needs dist/)" 900 '
        set -eu
        cd "'"$APP"'/desktop"
        npm ci --ignore-scripts --no-audit --no-fund
        npm run build
        test -f dist/index.html
        echo dist-ok
    '
    probe_sh P15_APP_LINK "cargo build --bin mobile-release-kit-desktop --target aarch64-apple-darwin" 2400 '
        set -eu
        cd "'"$APP"'/desktop/src-tauri"
        export SDKROOT="'"$macos_sdk"'"
        export CC=$LLVM_HOME/bin/clang CXX=$LLVM_HOME/bin/clang++
        export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin
        RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked \
            --bin mobile-release-kit-desktop --no-default-features \
            --features desktop-shell,custom-protocol \
            --target aarch64-apple-darwin
        ls -l target/aarch64-apple-darwin/debug/mobile-release-kit-desktop
    '
    say "## 5. Application macOS link"
    for id in P13_RUSTUP P15A_FRONTEND P15_APP_LINK; do
        say "**$id** (exit $(rc_of "$id")):"; say '```'; last_lines "$id" 14; say '```'; say ""
    done
fi

###############################################################################
# 6. Packaging / signing
###############################################################################
probe_sh P17_PACKAGING "packaging + signing tool matrix" 120 '
    for t in xcodebuild xcrun codesign hdiutil pkgbuild productbuild productsign notarytool stapler security derq; do
        command -v "$t" >/dev/null 2>&1 && echo "$t=$(command -v "$t")" || echo "$t=absent"
    done
    echo "--- app references ---"
    for t in codesign hdiutil xcrun security xcodebuild pkgbuild productsign; do
        echo "/usr/bin/$t=$(grep -rho "/usr/bin/$t" --include="*.py" "'"$APP"'/desktop" 2>/dev/null | wc -l)"
    done
'
probe_sh P17_DARWIN_GUARD "app store-runtime build refuses non-Darwin" 120 '
    bash "'"$APP"'/desktop/tools/build_macos_store_runtime.sh" base a b c d "$WORK_DIR/absent" arm64
'

say "## 6. Packaging / signing"
say '```'
cat "$EVIDENCE_DIR/P17_PACKAGING.log" 2>/dev/null
say "--- app guard (exit $(rc_of P17_DARWIN_GUARD)) ---"
cat "$EVIDENCE_DIR/P17_DARWIN_GUARD.log" 2>/dev/null
say '```'; say ""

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

echo "round 3 complete: $(wc -l < "$PROBES") probes"
exit 0
