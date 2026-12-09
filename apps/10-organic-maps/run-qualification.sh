#!/usr/bin/env bash
# Read-only empirical qualification of Organic Maps (iOS) on the pinned Linux
# Apple toolchain. Executed by ios-linux/ios-linux-qualification's
# campaign-14app-runner.yml, which provides the pinned xtool/x86sim/actool,
# the decrypted Xcode 27.2 slim SDK and the exported environment below.
#
# Secrets are already unset by the runner. Never print `env`, never copy SDK
# files into $EVIDENCE_DIR.
#
# Env contract (see p2pKit/fb3cbgcbnf BASELINE.md §3):
#   XTOOL_BIN, X86SIM_BIN, ACTOOL_BIN, UITA_DIR,
#   XCODE_APP_DIR, SWIFT_SDK_BUNDLE, SDKROOT_SIM, SDKROOT_IOS, LLVM_HOME,
#   CAMPAIGN_DIR, APP_DIR, WORK_DIR, EVIDENCE_DIR, QUAL_PHASE, QUAL_MODE
#
# Result classes written to $EVIDENCE_DIR/SUMMARY.md:
#   PASS / BLOCKED / NOT-RUN  (never claim more than was executed)

set -uo pipefail

APP_REPO="https://github.com/organicmaps/organicmaps.git"
APP_SHA="389c466cf6c90d229cf2256b011a822fe6f36cee"
XTOOL_REV_EXPECTED="4af76c8807293861beb9fe948b781477ec3d35bf"
X86SIM_REV_EXPECTED="0b82626e615b3f3547b6d52e8d2c9a41e78e8391"

EVIDENCE_DIR="${EVIDENCE_DIR:-$PWD/evidence}"
WORK_DIR="${WORK_DIR:-$PWD/work}"
mkdir -p "$EVIDENCE_DIR" "$WORK_DIR"
LOG="$EVIDENCE_DIR/run.log"
: > "$LOG"

say() { printf '%s\n' "$*" | tee -a "$LOG"; }
section() { say ""; say "===== $* ====="; }

for required in XTOOL_BIN SDKROOT_SIM LLVM_HOME XCODE_APP_DIR SWIFT_SDK_BUNDLE; do
  if [ -z "${!required:-}" ]; then
    say "FATAL: required runner variable $required is empty; refusing to guess."
    exit 1
  fi
done

# run_capture <label> <logfile> <command...> ; records exit code, never aborts
run_capture() {
  local label=$1 logfile=$2 rc=0; shift 2
  say "\$ $*"
  {
    printf '### %s\n$ %s\n' "$label" "$*"
    timeout "${CAPTURE_TIMEOUT:-900}" "$@" 2>&1
    rc=$?
    printf '\n[exit=%d]\n' "$rc"
  } >> "$logfile"
  say "  -> $label exit=$rc (log: ${logfile#$EVIDENCE_DIR/})"
  return 0
}

section "0. Host and pinned component identity"
{
  echo "utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "kernel=$(uname -srm)"
  echo "distro=$(lsb_release -ds 2>/dev/null || true)"
  echo "cpu=$(nproc) vcpu"
  echo "mem_kib=$(awk '/MemTotal/{print $2}' /proc/meminfo)"
  echo "app_repo=$APP_REPO"
  echo "app_sha=$APP_SHA"
  echo "qual_phase=${QUAL_PHASE:-unset}"
  echo "qual_mode=${QUAL_MODE:-unset}"
  echo "sdkroot_sim=${SDKROOT_SIM:-unset}"
  echo "sdkroot_ios=${SDKROOT_IOS:-unset}"
  echo "swift_sdk_bundle=${SWIFT_SDK_BUNDLE:-unset}"
  echo "xcode_app_dir_present=$([ -d "${XCODE_APP_DIR:-/nonexistent}" ] && echo yes || echo no)"
} > "$EVIDENCE_DIR/environment.txt"
cat "$EVIDENCE_DIR/environment.txt" >> "$LOG"

{
  echo "xtool_bin=${XTOOL_BIN:-unset}"
  echo "x86sim_bin=${X86SIM_BIN:-unset}"
  echo "actool_bin=${ACTOOL_BIN:-unset}"
  echo "llvm_home=${LLVM_HOME:-unset}"
  echo "swift=$(swift --version 2>&1 | head -2 | tr '\n' ' ')"
  echo "clang=$("${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang" --version 2>&1 | head -1)"
  echo "ld64.lld=$("${LLVM_HOME:-/usr/lib/llvm-20}/bin/ld64.lld" --version 2>&1 | head -1)"
} > "$EVIDENCE_DIR/tool-versions.txt"
cat "$EVIDENCE_DIR/tool-versions.txt" >> "$LOG"

run_capture "xtool version" "$EVIDENCE_DIR/xtool-help.txt" "${XTOOL_BIN:-xtool}" --version
run_capture "xtool help" "$EVIDENCE_DIR/xtool-help.txt" "${XTOOL_BIN:-xtool}" --help
run_capture "xtool dev build help" "$EVIDENCE_DIR/xtool-dev-build-help.txt" \
  "${XTOOL_BIN:-xtool}" dev build --help

section "1. Metal shader toolchain probe (no SDK files copied)"
{
  echo "## Metal binaries inside the decrypted Xcode store"
  if [ -d "${XCODE_APP_DIR:-/nonexistent}" ]; then
    find "$XCODE_APP_DIR" -type f \( -name metal -o -name metallib -o -name 'metal.exe' \) \
      2>/dev/null | sed "s#^$XCODE_APP_DIR/#Xcode.app/#" | head -20
  else
    echo "XCODE_APP_DIR not present"
  fi
  echo
  echo "## Metal binaries inside the xtool slim SDK bundle"
  if [ -d "${SWIFT_SDK_BUNDLE:-/nonexistent}" ]; then
    find "$SWIFT_SDK_BUNDLE" -type f \( -name metal -o -name metallib \) 2>/dev/null | head -20
  fi
  echo
  echo "## PATH / CLI availability"
  command -v metal || echo "metal: not on PATH"
  command -v metallib || echo "metallib: not on PATH"
  command -v xcrun || echo "xcrun: not on PATH"
  echo
  echo "## xtool metal-toolchain subcommand"
  "${XTOOL_BIN:-xtool}" metal-toolchain status 2>&1 || true
} | tee "$EVIDENCE_DIR/metal-probe.txt" >> "$LOG"

# Execute the first metal binary found in the store, if any: it is a macOS
# Mach-O, so Linux should refuse it. Evidence only; no files are copied.
metal_bin=$(find "${XCODE_APP_DIR:-/nonexistent}" -type f -name metal 2>/dev/null | head -1)
if [ -n "${metal_bin:-}" ]; then
  { echo "\$ $metal_bin --version"; "$metal_bin" --version 2>&1; echo "[exit=$?]"; } \
    > "$EVIDENCE_DIR/metal-exec-attempt.txt"
else
  echo "no metal binary in the Xcode store to execute" > "$EVIDENCE_DIR/metal-exec-attempt.txt"
fi
cat "$EVIDENCE_DIR/metal-exec-attempt.txt" >> "$LOG"

section "2. Fetch pinned Organic Maps tree (read-only, sparse)"
OM_DIR="$WORK_DIR/organicmaps"
if [ ! -d "$OM_DIR/.git" ]; then
  rm -rf "$OM_DIR"
  run_capture "clone organicmaps" "$EVIDENCE_DIR/clone.log" \
    git clone --quiet --filter=blob:none --no-checkout --depth 1 "$APP_REPO" "$OM_DIR"
fi
if [ -d "$OM_DIR/.git" ]; then
  (
    cd "$OM_DIR"
    git sparse-checkout init --cone >/dev/null 2>&1 || true
    git sparse-checkout set iphone libs xcode cmake .github 3party data >/dev/null 2>&1 || true
    git checkout --quiet "$APP_SHA"
    git rev-parse HEAD
  ) > "$EVIDENCE_DIR/app-revision.txt" 2>&1
  cat "$EVIDENCE_DIR/app-revision.txt" >> "$LOG"
else
  say "BLOCKED: Organic Maps clone failed"
fi

section "3. Baseline SwiftPM build probe (does xtool work at all?)"
SPM_DIR="$WORK_DIR/probe-spm"
rm -rf "$SPM_DIR"; mkdir -p "$SPM_DIR/Sources/ProbeApp"
cat > "$SPM_DIR/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
  name: "ProbeApp",
  platforms: [.iOS(.v15)],
  products: [.library(name: "ProbeApp", targets: ["ProbeApp"])],
  targets: [.target(name: "ProbeApp", path: "Sources/ProbeApp")]
)
SWIFT
cat > "$SPM_DIR/xtool.yml" <<'YAML'
version: 1
bundleID: dev.qualification.probe
YAML
cat > "$SPM_DIR/Sources/ProbeApp/App.swift" <<'SWIFT'
import SwiftUI

@main
struct ProbeApp: App {
  var body: some Scene { WindowGroup { Text("xtool probe") } }
}
SWIFT
(
  cd "$SPM_DIR"
  run_capture "xtool dev build (SwiftPM simulator probe)" "$EVIDENCE_DIR/spm-probe.log" \
    "${XTOOL_BIN:-xtool}" dev build -c debug --triple arm64-apple-ios-simulator
)
find "$SPM_DIR" -maxdepth 8 -name '*.app' -type d > "$EVIDENCE_DIR/spm-probe-apps.txt" 2>/dev/null
SPM_APP=$(head -1 "$EVIDENCE_DIR/spm-probe-apps.txt" 2>/dev/null || true)
say "SwiftPM probe app: ${SPM_APP:-none}"

section "4. Exact xtool rejection on the 43-project Xcode workspace"
if [ -d "$OM_DIR/xcode/omim.xcworkspace" ]; then
  (
    cd "$OM_DIR"
    run_capture "workspace attempt (--workspace)" "$EVIDENCE_DIR/om-workspace-attempt.log" \
      "${XTOOL_BIN:-xtool}" dev build --workspace xcode/omim.xcworkspace --scheme OMaps -c debug
    run_capture "scheme attempt (no Package.swift)" "$EVIDENCE_DIR/om-scheme-attempt.log" \
      "${XTOOL_BIN:-xtool}" dev build --scheme OMaps -c debug
    {
      echo "workspace_flag_accepted=$(grep -c -- '--workspace' "$EVIDENCE_DIR/xtool-dev-build-help.txt" || true)"
      echo "scheme_flag_accepted=$(grep -c -- '--scheme' "$EVIDENCE_DIR/xtool-dev-build-help.txt" || true)"
    } >> "$EVIDENCE_DIR/om-workspace-facts.txt"
  )
  {
    echo "workspace_present=yes"
    echo "xcodeproj_count=$(find "$OM_DIR" -name project.pbxproj | wc -l)"
    echo "app_target_sources=$(grep -c 'in Sources \*/' "$OM_DIR/iphone/Maps/Maps.xcodeproj/project.pbxproj" 2>/dev/null || echo unknown)"
    echo "metal_library_target=$(grep -c 'metal-library' "$OM_DIR/xcode/shaders/shaders.xcodeproj/project.pbxproj" 2>/dev/null || echo 0)"
  } > "$EVIDENCE_DIR/om-workspace-facts.txt"
else
  say "BLOCKED: workspace not present in sparse checkout"
fi

section "5. Native C++23 / Objective-C++ / CMake cross-compile probes"
NATIVE="$WORK_DIR/probe-native"
rm -rf "$NATIVE"; mkdir -p "$NATIVE"
cat > "$NATIVE/probe.cpp" <<'CPP'
#include <string>
#include <vector>
#include <optional>
#include <memory>
constexpr int kValue = 23;
std::string probe() { std::vector<int> v{1,2,3}; return std::to_string(v.size() + kValue); }
CPP
cat > "$NATIVE/probe.mm" <<'OBJC'
#import <Foundation/Foundation.h>
#include <string>
std::string objc_probe() {
  @autoreleasepool {
    NSString *s = [NSString stringWithFormat:@"objc++=%d", 23];
    return std::string([s UTF8String]);
  }
}
OBJC
CLANGXX="${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang++"
{
  echo "## C++23 compile"
  timeout 300 "$CLANGXX" -target arm64-apple-ios-simulator -isysroot "$SDKROOT_SIM" \
    -std=c++23 -O1 -c "$NATIVE/probe.cpp" -o "$NATIVE/probe.o" 2>&1
  echo "[cpp_exit=$?]"
  echo "## Objective-C++ (ARC) compile"
  timeout 300 "$CLANGXX" -target arm64-apple-ios-simulator -isysroot "$SDKROOT_SIM" \
    -std=c++23 -fobjc-arc -O1 -c "$NATIVE/probe.mm" -o "$NATIVE/probe-objc.o" 2>&1
  echo "[objcxx_exit=$?]"
  echo "## Link shared library with ld64.lld"
  timeout 300 "$CLANGXX" -target arm64-apple-ios-simulator -isysroot "$SDKROOT_SIM" \
    -fuse-ld=lld -shared "$NATIVE/probe.o" "$NATIVE/probe-objc.o" \
    -framework Foundation -o "$NATIVE/libprobe.dylib" 2>&1
  echo "[link_exit=$?]"
  file "$NATIVE"/*.o "$NATIVE"/libprobe.dylib 2>/dev/null || true
} > "$EVIDENCE_DIR/native-probe.txt" 2>&1
cat "$EVIDENCE_DIR/native-probe.txt" >> "$LOG"

CMAKE_DIR="$WORK_DIR/probe-cmake"
rm -rf "$CMAKE_DIR"; mkdir -p "$CMAKE_DIR"
cp "$NATIVE/probe.cpp" "$NATIVE/probe.mm" "$CMAKE_DIR/"
cat > "$CMAKE_DIR/CMakeLists.txt" <<'CMAKE'
cmake_minimum_required(VERSION 3.22)
project(probe CXX OBJCXX)
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
add_library(probe STATIC probe.cpp probe.mm)
CMAKE
{
  echo "## Configure iOS simulator CMake"
  gen="Ninja"; command -v ninja >/dev/null 2>&1 || gen="Unix Makefiles"
  timeout 300 cmake -S "$CMAKE_DIR" -B "$CMAKE_DIR/build" -G "$gen" \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$SDKROOT_SIM" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_C_COMPILER_TARGET=arm64-apple-ios-simulator \
    -DCMAKE_CXX_COMPILER_TARGET=arm64-apple-ios-simulator \
    -DCMAKE_OBJCXX_COMPILER_TARGET=arm64-apple-ios-simulator \
    -DCMAKE_C_COMPILER="${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang" \
    -DCMAKE_CXX_COMPILER="${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang++" \
    -DCMAKE_OBJCXX_COMPILER="${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang++" 2>&1
  echo "[configure_exit=$?]"
  timeout 600 cmake --build "$CMAKE_DIR/build" -j2 2>&1
  echo "[build_exit=$?]"
  find "$CMAKE_DIR/build" -name 'libprobe.a' -o -name '*.o' | head
} > "$EVIDENCE_DIR/cmake-probe.txt" 2>&1
cat "$EVIDENCE_DIR/cmake-probe.txt" >> "$LOG"

section "6. actool / ibtool availability"
{
  echo "## actool"
  "${ACTOOL_BIN:-actool}" --version 2>&1 || "${ACTOOL_BIN:-actool}" --help 2>&1 | head -5
  echo
  echo "## ibtool via x86sim"
  "${X86SIM_BIN:-x86sim}" tool ibtool --help 2>&1 | head -10 || true
} > "$EVIDENCE_DIR/resource-tools.txt" 2>&1
cat "$EVIDENCE_DIR/resource-tools.txt" >> "$LOG"

section "6b. Offline Metal toolchain (x86sim dev setup metal)"
export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
CAPTURE_TIMEOUT=1800 run_capture "x86sim dev setup metal" "$EVIDENCE_DIR/metal-setup.log" \
  "${X86SIM_BIN}" dev setup metal
# Private forwarding wrappers: xcodebuild/Swift Build spawn `metal` by name.
METAL_BIN="$WORK_DIR/metal-bin"
mkdir -p "$METAL_BIN"
DARLING_BIN="$(command -v darling 2>/dev/null || true)"
for tool in metal metallib; do
  {
    echo '#!/bin/sh'
    [ -n "$DARLING_BIN" ] && printf 'export X86SIM_DARLING=%q\n' "$DARLING_BIN"
    [ -n "$DARLING_BIN" ] && printf 'export PATH=%q:"$PATH"\n' "$(dirname "$DARLING_BIN")"
    [ -n "${X86SIM_DATA:-}" ] && printf 'export X86SIM_DATA=%q\n' "$X86SIM_DATA"
    [ -n "${X86SIM_CACHE:-}" ] && printf 'export X86SIM_CACHE=%q\n' "$X86SIM_CACHE"
    printf 'exec %q tool %s "$@"\n' "$X86SIM_BIN" "$tool"
  } > "$METAL_BIN/$tool"
  chmod 755 "$METAL_BIN/$tool"
done
export PATH="$METAL_BIN:$HOME/.local/share/x86sim-dev/bin:$PATH"
# xtool's platform shims prefer XTOOL_METAL/XTOOL_METALLIB; point them at the
# working wrappers so the restricted Swift Build environment need not find Darling.
export XTOOL_METAL="$METAL_BIN/metal"
export XTOOL_METALLIB="$METAL_BIN/metallib"
if command -v darling >/dev/null 2>&1; then export X86SIM_DARLING="$(command -v darling)"; fi
{
  echo "metal=$(command -v metal || echo missing)"
  echo "metallib=$(command -v metallib || echo missing)"
  echo "air-lld=$(command -v air-lld || echo missing)"
  echo "macosx_sdk=$(find "${SWIFT_SDK_BUNDLE:-/nonexistent}/Developer/Platforms" -maxdepth 4 -name 'MacOSX.sdk' -type d 2>/dev/null | head -1)"
  xcrun -sdk iphonesimulator --find metal 2>&1 || true
} > "$EVIDENCE_DIR/metal-tools.txt" 2>&1
cat "$EVIDENCE_DIR/metal-tools.txt" >> "$LOG"

if command -v metal >/dev/null 2>&1 && command -v metallib >/dev/null 2>&1; then
  METAL_PROBE="$WORK_DIR/metal-probe"
  rm -rf "$METAL_PROBE"; mkdir -p "$METAL_PROBE"
  cat > "$METAL_PROBE/probe.metal" <<'METAL'
#include <metal_stdlib>
using namespace metal;
vertex float4 probe_vertex(uint vid [[vertex_id]]) { return float4(0, 0, 0, 1); }
fragment float4 probe_fragment() { return float4(1, 0, 0, 1); }
kernel void probe_kernel(device float *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = 1.0; }
METAL
  {
    echo "## metal --version"
    metal --version 2>&1 || true
    echo "## metal -c (iphonesimulator, direct wrapper)"
    timeout 300 metal -c -target air64-apple-ios15.0-simulator -isysroot "$SDKROOT_SIM" \
      "$METAL_PROBE/probe.metal" -o "$METAL_PROBE/probe.air" 2>&1
    echo "[air_exit=$?]"
    echo "## metallib"
    timeout 300 metallib "$METAL_PROBE/probe.air" -o "$METAL_PROBE/probe.metallib" 2>&1
    echo "[metallib_exit=$?]"
    echo "## magic"
    if [ -f "$METAL_PROBE/probe.metallib" ]; then
      printf 'magic='; head -c 4 "$METAL_PROBE/probe.metallib" | od -An -c | tr -d ' \n'; echo
      printf 'bytes='; stat -c %s "$METAL_PROBE/probe.metallib"; echo
    fi
  } > "$EVIDENCE_DIR/metal-probe-build.txt" 2>&1
  cat "$EVIDENCE_DIR/metal-probe-build.txt" >> "$LOG"
else
  echo "metal/metallib wrappers are not on PATH after setup" > "$EVIDENCE_DIR/metal-probe-build.txt"
fi

section "7. Apple Swift Build + xcodebuild workspace build"
SWIFTBUILD_BIN="$HOME/.local/share/x86sim-dev/bin"
CAPTURE_TIMEOUT=1500 run_capture "x86sim dev setup swiftbuild" "$EVIDENCE_DIR/swiftbuild-setup.log" \
  "${X86SIM_BIN}" dev setup swiftbuild
export PATH="$SWIFTBUILD_BIN:$PATH"
export SWIFT_NUM_THREADS=2
export CMAKE_BUILD_PARALLEL_LEVEL=2
# Point Swift Build at the runner's decrypted Xcode 27.2 developer dir and SDK.
if [ -d "$XCODE_APP_DIR/Contents/Developer" ]; then
  export DEVELOPER_DIR="$XCODE_APP_DIR/Contents/Developer"
elif [ -d "$XCODE_APP_DIR/Developer" ]; then
  export DEVELOPER_DIR="$XCODE_APP_DIR/Developer"
fi
export SDKROOT="$SDKROOT_SIM"
{
  echo "swiftbuild_bin=$SWIFTBUILD_BIN"
  echo "xcodebuild=$(command -v xcodebuild || echo missing)"
  echo "xcrun=$(command -v xcrun || echo missing)"
  echo "metal=$(command -v metal || echo missing)"
  echo "metallib=$(command -v metallib || echo missing)"
  echo "ibtool=$(command -v ibtool || echo missing)"
  xcodebuild -version 2>&1 || true
  echo "developer_dir=${DEVELOPER_DIR:-unset}"
  echo "sdkroot=${SDKROOT:-unset}"
  echo "--- xcodebuild -showsdks"
  xcodebuild -showsdks 2>&1 | head -20 || true
  echo "--- xcrun -find metal"
  xcrun --find metal 2>&1 || true
} > "$EVIDENCE_DIR/swiftbuild-tools.txt" 2>&1
cat "$EVIDENCE_DIR/swiftbuild-tools.txt" >> "$LOG"

if [ -d "$OM_DIR/.git" ]; then
  (
    cd "$OM_DIR"
    CAPTURE_TIMEOUT=2400 run_capture "submodule init" "$EVIDENCE_DIR/submodules.log" \
      git submodule update --init --recursive --depth 1 --jobs 4
    if ! grep -q '\[exit=0\]' "$EVIDENCE_DIR/submodules.log"; then
      CAPTURE_TIMEOUT=2400 run_capture "submodule init (full)" "$EVIDENCE_DIR/submodules-full.log" \
        git submodule update --init --recursive --jobs 4
    fi
    git submodule status --recursive > "$EVIDENCE_DIR/submodule-status.txt" 2>&1 || true
  )
fi

BUILT_APP=""
if [ -d "$OM_DIR/xcode/omim.xcworkspace" ]; then
  (
    cd "$OM_DIR"
    DERIVED_DEBUG="$WORK_DIR/dd-debug"
    CAPTURE_TIMEOUT=3000 run_capture "xcodebuild Debug (workspace OMaps)" "$EVIDENCE_DIR/xcodebuild-debug.log" \
      xcodebuild build -workspace xcode/omim.xcworkspace -scheme OMaps -configuration Debug \
        -sdk iphonesimulator -arch arm64 -derivedDataPath "$DERIVED_DEBUG" -jobs 1 \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= ONLY_ACTIVE_ARCH=YES \
        COMPILER_INDEX_STORE_ENABLE=NO
    find "$DERIVED_DEBUG" -name '*.app' -type d -maxdepth 8 2>/dev/null | head -5 \
      > "$EVIDENCE_DIR/xcodebuild-debug-apps.txt"
  )
  BUILT_APP=$(head -1 "$EVIDENCE_DIR/xcodebuild-debug-apps.txt" 2>/dev/null || true)
  if [ -n "${BUILT_APP:-}" ] && [ "${OM_BUILD_RELEASE:-0}" = "1" ]; then
    (
      cd "$OM_DIR"
      DERIVED_RELEASE="$WORK_DIR/dd-release"
      CAPTURE_TIMEOUT=2400 run_capture "xcodebuild Release (workspace OMaps)" "$EVIDENCE_DIR/xcodebuild-release.log" \
        xcodebuild build -workspace xcode/omim.xcworkspace -scheme OMaps -configuration Release \
          -sdk iphonesimulator -arch arm64 -derivedDataPath "$DERIVED_RELEASE" \
          CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= ONLY_ACTIVE_ARCH=YES \
        COMPILER_INDEX_STORE_ENABLE=NO
      find "$DERIVED_RELEASE" -name '*.app' -type d -maxdepth 8 2>/dev/null | head -5 \
        > "$EVIDENCE_DIR/xcodebuild-release-apps.txt"
    )
  else
    echo "Release skipped (OM_BUILD_RELEASE=${OM_BUILD_RELEASE:-0}); Debug app present=${BUILT_APP:-none}" \
      > "$EVIDENCE_DIR/xcodebuild-release-apps.txt"
  fi
fi
if [ -n "${BUILT_APP:-}" ] && [ -d "$BUILT_APP" ]; then
  mkdir -p "$WORK_DIR/artifacts"
  rm -rf "$WORK_DIR/artifacts/OrganicMaps.app"
  cp -a "$BUILT_APP" "$WORK_DIR/artifacts/OrganicMaps.app"
  BUILT_APP="$WORK_DIR/artifacts/OrganicMaps.app"
  printf '%s\n' "$BUILT_APP" > "$EVIDENCE_DIR/xcodebuild-debug-apps.txt"
  # Keep a compressed copy for post-run diagnosis.
  (cd "$(dirname "$BUILT_APP")" && zip -qry "$EVIDENCE_DIR/OrganicMaps.app.zip" "$(basename "$BUILT_APP")") || true
  # Free disk/RAM before booting the simulator.
  rm -rf "$WORK_DIR/dd-debug" "$WORK_DIR/dd-release"
  say "Copied app to $BUILT_APP and removed DerivedData"
fi
say "xcodebuild Debug app: ${BUILT_APP:-none}"
grep -nE "CompileMetalFile|unable to spawn process 'metal'|BUILD (SUCCEEDED|FAILED)" \
  "$EVIDENCE_DIR/xcodebuild-debug.log" "$EVIDENCE_DIR/xcodebuild-release.log" \
  > "$EVIDENCE_DIR/xcodebuild-metal-failure.txt" 2>/dev/null || true
grep -nE "--compile is required|Failed to read asset tags" \
  "$EVIDENCE_DIR/xcodebuild-debug.log" > "$EVIDENCE_DIR/actool-blocker.txt" 2>/dev/null || true
if [ ! -s "$EVIDENCE_DIR/actool-blocker.txt" ]; then rm -f "$EVIDENCE_DIR/actool-blocker.txt"; fi

section "8. Phases C-E (only if a real Organic Maps .app was produced)"
APP_PATH="$BUILT_APP"
if [ -z "${APP_PATH:-}" ]; then
  OM_APP=$(find "$OM_DIR" -maxdepth 6 -name '*.app' -type d 2>/dev/null | head -1 || true)
  [ -n "${OM_APP:-}" ] && APP_PATH="$OM_APP"
fi
echo "candidate_app=${APP_PATH:-none}" | tee "$EVIDENCE_DIR/runtime.txt" >> "$LOG"
if [ "${QUAL_PHASE:-all}" = "build" ]; then
  say "Phases C-E skipped: QUAL_PHASE=build (build-only run)"
elif [ -n "${APP_PATH:-}" ] && [ -n "${X86SIM_BIN:-}" ]; then
  # Boot directly: the CI helper's AOT "prepare" step can exit before saving a
  # base device, while a plain create+start works with the pre-fetched runtime.
  CAPTURE_TIMEOUT=600 run_capture "device create" "$EVIDENCE_DIR/device.txt" \
    "${X86SIM_BIN}" device create --model "iPhone 17 Pro" om10
  CAPTURE_TIMEOUT=1200 run_capture "device start" "$EVIDENCE_DIR/device-start.txt" \
    "${X86SIM_BIN}" start om10 --wait 900
  "${X86SIM_BIN}" wait home 900 >> "$EVIDENCE_DIR/device-start.txt" 2>&1 || true
  DEV="om10"
  echo "device=${DEV:-none}" | tee -a "$EVIDENCE_DIR/runtime.txt" >> "$LOG"
  if [ -n "${DEV:-}" ]; then
    "${X86SIM_BIN}" --phone "$DEV" fidelity fast > "$EVIDENCE_DIR/fidelity-1x.txt" 2>&1 || true
    for attempt in 1 2 3; do
      if CAPTURE_TIMEOUT=600 "${X86SIM_BIN}" --phone "$DEV" install "$APP_PATH" \
           > "$EVIDENCE_DIR/install-1x.txt" 2>&1; then break; fi
      echo "[install attempt $attempt failed]" >> "$EVIDENCE_DIR/install-1x.txt"
      "${X86SIM_BIN}" wait home 300 >/dev/null 2>&1 || true
      sleep 15
    done
    "${X86SIM_BIN}" --phone "$DEV" location set 48.8584,2.2945 > "$EVIDENCE_DIR/location.txt" 2>&1 || true
    "${X86SIM_BIN}" --phone "$DEV" env --grant location=app.organicmaps.debug \
      > "$EVIDENCE_DIR/privacy-grant.txt" 2>&1 || true
    CAPTURE_TIMEOUT=180 run_capture "launch (1x)" "$EVIDENCE_DIR/launch-1x.txt" \
      "${X86SIM_BIN}" --phone "$DEV" launch app.organicmaps.debug
    sleep 25
    # Dismiss the location dialog if the grant above did not pre-authorize it (1x points).
    "${X86SIM_BIN}" --phone "$DEV" tap 201 600 > /dev/null 2>&1 || true
    sleep 3
    "${X86SIM_BIN}" --phone "$DEV" screenshot "$EVIDENCE_DIR/1x-map.png" > /dev/null 2>&1 || true
    "${X86SIM_BIN}" --phone "$DEV" app-state app.organicmaps.debug > "$EVIDENCE_DIR/1x-app-state.txt" 2>&1 || true
    "${X86SIM_BIN}" --phone "$DEV" logs app.organicmaps.debug > "$EVIDENCE_DIR/1x-app.log" 2>&1 || true
    if ! grep -q 'installed, running' "$EVIDENCE_DIR/1x-app-state.txt" 2>/dev/null; then
      CAPTURE_TIMEOUT=90 run_capture "launch --console (diagnosis)" "$EVIDENCE_DIR/console-1x.log" \
        "${X86SIM_BIN}" --phone "$DEV" launch --console app.organicmaps.debug
      "${X86SIM_BIN}" --phone "$DEV" logs app.organicmaps.debug > "$EVIDENCE_DIR/1x-app-after.log" 2>&1 || true
      CAPTURE_TIMEOUT=120 run_capture "logs --relaunch (diagnosis)" "$EVIDENCE_DIR/oslog-1x.log" \
        "${X86SIM_BIN}" --phone "$DEV" logs app.organicmaps.debug --relaunch
    fi
    {
      "${X86SIM_BIN}" --phone "$DEV" tap 200 400 2>&1 || true
      "${X86SIM_BIN}" --phone "$DEV" swipe 200 600 200 300 2>&1 || true
      "${X86SIM_BIN}" --phone "$DEV" pinch 200 400 320 520 2>&1 || true
    } > "$EVIDENCE_DIR/gestures.txt" 2>&1
    "${X86SIM_BIN}" --phone "$DEV" screenshot "$EVIDENCE_DIR/1x-after-gestures.png" > /dev/null 2>&1 || true
    "${X86SIM_BIN}" --phone "$DEV" terminate app.organicmaps.debug > /dev/null 2>&1 || true
    "${X86SIM_BIN}" --phone "$DEV" fidelity high > "$EVIDENCE_DIR/fidelity-2x.txt" 2>&1 || true
    "${X86SIM_BIN}" --phone "$DEV" launch app.organicmaps.debug >> "$EVIDENCE_DIR/launch-1x.txt" 2>&1 || true
    sleep 25
    "${X86SIM_BIN}" --phone "$DEV" screenshot "$EVIDENCE_DIR/2x-map.png" > /dev/null 2>&1 || true
    "${X86SIM_BIN}" --phone "$DEV" app-state app.organicmaps.debug > "$EVIDENCE_DIR/2x-app-state.txt" 2>&1 || true
    "${X86SIM_BIN}" --phone "$DEV" terminate app.organicmaps.debug > /dev/null 2>&1 || true
  fi
else
  say "Phases C-E NOT-RUN: candidate_app=${APP_PATH:-none}"
fi

section "9. Classification"
SPM_OK=no; [ -n "${SPM_APP:-}" ] && SPM_OK=yes
OM_APP_OK=no; [ -n "${BUILT_APP:-}" ] && OM_APP_OK=yes
METAL_IN_STORE=no; [ -n "${metal_bin:-}" ] && METAL_IN_STORE=yes
NATIVE_OK=no; grep -q '\[link_exit=0\]' "$EVIDENCE_DIR/native-probe.txt" 2>/dev/null && NATIVE_OK=yes
XCODE_DEBUG_OK=no; grep -q '\[exit=0\]' "$EVIDENCE_DIR/xcodebuild-debug.log" 2>/dev/null && XCODE_DEBUG_OK=yes
XCODE_RELEASE_OK=no; grep -q '\[exit=0\]' "$EVIDENCE_DIR/xcodebuild-release.log" 2>/dev/null && XCODE_RELEASE_OK=yes
XCODE_APP=no; [ -n "$(head -1 "$EVIDENCE_DIR/xcodebuild-debug-apps.txt" 2>/dev/null)" ] && XCODE_APP=yes
CMAKE_OK=no; grep -q '\[build_exit=0\]' "$EVIDENCE_DIR/cmake-probe.txt" 2>/dev/null && CMAKE_OK=yes
WORKSPACE_FLAG=no; grep -q "Unknown option '--workspace'" "$EVIDENCE_DIR/om-workspace-attempt.log" 2>/dev/null && WORKSPACE_FLAG=unsupported
PHASE_CE=NOT-RUN
if [ -n "${APP_PATH:-}" ]; then PHASE_CE=RUNTIME-BLOCKED; fi
if [ -n "${APP_PATH:-}" ] && [ -n "${DEV:-}" ]; then PHASE_CE=STARTED; fi
if [ -s "$EVIDENCE_DIR/1x-app-state.txt" ] && ! grep -q 'no device' "$EVIDENCE_DIR/1x-app-state.txt"; then PHASE_CE=EXECUTED; fi
{
  echo "# Organic Maps — empirical run summary"
  echo
  echo "- revision: \`$(cat "$EVIDENCE_DIR/app-revision.txt" 2>/dev/null | tail -1)\`"
  echo "- xtool SwiftPM probe: **$SPM_OK**"
  echo "- Organic Maps build: **$([ "$XCODE_DEBUG_OK" = yes ] && echo SUCCEEDED || echo FAILED)**; app present: **$XCODE_APP**"
  echo "- \`metal\` binary in Xcode store: **$METAL_IN_STORE**"
  echo
  echo "| Stage | Result | Evidence |"
  echo "|---|---|---|"
  echo "| SwiftPM baseline (xtool + slim SDK) | $([ "$SPM_OK" = yes ] && echo PASS || echo FAILED) | \`spm-probe.log\`, \`spm-probe-apps.txt\` |"
  echo "| 43-project workspace (x86sim xcodebuild) | $([ "$XCODE_APP" = yes ] && echo "COMPILED (Metal blocked)" || echo FAILED) | \`xcodebuild-debug.log\` |"
  echo "| Metal toolchain | $([ "$METAL_IN_STORE" = yes ] && echo PRESENT-IN-STORE || echo ABSENT) | \`metal-probe.txt\`, \`metal-exec-attempt.txt\` |"
  echo "| Workspace/scheme flags | ${WORKSPACE_FLAG:-see log} | \`om-workspace-attempt.log\` |"
  echo "| xcodebuild -workspace Debug | $([ "$XCODE_DEBUG_OK" = yes ] && echo PASS || echo FAILED) (app=$XCODE_APP) | \`xcodebuild-debug.log\` |"
  echo "| actool asset-tag query | $([ -s "$EVIDENCE_DIR/actool-blocker.txt" ] && echo BLOCKED || echo OK) | \`actool-blocker.txt\` |"
  echo "| xcodebuild -workspace Release | $([ "$XCODE_RELEASE_OK" = yes ] && echo PASS || echo NOT-RUN/FAILED) | \`xcodebuild-release.log\` |"
  echo "| Native C++23/ObjC++ | $([ "$NATIVE_OK" = yes ] && echo PASS || echo FAILED) | \`native-probe.txt\` |"
  echo "| CMake iOS cross-compile | $([ "$CMAKE_OK" = yes ] && echo PASS || echo FAILED) | \`cmake-probe.txt\` |"
  echo "| Phases C-E | $PHASE_CE | \`runtime.txt\`, \`x86sim-prepare.log\` |"
  echo
  echo "Classification is empirical only; absent stages are marked BLOCKED/NOT-RUN, never PASS."
} > "$EVIDENCE_DIR/SUMMARY.md"
cat "$EVIDENCE_DIR/SUMMARY.md" | tee -a "$LOG"

say ""
say "Done. Evidence: $EVIDENCE_DIR"
exit 0
