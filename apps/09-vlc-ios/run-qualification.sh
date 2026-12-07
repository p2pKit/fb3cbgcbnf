#!/usr/bin/env bash
# =============================================================================
# VLC for iOS — Phase B empirical qualification entry point.
#
# Runs INSIDE ios-linux/ios-linux-qualification :: campaign-14app-runner.yml, after that
# workflow has already provisioned (and hidden the credentials for):
#   xtool 4af76c88, x86sim 0b82626e6, actool, ui-test-actions eb4aa111,
#   decrypted Xcode 27.2 / 27B52 slim SDK installed as darwin.artifactbundle.
#
# Exported by the runner (see BASELINE.md): CAMPAIGN_DIR APP_DIR EVIDENCE_DIR WORK_DIR
#   XTOOL_BIN X86SIM_BIN ACTOOL_BIN UITA_DIR SDKROOT_SIM SDKROOT_IOS SWIFT_SDK_BUNDLE
#   XCODE_APP_DIR LLVM_HOME KOTLIN_LINUX_APPLE QUAL_PHASE QUAL_MODE
#
# Nothing here touches p2pKit/fb3cbgcbnf or vlc-ios sources: the app is cloned into
# $WORK_DIR and every build attempt happens on that disposable copy.
# =============================================================================
set -uo pipefail

PHASE="${QUAL_PHASE:-build}"
MODE="${QUAL_MODE:-1x}"
APP_PIN="7d44018ecc91962a4a46e0cdc0703bfe518b7ce5"
VLCKIT_VERSION="4.0.0-a27"
VLCKIT_ZIP_URL="https://download.videolan.org/cocoapods/unstable/VLCKit-4.0-20261203-1741.zip"

EV="${EVIDENCE_DIR:?EVIDENCE_DIR not set}"
WK="${WORK_DIR:?WORK_DIR not set}"
APP="${APP_DIR:?APP_DIR not set}"
XTOOL="${XTOOL_BIN:-$(command -v xtool || true)}"
mkdir -p "$EV"/{logs,meta,probe,app}

say() { printf '\n=== %s ===\n' "$*"; }

# --- measured execution: wall time, CPU seconds, peak RSS --------------------
measure() { # measure <name> <workdir> -- command...
  local name=$1 dir=$2; shift 3
  python3 "$APP/scripts/measure-exec.py" "$EV/logs/$name.log" "$EV/meta/$name.json" \
    "$dir" -- "$@"
}

rc_of() { # rc_of <measured-step-name>
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["returncode"])' \
    "$EV/meta/$1.json" 2>/dev/null || echo 1
}

record() { # record <json-key> <value>
  python3 - "$EV/meta/facts.json" "$1" "$2" <<'PY'
import json, os, sys
path, key, value = sys.argv[1:4]
data = json.load(open(path)) if os.path.exists(path) else {}
data[key] = value
json.dump(data, open(path, "w"), indent=2)
PY
}

# =============================================================================
say "0. environment"
# =============================================================================
{
  date -u; uname -a; nproc; free -h; df -h / /mnt 2>/dev/null || df -h /
  echo "QUAL_PHASE=$PHASE QUAL_MODE=$MODE"
  echo "XTOOL_BIN=${XTOOL:-unset} X86SIM_BIN=${X86SIM_BIN:-unset} ACTOOL_BIN=${ACTOOL_BIN:-unset}"
  echo "SDKROOT_SIM=${SDKROOT_SIM:-unset}"
  echo "SDKROOT_IOS=${SDKROOT_IOS:-unset}"
  echo "SWIFT_SDK_BUNDLE=${SWIFT_SDK_BUNDLE:-unset}"
  echo "UITA_DIR=${UITA_DIR:-unset} LLVM_HOME=${LLVM_HOME:-unset}"
} 2>&1 | tee "$EV/logs/00-environment.log"

# Big scratch space: the 946 MB VLCKit artifact must not exhaust the 14 GB root FS.
BIG=$WK
if [[ -d /mnt ]] && [[ $(df -Pk /mnt | awk 'NR==2{print $4}') -gt 20000000 ]]; then
  BIG=/mnt/vlc-qual-09
fi
mkdir -p "$BIG"
say "0b. scratch space: $BIG"
df -h "$BIG" 2>&1 | tee -a "$EV/logs/00-environment.log"

# =============================================================================
say "1. toolchain verification"
# =============================================================================
{
  echo "--- xtool ---"; "$XTOOL" --version 2>&1 || echo "xtool --version failed"
  echo "--- swift ---"; swift --version 2>&1 || true
  echo "--- clang ---"; "${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang" --version 2>&1 | head -3 || true
  echo "--- ld64.lld ---"; "${LLVM_HOME:-/usr/lib/llvm-20}/bin/ld64.lld" --version 2>&1 | head -2 || true
  echo "--- sdk roots ---"
  ls -d "$SDKROOT_SIM" "$SDKROOT_IOS" 2>&1
  ls "$SDKROOT_SIM" 2>&1 | head -12
  echo "SDKVersion: $(plutil -extract SDKSettings.Version raw -o - "$SDKROOT_SIM/SDKSettings.plist" 2>/dev/null || echo 'plutil unavailable')"
  echo "--- actool ---"; "${ACTOOL_BIN:-actool}" --version 2>&1 | head -2 || true
  echo "--- ibtool ---"; "${X86SIM_BIN:-x86sim}" tool ibtool --version 2>&1 | head -3 || true
  echo "--- xcodebuild ---"; command -v xcodebuild || echo "xcodebuild: ABSENT"
} 2>&1 | tee "$EV/logs/01-toolchain.log"

grep -q 'xcodebuild: ABSENT' "$EV/logs/01-toolchain.log" && record xcodebuild_available false || record xcodebuild_available true
record sdkroot_sim "${SDKROOT_SIM:-unset}"

# =============================================================================
say "2. pinned application checkout (read-only clone)"
# =============================================================================
mkdir -p "$WK"
if [[ ! -d "$WK/vlc-ios/.git" ]]; then
  (
    set -e
    git init -q "$WK/vlc-ios"
    cd "$WK/vlc-ios"
    git remote add origin https://github.com/videolan/vlc-ios.git
    # Prefer a depth-1 fetch of the exact commit; fall back to a full fetch if the server
    # refuses a shallow SHA fetch.
    if ! git fetch -q --depth 1 origin "$APP_PIN"; then
      echo "shallow SHA fetch refused; falling back to full fetch"
      git fetch -q origin '+refs/heads/*:refs/remotes/origin/*'
    fi
    git checkout -q "$APP_PIN" 2>/dev/null || git checkout -q FETCH_HEAD
    test "$(git rev-parse HEAD)" = "$APP_PIN"
  ) 2>&1 | tee "$EV/logs/02-clone.log"
fi
HEAD_SHA=$(git -C "$WK/vlc-ios" rev-parse HEAD 2>/dev/null || echo unknown)
record app_head "$HEAD_SHA"
{
  echo "head=$HEAD_SHA"; echo "expected=$APP_PIN"
  git -C "$WK/vlc-ios" log --oneline -1
  echo "swift=$(git -C "$WK/vlc-ios" ls-files '*.swift' | wc -l) objc=$(git -C "$WK/vlc-ios" ls-files '*.m' | wc -l) xib=$(git -C "$WK/vlc-ios" ls-files '*.xib' | wc -l) strings=$(git -C "$WK/vlc-ios" ls-files '*.strings' | wc -l)"
  echo "Package.swift present: $(test -f "$WK/vlc-ios/Package.swift" && echo yes || echo no)"
  echo "workspace: $(test -f "$WK/vlc-ios/VLC.xcworkspace/contents.xcworkspacedata" && echo yes || echo no)"
  echo "podfile: $(test -f "$WK/vlc-ios/Podfile" && echo yes || echo no)"
  du -sh "$WK/vlc-ios"
} 2>&1 | tee "$EV/logs/02-clone-summary.log"

# =============================================================================
say "3. real attempt: xtool SwiftPM entry point on the app"
# =============================================================================
measure 03-app-xtool-build "$WK/vlc-ios" -- "$XTOOL" dev build 2>&1 | tee "$EV/logs/03-app-xtool-build.console.log"
APP_XTOOL_RC=$(rc_of 03-app-xtool-build)
record app_xtool_build_rc "$APP_XTOOL_RC"

# Same attempt with an Xcode project hint, to capture xtool's own message for that path.
mkdir -p "$WK/app-xcode-mode"
cp -a "$WK/vlc-ios/VLC.xcodeproj" "$WK/app-xcode-mode/" 2>/dev/null || true
record app_has_pbxproj "$(test -f "$WK/vlc-ios/VLC.xcodeproj/project.pbxproj" && echo true || echo false)"

# =============================================================================
say "4. real attempt: CocoaPods dependency resolution"
# =============================================================================
COCOA_LOG="$EV/logs/04-cocoapods.log"
{
  echo "ruby: $(ruby --version 2>&1)"
  gem install cocoapods -v 1.16.2 --no-document 2>&1 | tail -5
  pod --version 2>&1
} >"$COCOA_LOG" 2>&1

if pod --version >/dev/null 2>&1; then
  rm -rf "$WK/vlc-pods"
  cp -a "$WK/vlc-ios" "$WK/vlc-pods"
  rm -rf "$WK/vlc-pods/.git"
  measure 04-pod-install "$WK/vlc-pods" -- pod install 2>&1 | tee -a "$COCOA_LOG"
  POD_RC=$(rc_of 04-pod-install)
  {
    echo "pod_install_rc=$POD_RC"
    echo "Pods dir: $(test -d "$WK/vlc-pods/Pods" && echo created || echo absent)"
    echo "Pods.xcodeproj: $(test -f "$WK/vlc-pods/Pods/Pods.xcodeproj/project.pbxproj" && echo created || echo absent)"
    echo "targets in Pods project: $(grep -c 'PBXNativeTarget' "$WK/vlc-pods/Pods/Pods.xcodeproj/project.pbxproj" 2>/dev/null || echo 0)"
  } | tee -a "$COCOA_LOG"
  record cocoapods_rc "$POD_RC"
else
  record cocoapods_rc "unavailable"
fi

# =============================================================================
say "5. real attempt: SwiftPM resolution of the app's binary dependencies"
# =============================================================================
PKG="$BIG/swiftpm-probe"
mkdir -p "$PKG/Sources/Probe"
cat > "$PKG/Package.swift" <<'SWIFT'
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Probe",
    platforms: [.iOS(.v15)],
    products: [.library(name: "Probe", targets: ["Probe"])],
    dependencies: [
        .package(url: "https://code.videolan.org/videolan/VLCKit.git", exact: "4.0.0-a27"),
    ],
    targets: [
        .target(name: "Probe", dependencies: [.product(name: "VLCKit", package: "VLCKit")]),
    ]
)
SWIFT
cat > "$PKG/Sources/Probe/Probe.swift" <<'SWIFT'
import VLCKit
public func probe() -> String { String(describing: VLCMedia.self) }
SWIFT

mkdir -p "$BIG/home"
measure 05-swiftpm-resolve "$PKG" -- env HOME="$BIG/home" swift package resolve 2>&1 | tee "$EV/logs/05-swiftpm-resolve.console.log"
RESOLVE_RC=$(rc_of 05-swiftpm-resolve)
record swiftpm_resolve_rc "$RESOLVE_RC"

{
  echo "resolve_rc=$RESOLVE_RC"
  du -sh "$PKG/.build" 2>/dev/null || true
  find "$PKG/.build/artifacts" -maxdepth 3 -name "*.xcframework" 2>/dev/null | head
  echo "--- what xtool actually consumes (show-dependencies) ---"
  ( cd "$PKG" && env HOME="$BIG/home" swift package show-dependencies --format json 2>&1 | head -40 )
  echo "--- VLCKit package shape (describe) ---"
  find "$PKG/.build/checkouts" -maxdepth 1 2>/dev/null | head
  VLCKIT_CHECKOUT=$(find "$PKG/.build/checkouts" -maxdepth 2 -name "Package.swift" 2>/dev/null | head -1)
  if [[ -n "$VLCKIT_CHECKOUT" ]]; then sed -n '1,40p' "$VLCKIT_CHECKOUT"; fi
} 2>&1 | tee "$EV/logs/05-swiftpm-shape.log"

# =============================================================================
say "6. capability probe: prebuilt VLCKit .xcframework + ObjC/Swift + actool via xtool.yml v2"
# =============================================================================
XCF=$(find "$PKG/.build/artifacts" -maxdepth 3 -name "VLCKit.xcframework" -type d 2>/dev/null | head -1)
if [[ -z "${XCF:-}" ]]; then
  # Fall back to extracting only the iOS simulator slice from the published artifact.
  say "6a. extracting iOS-simulator slice from the pinned artifact"
  curl -fL --retry 3 -o "$BIG/VLCKit.zip" "$VLCKIT_ZIP_URL" 2>&1 | tail -2
  mkdir -p "$BIG/xcf"
  unzip -q "$BIG/VLCKit.zip" 'VLCKit.xcframework/Info.plist' \
    'VLCKit.xcframework/ios-arm64_x86_64-simulator/*' -d "$BIG/xcf" 2>&1 | tail -3
  rm -f "$BIG/VLCKit.zip"
  XCF="$BIG/xcf/VLCKit.xcframework"
fi
record vlckit_xcframework "${XCF:-absent}"
{
  du -sh "${XCF:-/nonexistent}" 2>/dev/null
  find "${XCF:-/nonexistent}" -maxdepth 2 -name "VLCKit" -type f -exec ls -l {} \; 2>/dev/null
} 2>&1 | tee "$EV/logs/06-xcframework.log"

PROBE="$WK/probe-a"
rm -rf "$PROBE"
cp -a "$APP/probe/." "$PROBE/" 2>/dev/null || true
cat > "$PROBE/xtool.yml" <<YAML
# Capability probe manifest (NOT the VLC for iOS application build).
version: 2
orgID: com.example
bundleID: com.example.vlckitprobe
product: VLCKitProbe
infoPath: Probe/Info.plist
host:
  moduleName: VLCKitProbe
  executableName: VLCKitProbe
  sources:
    - Probe/main.m
    - Probe/Probe.swift
  bridgingHeader: Probe/Probe-Bridging-Header.h
  assetCatalogs:
    - Probe/Assets.xcassets
  deploymentTarget: "15.0"
  marketingVersion: "0.1"
  buildVersion: "1"
  swiftLanguageMode: "5"
  linkedFrameworks:
    - UIKit
    - Foundation
frameworks:
  - producer: prebuilt
    name: VLCKit
    module: VLCKit
    linkage: dynamic
    xcframeworkPath: ${XCF}
YAML

measure 06-probe-build "$PROBE" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator \
  -c debug --receipt "$EV/meta/probe-receipt.json" 2>&1 | tee "$EV/logs/06-probe-build.console.log"
PROBE_RC=$(rc_of 06-probe-build)
record probe_build_rc "$PROBE_RC"

PROBE_APP=$(find "$PROBE/xtool" -maxdepth 3 -name "*.app" -type d 2>/dev/null | head -1)
record probe_app "${PROBE_APP:-absent}"

if [[ -n "${PROBE_APP:-}" ]]; then
  {
    echo "app=$PROBE_APP"; du -sh "$PROBE_APP"
    echo "--- contents ---"; ls "$PROBE_APP"
    echo "--- embedded frameworks ---"; ls "$PROBE_APP/Frameworks" 2>/dev/null
    echo "--- nested extensions (.appex) ---"; find "$PROBE_APP" -name "*.appex" -o -name "PlugIns" -type d | sed 's/^/  /'
    echo "--- Assets.car ---"; ls -l "$PROBE_APP/Assets.car" 2>/dev/null
    echo "--- executable arch ---"; file "$PROBE_APP/VLCKitProbe" 2>/dev/null || true
    echo "--- linked dylibs ---"
    "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --dylibs-used "$PROBE_APP/VLCKitProbe" 2>/dev/null | head -30 || true
    echo "--- rpaths ---"
    "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --private-headers "$PROBE_APP/VLCKitProbe" 2>/dev/null | grep -A3 LC_RPATH | head -12 || true
  } 2>&1 | tee "$EV/logs/06-probe-app-inspect.log"
fi

# =============================================================================
say "7. schema expressiveness probe: prefix header, script phases, extension"
# =============================================================================
# Same probe, plus three constructs VLC for iOS needs and the v2 schema appears not to model.
# If the schema silently ignores them, the build still succeeds and no .appex appears; if it
# rejects them, the decode error names the offending key. Both outcomes are recorded.
PROBE2="$WK/probe-b"
rm -rf "$PROBE2"
cp -a "$APP/probe/." "$PROBE2/" 2>/dev/null || true
mkdir -p "$PROBE2/Probe/Prefix"
printf '#import <UIKit/UIKit.h>\n// prefix header the schema has no key for\n' \
  > "$PROBE2/Probe/Prefix/Probe-Prefix-Header.pch"
printf '#import "Probe-Prefix-Header.pch"\n' > "$PROBE2/Probe/Prefix/Probe-Force-Include.h"
cat > "$PROBE2/xtool.yml" <<YAML
# Schema expressiveness probe: constructs VLC for iOS needs, modelled as best as possible.
version: 2
orgID: com.example
bundleID: com.example.vlckitprobe2
product: VLCKitProbe2
infoPath: Probe/Info.plist
host:
  moduleName: VLCKitProbe2
  executableName: VLCKitProbe2
  sources:
    - Probe/main.m
    - Probe/Probe.swift
  bridgingHeader: Probe/Probe-Bridging-Header.h
  assetCatalogs:
    - Probe/Assets.xcassets
  deploymentTarget: "15.0"
  marketingVersion: "0.1"
  buildVersion: "1"
  # NOT part of the v2 schema: ignored if unknown keys are tolerated, rejected otherwise.
  prefixHeader: Probe/Prefix/Probe-Prefix-Header.pch
  scriptPhases:
    - name: Generate Localized Strings
      script: echo generate-localized-strings
  linkedFrameworks:
    - UIKit
    - Foundation
frameworks:
  - producer: prebuilt
    name: VLCKit
    module: VLCKit
    linkage: dynamic
    xcframeworkPath: ${XCF}
extensions:
  - product: ProbeExtension
    bundleID: com.example.vlckitprobe2.shareextension
    infoPath: Probe/Info.plist
YAML

measure 07-probe-schema "$PROBE2" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator \
  -c debug 2>&1 | tee "$EV/logs/07-probe-schema.console.log"
PROBE2_RC=$(rc_of 07-probe-schema)
record probe_schema_build_rc "$PROBE2_RC"
{
  echo "probe2_build_rc=$PROBE2_RC"
  APP2=$(find "$PROBE2/xtool" -maxdepth 3 -name "*.app" -type d 2>/dev/null | head -1)
  echo "probe2_app=${APP2:-absent}"
  echo "unknown-key handling: $(grep -qi 'unknown key\|unexpected\|decode' "$EV/logs/07-probe-schema.console.log" && echo rejected || echo tolerated)"
  echo "prefix header: no schema key exists (see BUILD-SYSTEM-AUDIT.md section 4); the yml key above is ignored or rejected"
  echo "extension embedded: $(find "${APP2:-/nonexistent}" -name '*.appex' 2>/dev/null | wc -l) appex bundles"
  echo "script phase executed: $(grep -qi 'generate-localized-strings' "$EV/logs/07-probe-schema.console.log" && echo yes || echo no-traces)"
} 2>&1 | tee "$EV/logs/07-probe-schema-summary.log"

# =============================================================================
say "6c. SwiftPM path probe: remote dynamic binaryTarget (VLCKit) through a package app"
# =============================================================================
PROBEC="$WK/probe-spm"
rm -rf "$PROBEC"
cp -a "$APP/probe-swiftpm/." "$PROBEC/" 2>/dev/null || true

# 6c-1: what a fresh clone does WITHOUT an explicit resolve (xtool builds with
#       --disable-automatic-resolution, so this is the first-run developer experience).
measure 06c-spm-noresolve "$PROBEC" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator \
  -c debug 2>&1 | tee "$EV/logs/06c-spm-noresolve.console.log"
SPM_NORESOLVE_RC=$(rc_of 06c-spm-noresolve)
record probe_spm_noresolve_rc "$SPM_NORESOLVE_RC"

# 6c-2: resolve first (what a user must do), then build.
measure 06c-spm-resolve "$PROBEC" -- env HOME="$BIG/home" swift package resolve \
  2>&1 | tee "$EV/logs/06c-spm-resolve.console.log"
SPM_RESOLVE_RC=$(rc_of 06c-spm-resolve)
record probe_spm_resolve_rc "$SPM_RESOLVE_RC"

measure 06c-spm-build "$PROBEC" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator \
  -c debug --receipt "$EV/meta/probe-spm-receipt.json" 2>&1 | tee "$EV/logs/06c-spm-build.console.log"
SPM_RC=$(rc_of 06c-spm-build)
record probe_spm_build_rc "$SPM_RC"

SPM_APP=$(find "$PROBEC/xtool" -maxdepth 4 -name "*.app" -type d 2>/dev/null | head -1)
record probe_spm_app "${SPM_APP:-absent}"
{
  echo "noresolve_rc=$SPM_NORESOLVE_RC resolve_rc=$SPM_RESOLVE_RC build_rc=$SPM_RC"
  echo "app=${SPM_APP:-absent}"
  if [[ -n "${SPM_APP:-}" ]]; then
    du -sh "$SPM_APP"
    echo "--- embedded frameworks (dynamic binaryTarget embedding) ---"
    ls "$SPM_APP/Frameworks" 2>/dev/null || echo "  Frameworks/ ABSENT"
    echo "--- executable linked dylibs ---"
    exe=$(find "$SPM_APP" -maxdepth 1 -type f -perm -u+x | head -1)
    echo "exe=$exe"
    "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --dylibs-used "$exe" 2>/dev/null | head -20 || true
    echo "--- dyld closure check for @rpath/VLCKit ---"
    "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --dylibs-used "$exe" 2>/dev/null \
      | grep -c VLCKit || echo 0
  fi
  echo "--- builder package xtool generated ---"
  find "$PROBEC/xtool" -maxdepth 3 -name "Package.swift" 2>/dev/null | head -2
  find "$PROBEC/xtool" -maxdepth 4 -path "*Sources*" -name "*.c" 2>/dev/null | head -5
} 2>&1 | tee "$EV/logs/06c-spm-app-inspect.log"

# =============================================================================
say "7b. .xib probe: XIB resources on the only resource-compile field"
# =============================================================================
PROBED="$WK/probe-xib"
rm -rf "$PROBED"
cp -a "$APP/probe/." "$PROBED/" 2>/dev/null || true
sed 's|Probe/Assets.xcassets|Probe/Assets.xcassets|' "$PROBE/xtool.yml" > "$PROBED/xtool.yml"
python3 - "$PROBED/xtool.yml" <<'PY2'
import sys
path = sys.argv[1]
text = open(path).read()
text = text.replace('  assetCatalogs:\n    - Probe/Assets.xcassets',
                    '  assetCatalogs:\n    - Probe/Assets.xcassets\n  storyboards:\n    - Probe/ProbeView.xib')
open(path, 'w').write(text)
PY2
measure 07b-xib "$PROBED" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator -c debug \
  2>&1 | tee "$EV/logs/07b-xib.console.log"
XIB_RC=$(rc_of 07b-xib)
record probe_xib_rc "$XIB_RC"
{
  echo "xib_build_rc=$XIB_RC"
  echo "xib error line: $(grep -i 'xib\|storyboard' "$EV/logs/07b-xib.log" | head -3)"
} 2>&1 | tee "$EV/logs/07b-xib-summary.log"

# =============================================================================
say "8. Phase C-E (only if PHASE allows and a runtime is present)"
# =============================================================================
if [[ "$PHASE" == "build" ]]; then
  echo "phase=build: skipping runtime" | tee "$EV/logs/08-runtime-skipped.log"
else
  if [[ -x "${X86SIM_BIN:-}" ]]; then
    {
      "$X86SIM_BIN" devices 2>&1 | head -20
    } 2>&1 | tee "$EV/logs/08-devices.log"
    if grep -qi "iphone\|iphone 1" "$EV/logs/08-devices.log" 2>/dev/null || [[ -n "${PROBE_APP:-}" ]]; then
      "$X86SIM_BIN" boot --fidelity "${MODE%%x*}x" 2>&1 | tee "$EV/logs/08-boot.log" | tail -5
      sleep 30
      if [[ -n "${PROBE_APP:-}" ]]; then
        "$X86SIM_BIN" install "${PROBE_APP}" 2>&1 | tee "$EV/logs/08-install.log"
        "$X86SIM_BIN" launch --console com.example.vlckitprobe 2>&1 | tee "$EV/logs/08-launch.log" | tail -20 &
        sleep 25
        "$X86SIM_BIN" capture "$EV/logs/08-capture" 2>&1 | tail -3 || true
      fi
    fi
  else
    echo "x86sim unavailable" | tee "$EV/logs/08-runtime-skipped.log"
  fi
fi

# =============================================================================
say "9. verdict"
# =============================================================================
python3 - "$EV" <<'PY' 2>&1 | tee "$EV/logs/09-verdict.log"
import json, os, sys
ev = sys.argv[1]
facts = json.load(open(os.path.join(ev, "meta/facts.json")))
meta = {}
for name in os.listdir(os.path.join(ev, "meta")):
    if name.endswith(".json") and name not in ("facts.json", "probe-receipt.json"):
        meta[name[:-5]] = json.load(open(os.path.join(ev, "meta", name)))

verdict = {
    "app_head": facts.get("app_head"),
    "xcodebuild_available": facts.get("xcodebuild_available"),
    "app_xtool_build_rc": facts.get("app_xtool_build_rc"),
    "cocoapods_rc": facts.get("cocoapods_rc"),
    "swiftpm_resolve_rc": facts.get("swiftpm_resolve_rc"),
    "probe_build_rc": facts.get("probe_build_rc"),
    "probe_app": facts.get("probe_app"),
    "probe_schema_build_rc": facts.get("probe_schema_build_rc"),
    "probe_xib_rc": facts.get("probe_xib_rc"),
    "probe_spm_noresolve_rc": facts.get("probe_spm_noresolve_rc"),
    "probe_spm_resolve_rc": facts.get("probe_spm_resolve_rc"),
    "probe_spm_build_rc": facts.get("probe_spm_build_rc"),
    "probe_spm_app": facts.get("probe_spm_app"),
    "app_buildable": False,
    "metrics": meta,
}
json.dump(verdict, open(os.path.join(ev, "phase-b-empirical.json"), "w"), indent=2)

lines = ["# Phase B empirical results (VLC for iOS)", ""]
lines.append(f"* application revision: `{verdict['app_head']}`")
lines.append(f"* xcodebuild available: **{verdict['xcodebuild_available']}**")
lines.append(f"* `xtool dev build` on the app: rc={verdict['app_xtool_build_rc']}")
lines.append(f"* `pod install`: rc={verdict['cocoapods_rc']}")
lines.append(f"* SwiftPM resolve of VLCKit {os.environ.get('VLCKIT_VERSION', '')}: rc={verdict['swiftpm_resolve_rc']}")
lines.append(f"* prebuilt-xcframework probe build: rc={verdict['probe_build_rc']} app={verdict['probe_app']}")
lines.append(f"* schema expressiveness probe: rc={verdict['probe_schema_build_rc']}")
lines.append(f"* `.xib` probe: rc={verdict['probe_xib_rc']}")
lines.append(f"* SwiftPM+binaryTarget probe: noresolve rc={verdict['probe_spm_noresolve_rc']}, "
             f"resolve rc={verdict['probe_spm_resolve_rc']}, build rc={verdict['probe_spm_build_rc']}, "
             f"app={verdict['probe_spm_app']}")
lines.append("")
lines.append("## measured steps")
lines.append("")
lines.append("| step | rc | wall_s | cpu_s | peak_rss_mb |")
lines.append("|---|---|---|---|---|")
for name, m in sorted(meta.items()):
    lines.append(f"| {name} | {m.get('returncode')} | {m.get('wall_seconds')} | "
                 f"{m.get('cpu_seconds')} | {m.get('peak_rss_mb')} |")
open(os.path.join(ev, "phase-b-summary.md"), "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
PY

say "done: evidence in $EV"
find "$EV" -maxdepth 2 -type f | sed 's|^|  |' | head -40
exit 0
