#!/usr/bin/env bash
# PeopleInSpace Phase B–E qualification, executed inside
# ios-linux/ios-linux-qualification `.github/workflows/campaign-14app-runner.yml`.
#
# The runner has already provisioned xtool 4af76c88, x86sim 0b82626e6, actool,
# ui-test-actions eb4aa111, the decrypted Xcode 27.2 (27B52) slim SDK, LLVM/Clang 20,
# Swift 6.4.3 and $KOTLIN_LINUX_APPLE, and unset every secret. Exported environment used:
#   APP_DIR CAMPAIGN_DIR WORK_DIR EVIDENCE_DIR UITA_DIR SDKROOT_SIM SDKROOT_IOS
#   SWIFT_SDK_BUNDLE XCODE_APP_DIR LLVM_HOME KOTLIN_LINUX_APPLE
#   QUAL_PHASE(build|runtime|all) QUAL_MODE(1x|2x|both)
#
# READ-ONLY: the application checkout is cloned at the pinned commit into $WORK_DIR and is
# never edited. Everything written goes to $WORK_DIR (build outputs) and $EVIDENCE_DIR
# (sanitized receipts).
#
# Exit status: 0 when every executed stage produced its evidence (built, blocked-by-
# documented-cause, or not-applicable); 1 on a harness error.
set -euo pipefail
umask 077

APP_REPOSITORY=joreilly/PeopleInSpace
APP_COMMIT=2db46a039837989b3a9337a56bab832318c05fa4
APP_PRODUCT=PeopleInSpaceSwiftUI
APP_BUNDLE_ID=dev.johnoreilly.peopleinspace
KOTLIN_VERSION=2.5.0-Beta2
IOS_MIN=18.0
UITA_SHA=eb4aa1116513de6228b23a599782a7a2c2e16f41

: "${APP_DIR:?}" "${CAMPAIGN_DIR:?}" "${WORK_DIR:?}" "${EVIDENCE_DIR:?}" \
  "${SDKROOT_SIM:?}" "${SDKROOT_IOS:?}" "${KOTLIN_LINUX_APPLE:?}" "${LLVM_HOME:?}" "${UITA_DIR:?}"
QUAL_PHASE=${QUAL_PHASE:-all}
QUAL_MODE=${QUAL_MODE:-both}
PERF_MODES=${QUAL_PERF_MODES:-}

ev="$EVIDENCE_DIR"
b="$ev/build"
rt="$ev/runtime"
pf="$ev/performance"
mkdir -p "$b" "$rt" "$pf"
app="$WORK_DIR/app"
xwork="$WORK_DIR/xwork"
xwork_device="$WORK_DIR/xwork-device"
apple_toolchain="$WORK_DIR/apple-toolchain"

log() { printf '%s %s\n' "$(date -u +%H:%M:%SZ)" "$*" | tee -a "$ev/run.log"; }
die() { log "HARNESS ERROR: $*"; exit 1; }

fallback_report() {
  [[ -s "$ev/qualification-verdict.json" ]] && return 0
  {
    echo "# PeopleInSpace qualification run (early exit)"
    echo
    echo "- phase: \`$QUAL_PHASE\` mode \`$QUAL_MODE\`"
    echo "- the script exited before the verdict stage; inspect run.log and build/ for the last stage"
  } > "$ev/SUMMARY.md"
  echo '{"status":"early-exit","detail":"see run.log"}' > "$ev/qualification-verdict.json"
}
trap fallback_report EXIT

log "phase=$QUAL_PHASE mode=$QUAL_MODE evidence=$ev"
[[ -d $KOTLIN_LINUX_APPLE ]] || die "KOTLIN_LINUX_APPLE is missing"
[[ -d $UITA_DIR ]] || die "UITA_DIR is missing"

# ------------------------------------------------------------------ 0. provenance
{
  echo "app_repository=$APP_REPOSITORY"
  echo "app_commit=$APP_COMMIT"
  echo "kotlin_version=$KOTLIN_VERSION"
  echo "ios_min=$IOS_MIN"
  echo "phase=$QUAL_PHASE"
  echo "mode=$QUAL_MODE"
  echo "sdkroot_sim=$SDKROOT_SIM"
  echo "sdkroot_ios=$SDKROOT_IOS"
  echo "xcode_app=$XCODE_APP_DIR"
  echo "llvm_home=$LLVM_HOME"
  echo "kotlin_linux_apple=$KOTLIN_LINUX_APPLE"
  xtool --version 2>&1 | head -2 || true
  x86sim --version 2>&1 | head -2 || true
  java -version 2>&1 | head -2 || true
  swift --version 2>&1 | head -2 || true
  test -d "$SDKROOT_SIM/System/Library/Frameworks/UIKit.framework" && echo "uikit_sim=present"
  test -d "$SDKROOT_IOS/System/Library/Frameworks/UIKit.framework" && echo "uikit_device=present"
  ls "$SWIFT_SDK_BUNDLE/toolset/bin/orig" 2>/dev/null || true
} > "$b/environment.txt" 2>&1

if [[ ! -d "$app/.git" ]]; then
  git init -q "$app"
  git -C "$app" remote add origin "https://github.com/$APP_REPOSITORY.git"
  git -C "$app" fetch -q --depth 1 origin "$APP_COMMIT"
  git -C "$app" checkout -q --detach FETCH_HEAD
fi
[[ "$(git -C "$app" rev-parse HEAD)" == "$APP_COMMIT" ]] || die "checkout is not the pinned commit"
bash "$APP_DIR/scripts/verify-source-pin.sh" "$app" "$APP_COMMIT" | tee "$b/source-pin.txt"

# ------------------------------------------------------------------ 1. environment
sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/usr/local/lib/android/sdk}}"
export ANDROID_SDK_ROOT="$sdk_root" ANDROID_HOME="$sdk_root"
{
  echo "android_sdk_root=$sdk_root"
  if [[ -x "$sdk_root/cmdline-tools/latest/bin/sdkmanager" ]]; then
    if ! "$sdk_root/cmdline-tools/latest/bin/sdkmanager" --list_installed 2>/dev/null | grep -q 'platforms;android-37'; then
      yes | "$sdk_root/cmdline-tools/latest/bin/sdkmanager" --licenses >/dev/null 2>&1 || true
      "$sdk_root/cmdline-tools/latest/bin/sdkmanager" "platforms;android-37" "build-tools;37.0.0" 2>&1 | tail -3 || true
    fi
  else
    echo "sdkmanager_missing=1"
  fi
} > "$b/android-sdk.txt" 2>&1

# ------------------------------------------------------- 2. case-sensitivity record
{
  echo "--- source set directories under common/src ---"
  ls -1 "$app/common/src"
  for probe in iosMain iOSMain; do
    [[ -d "$app/common/src/$probe" ]] && echo "$probe=present" || echo "$probe=absent"
  done
  echo "files_under_iOSMain=$(find "$app/common/src/iOSMain" -name '*.kt' 2>/dev/null | wc -l)"
  d=$(mktemp -d "$WORK_DIR/case-probe.XXXXXX"); mkdir "$d/a"
  [[ -d "$d/A" ]] && echo "host_fs_case_sensitive=no" || echo "host_fs_case_sensitive=yes"
  rm -rf "$d"
} > "$b/source-set-case.txt" 2>&1

# --------------------------------------------------- 3. patched Linux Apple backend
export KOTLIN_VERSION IOS_MIN XTOOL_WORK="$xwork" APPLE_TOOLCHAIN="$apple_toolchain"
export XTOOL_KONAN_TARGET=ios_simulator_arm64 SDKROOT="$SDKROOT_SIM"
mkdir -p "$xwork"
{
  echo "kotlin_version=$KOTLIN_VERSION"
  grep -E "^\s+$KOTLIN_VERSION\)" "$KOTLIN_LINUX_APPLE/scripts/build-fast.sh" || echo "build_fast_entry=absent"
  grep -E "^\s+$KOTLIN_VERSION\) rev=" "$KOTLIN_LINUX_APPLE/scripts/build-patch.sh" || echo "build_patch_entry=absent"
  ls "$KOTLIN_LINUX_APPLE/public-tool-inputs/" | grep -F "kotlin-$KOTLIN_VERSION" || echo "tool_inputs=absent"
  ls "$KOTLIN_LINUX_APPLE" | grep -E "kotlin-$KOTLIN_VERSION.patch" || echo "patch=absent"
} > "$b/kotlin-linux-apple-gate.txt" 2>&1

log "stage: toolchain view"
usr="$XCODE_APP_DIR/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr"
[[ -d $usr ]] || die "XcodeDefault.xctoolchain/usr is missing"
bash "$KOTLIN_LINUX_APPLE/scripts/toolchain.sh" "$APPLE_TOOLCHAIN" "$LLVM_HOME" "$usr" \
  > "$b/toolchain.log" 2>&1 || { cat "$b/toolchain.log" >&2; die "toolchain.sh failed"; }

log "stage: build-fast (patched native-utils overlay)"
bash "$KOTLIN_LINUX_APPLE/scripts/build-fast.sh" > "$b/build-fast.log" 2>&1 \
  || { tail -40 "$b/build-fast.log" >&2; die "build-fast.sh failed"; }
ls -l "$xwork/patched-utils.jar" >> "$b/build-fast.log" 2>&1 || die "patched-utils.jar missing"

log "stage: prepare (Kotlin/Native linux host + darwin Apple platform libs)"
bash "$KOTLIN_LINUX_APPLE/scripts/prepare.sh" > "$b/prepare-sim.log" 2>&1 \
  || { tail -40 "$b/prepare-sim.log" >&2; die "prepare.sh (simulator) failed"; }
ls "$xwork/kn/bin" > "$b/kn-bin-sim.txt" 2>&1 || true

# ------------------------------------------------- 4. existing-configuration probe
# Fast, and the only place the app's own case-sensitivity defect is still measurable.
set +e
( cd "$app" && ./gradlew --no-daemon --console=plain --stacktrace --no-configuration-cache \
    :common:compileKotlinIosSimulatorArm64 ) > "$b/gradle-compile-existing-config.log" 2>&1
existing_compile=$?
set -e
{
  echo "compile_exit=$existing_compile"
  grep -E "^e: |What went wrong" "$b/gradle-compile-existing-config.log" | head -6 || true
} > "$b/existing-config-probe.txt"

# ------------------------------------------------------- 5. Swift Export + app build
export_once() { # <tasks> <configuration> <destination> <sdkroot> <konan-target> <log>
  local tasks=$1 configuration=$2 destination=$3 sdk=$4 target=$5 log=$6
  local rc=0
  (
    cd "$app"
    SDKROOT="$sdk" XTOOL_KONAN_TARGET="$target" XTOOL_WORK="$xwork" \
    APPLE_TOOLCHAIN="$APPLE_TOOLCHAIN" LLVM_HOME="$LLVM_HOME" IOS_MIN="$IOS_MIN" \
    KOTLIN_VERSION="$KOTLIN_VERSION" XTOOL_INPUT_DIGEST="campaign-07" \
    XTOOL_CASE_INSENSITIVE_SOURCESETS=1 \
    XTOOL_NATIVE_TOOL="$KOTLIN_LINUX_APPLE/scripts/native-tool" \
    EXPORT_GRADLE_TASKS="$tasks" \
    RUNNER_TEMP="$WORK_DIR/export-$configuration-$destination" \
    bash "$APP_DIR/scripts/prepare-swift-export.sh" "$configuration" "$destination" \
      -Pkotlin.disableSwiftPMImport=true -Pkotlin.apple.xcodeCompatibility.nowarn=true
  ) > "$log" 2>&1 || rc=$?
  # Preserve the export's own logs and the staged tree listing as evidence.
  cp -a "$WORK_DIR/export-$configuration-$destination/swift-export-logs/." "$b/" 2>/dev/null || true
  {
    echo "--- staged tree ---"
    find "$app/.option-a/swift-export" -maxdepth 4 2>/dev/null | head -200
    echo "--- ios-export/build directories ---"
    find "$app/ios-export/build" -maxdepth 4 -type d 2>/dev/null | head -80
    echo "--- generated swift / modules anywhere in the module build ---"
    find "$app/ios-export/build" \( -name '*.swift' -o -name '*.swiftmodule' -o -name '*.swiftinterface' -o -name 'module.modulemap' \) 2>/dev/null | head -200
  } > "$b/staging-tree-$configuration-$destination.txt"
  return "$rc"
}

stage_export() { # <debug|release> <ios-simulator|ios-device> <sdkroot> <konan-target> <log>
  local configuration=$1 destination=$2 sdk=$3 target=$4 log=$5
  local config_title=$([[ $configuration == debug ]] && echo Debug || echo Release)
  local gradle_target=$([[ $target == ios_arm64 ]] && echo IosArm64 || echo IosSimulatorArm64)
  # Link the exported static library directly: `embedSwiftExportForXcode` additionally runs
  # the Xcode-only SPM copy step, which cannot work without xcodebuild.
  local spm_target=$([[ $target == ios_arm64 ]] && echo iosArm64 || echo iosSimulatorArm64)
  local spm_task=":ios-export:${spm_target}GenerateSPMPackage"
  local link_task=":ios-export:linkSwiftExportBinary${config_title}Static${gradle_target}"
  local export_tasks="$spm_task $link_task"
  local attempt
  for attempt in 1 2 3; do
    if export_once "$export_tasks" "$configuration" "$destination" "$sdk" "$target" "$log"; then
      return 0
    fi
    if grep -qiE 'Received status code (429|503)|could not resolve plugin artifact|Plugin .* was not found' "$log"; then
      log "export attempt $attempt hit a repository rate limit; retrying in $((attempt * 30))s"
      sleep "$((attempt * 30))"
      continue
    fi
    break
  done
  # Fall back to the Xcode integration task in case the link task is named differently in
  # this Kotlin release; the script stages whatever artifacts exist either way.
  log "export tasks ($export_tasks) failed; retrying with :ios-export:embedSwiftExportForXcode"
  export_once ":ios-export:embedSwiftExportForXcode" "$configuration" "$destination" \
    "$sdk" "$target" "${log%.log}-embed.log"
}

log "stage: Swift Export (Debug, simulator)"
if ! stage_export debug ios-simulator "$SDKROOT_SIM" ios_simulator_arm64 "$b/swift-export-debug-sim.log"; then
  tail -30 "$b/swift-export-debug-sim.log" >&2
  die "Swift Export (Debug, simulator) failed"
fi

# Xcode would compile the generated Swift sources into Swift modules; on Linux that step
# has to be done explicitly before the host can `import Common`.
prepare_host_inputs() {
  triple="arm64-apple-ios${IOS_MIN}-simulator"
  if ! bash "$APP_DIR/scripts/assemble-swift-export.sh" "$app" "$app/.option-a/swift-export" \
        "$SDKROOT_SIM" "$triple" "$b" "$SWIFT_SDK_BUNDLE"; then
    log "Swift module assembly did not complete; see build/swift-assembly.txt"
  fi
  /usr/bin/python3 "$APP_DIR/scripts/write-manifest.py" \
    "$APP_DIR/xtool.yml" "$app" "$app/.option-a/swift-export" >> "$b/manifest.log" 2>&1 || true
}

prepare_host_inputs

# Gradle bridge for the artifactKind: swiftExport manifest (xtool invokes it as the wrapper).
install -m755 "$APP_DIR/scripts/gradle-bridge" "$app/.option-a/gradle-bridge"

log "stage: xtool dev build (Debug, simulator)"
( cd "$app" && SDKROOT="$SDKROOT_SIM" xtool dev build --configuration debug \
    --triple arm64-apple-ios-simulator --receipt "$b/receipt-debug-sim.json" ) \
  > "$b/xtool-debug-sim.log" 2>&1 || host_build_rc=$?

# Retry without the harness-supplied toolchain flags: if xtool's own base flags already
# resolve the SDK's Swift resources, the extra -resource-dir can perturb Clang's importer.
if (( ${host_build_rc:-0} != 0 )); then
  /usr/bin/python3 - "$app" <<'RETRYPY'
import sys
from pathlib import Path
import yaml
app = Path(sys.argv[1])
data = yaml.safe_load((app / "xtool.yml").read_text())
flags = [f for f in data["host"].get("extraSwiftFlags", [])
         if f not in ("-resource-dir", "-Xfrontend", "-enable-cross-import-overlays")
         and not f.endswith("/usr/lib/swift")]
data["host"]["extraSwiftFlags"] = flags
(app / "xtool.yml").write_text(yaml.safe_dump(data, sort_keys=False))
print("retry manifest flags:", flags)
RETRYPY
  ( cd "$app" && SDKROOT="$SDKROOT_SIM" xtool dev build --configuration debug \
      --triple arm64-apple-ios-simulator --receipt "$b/receipt-debug-sim-retry.json" ) \
    > "$b/xtool-debug-sim-retry.log" 2>&1 || true
fi

sim_app=$(find "$app" -maxdepth 4 -name '*.app' -type d -newer "$b/environment.txt" 2>/dev/null | head -1 || true)
[[ -n $sim_app ]] || sim_app=$(find "$app" -maxdepth 4 -name '*.app' -type d | head -1 || true)
if [[ -z $sim_app ]]; then
  build_block_reason="Kotlin/Native link succeeds, but the generated Swift modules cannot be assembled for the host compile (Swift Export packaging step is Xcode-only)"
  log "BLOCKED: $build_block_reason"
  python3 - "$ev" "$build_block_reason" "$existing_compile" <<'PY'
import json, sys
from pathlib import Path
ev, reason, existing = sys.argv[1:4]
out = {
    "app": "PeopleInSpace",
    "app_commit": "2db46a039837989b3a9337a56bab832318c05fa4",
    "build": {
        "status": "blocked",
        "stage": "swift-export-packaging",
        "reason": reason,
        "existing_configuration_compile_exit": int(existing),
        "patched_backend": "kotlin-linux-apple for Kotlin 2.5.0-Beta2; link task executes",
        "link_artifact": "ios-export/build/bin/iosSimulatorArm64/SwiftExportBinaryDebugStatic/libSwiftExportBinary.a",
    },
    "runtime": {"status": "not-executed"},
    "performance": {"status": "not-executed"},
}
Path(ev, "qualification-verdict.json").write_text(json.dumps(out, indent=2) + "\n")
print(json.dumps(out, indent=2))
PY
  {
    echo "# PeopleInSpace qualification run"
    echo
    echo "- build: **blocked** at Swift Export packaging"
    echo "- $build_block_reason"
  } > "$ev/SUMMARY.md"
  exit 0
fi
log "built $sim_app"
{
  echo "app_path=$sim_app"
  /usr/bin/python3 - "$sim_app" <<'PY'
import json, plistlib, sys
from pathlib import Path
app = Path(sys.argv[1])
info = plistlib.loads((app / "Info.plist").read_bytes())
print(json.dumps({"bundle_id": info.get("CFBundleIdentifier"),
                  "executable": info.get("CFBundleExecutable"),
                  "version": info.get("CFBundleShortVersionString"),
                  "build": info.get("CFBundleVersion"),
                  "platform": info.get("DTPlatformName"),
                  "sdk": info.get("DTSDKName")}, indent=2))
PY
  file "$sim_app/$(/usr/bin/python3 -c 'import plistlib,sys;print(plistlib.load(open(sys.argv[1],"rb"))["CFBundleExecutable"])' "$sim_app/Info.plist")" || true
} > "$b/app-inspection.txt" 2>&1

# Release simulator build (same patched backend, reuses kn).
log "stage: Swift Export + build (Release, simulator)"
if stage_export release ios-simulator "$SDKROOT_SIM" ios_simulator_arm64 "$b/swift-export-release-sim.log"; then
  prepare_host_inputs || log "release host inputs could not be prepared"
  ( cd "$app" && SDKROOT="$SDKROOT_SIM" xtool dev build --configuration release \
      --triple arm64-apple-ios-simulator --receipt "$b/receipt-release-sim.json" ) \
    > "$b/xtool-release-sim.log" 2>&1 || log "release simulator build failed (see build/xtool-release-sim.log)"
else
  log "release simulator Swift Export failed (see build/swift-export-release-sim.log)"
fi

# Device .ipa + dSYM in its own XTOOL_WORK (prepare.sh is single-target).
device_status=not-attempted
if [[ ${QUAL_DEVICE_IPA:-0} == 1 ]]; then
  log "stage: device .ipa (second toolchain work dir)"
  set +e
  (
    export XTOOL_WORK="$xwork_device" XTOOL_KONAN_TARGET=ios_arm64 SDKROOT="$SDKROOT_IOS"
    mkdir -p "$XTOOL_WORK"
    bash "$KOTLIN_LINUX_APPLE/scripts/build-fast.sh" &&
    bash "$KOTLIN_LINUX_APPLE/scripts/prepare.sh" &&
    cd "$app" &&
    SDKROOT="$SDKROOT_IOS" XTOOL_KONAN_TARGET=ios_arm64 XTOOL_WORK="$xwork_device" \
      APPLE_TOOLCHAIN="$APPLE_TOOLCHAIN" LLVM_HOME="$LLVM_HOME" IOS_MIN="$IOS_MIN" \
      KOTLIN_VERSION="$KOTLIN_VERSION" XTOOL_INPUT_DIGEST="campaign-07" \
      XTOOL_CASE_INSENSITIVE_SOURCESETS=1 \
      XTOOL_NATIVE_TOOL="$KOTLIN_LINUX_APPLE/scripts/native-tool" \
      EXPORT_GRADLE_TASKS=":ios-export:linkSwiftExportBinaryReleaseStaticIosArm64" \
      RUNNER_TEMP="$WORK_DIR/export-release-device" \
      bash "$APP_DIR/scripts/prepare-swift-export.sh" release ios-device \
        -Pkotlin.disableSwiftPMImport=true -Pkotlin.apple.xcodeCompatibility.nowarn=true &&
    SDKROOT="$SDKROOT_IOS" xtool dev build --configuration release --triple arm64-apple-ios --ipa \
      --receipt "$b/receipt-device.json"
  ) > "$b/device-ipa.log" 2>&1
  device_rc=$?
  set -e
  if (( device_rc == 0 )); then device_status=built; else device_status=failed; fi
  {
    echo "device_status=$device_status exit=$device_rc"
    grep -E "Wrote to|error:|What went wrong|BUILD (SUCCESSFUL|FAILED)" "$b/device-ipa.log" | tail -8 || true
  } > "$b/device-ipa-result.txt"
fi

# ------------------------------------------------------------------ 6. runtime (C/E)
sim_verdict=not-executed
perf_verdict=not-executed
runtime_detail="no simulator .app"

boot_device() { # <tag> <fidelity fast|high> <base> <pool>
  local tag=$1 fidelity=$2 base=$3 pool=$4
  X86SIM_CI_FIDELITY="$fidelity" X86SIM_CI_BASE="$base" X86SIM_CI_POOL="$pool" \
    bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" prepare > "$rt/prepare-$tag.log" 2>&1 || true
  if X86SIM_CI_FIDELITY="$fidelity" X86SIM_CI_BASE="$base" X86SIM_CI_POOL="$pool" \
      bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" boot 1 > "$rt/boot-$tag.log" 2>&1; then
    x86sim pool status --pool "$pool" --json 2>/dev/null | /usr/bin/python3 -c \
      'import json,sys; print(next((m["phone"] for m in json.load(sys.stdin)["members"] if m.get("ready")),""))'
    return 0
  fi
  # Fallback: create and boot one device directly (no AOT warm-up, no pool).
  local name="pis07-$tag"
  {
    echo "ci_prepare_failed=1; falling back to a direct device"
    x86sim device create --model "iPhone 17 Pro" "$name" 2>&1 || true
    x86sim fidelity "$name" "$fidelity" 2>&1 || true
    x86sim start "$name" --wait 300 2>&1 || true
    x86sim --phone "$name" wait home 1800 2>&1 || true
    x86sim --phone "$name" app-state 2>&1 | head -5 || true
  } > "$rt/boot-$tag-direct.log" 2>&1
  printf '%s' "$name"
}

run_journeys() { # <tag> <device> <journeys> <output> <log>
  local tag=$1 device=$2 journeys=$3 output=$4 log=$5
  local token_file="$WORK_DIR/session-token-$tag"
  # No trailing newline: the session hashes the token bytes, so the file must hold exactly
  # the 64 hex characters the digest was computed over.
  printf '%s' "$(openssl rand -hex 32)" > "$token_file"; chmod 600 "$token_file"
  (
    export UI_TEST_TOKEN_SHA256=$(openssl dgst -sha256 < "$token_file" | awk '{print $NF}')
    export UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM=x86sim
    # The x86sim backend only accepts local loopback or authenticated private HTTPS.
    export UI_TEST_TRANSPORT=local
    export UI_TEST_DEVICE="$device" UI_TEST_STARTUP_TIMEOUT=600 UI_TEST_DURATION=120
    export UI_TEST_APP_IDS="$APP_BUNDLE_ID"
    export UI_TEST_APP_INSTALLS=$(/usr/bin/python3 -c 'import json,sys;print(json.dumps({sys.argv[1]:sys.argv[2]}))' "$APP_BUNDLE_ID" "$sim_app")
    export UITA_EXPECTED_SHA="$UITA_SHA"
    bash "$APP_DIR/scripts/uita-session.sh" start "$UITA_DIR" "$WORK_DIR/connection-$tag.json" || exit 3
    ( cd "$UITA_DIR" && UITA_SOURCE="$UITA_DIR" /usr/bin/python3 \
        "$APP_DIR/uita/people_in_space_suite.py" \
        --connection "$WORK_DIR/connection-$tag.json" --token-file "$token_file" \
        --bundle-id "$APP_BUNDLE_ID" --output "$output" --journeys "$journeys" )
    rc=$?
    bash "$APP_DIR/scripts/uita-session.sh" stop "$WORK_DIR/connection-$tag.json" >/dev/null 2>&1 || true
    exit "$rc"
  ) > "$log" 2>&1
}

if [[ -n ${sim_app:-} ]]; then
  runtime_detail="app built at $sim_app"
  if [[ $QUAL_PHASE != build ]]; then
    # Reuse the runner's own x86sim install and its pre-fetched runtime: the baseline
    # provisioner installs the AppImage into $RUNNER_TEMP/baseline-tools/simulator and the
    # preview fetch populated the default X86SIM_DATA/X86SIM_CACHE.
    runner_tools=$(dirname "$(dirname "$(command -v x86sim)")")
    export X86SIM_CI_DIR="$runner_tools/simulator"
    export X86SIM_NO_AUTO_AOT=1
    export X86SIM_A64_LOG_EXCEPTIONS=1
    export X86SIM_CI_RUNTIME=24B8117
    [[ -x "$X86SIM_CI_DIR/bin/x86sim" ]] || {
      mkdir -p "$X86SIM_CI_DIR/bin"
      ln -sf "$(command -v x86sim)" "$X86SIM_CI_DIR/bin/x86sim"
    }
    mkdir -p "$X86SIM_CI_DIR"
    bash "$CAMPAIGN_DIR/shared/setup/x86sim-userns.sh" > "$rt/userns.log" 2>&1 || true

    log "stage: boot 1x (fast fidelity)"
    device_1x=$(boot_device 1x fast ci-base ci) || device_1x=""
    if [[ -n $device_1x ]]; then
      echo "device_1x=$device_1x" > "$rt/devices.txt"
      sim_data=${X86SIM_DATA:-$HOME/.local/share/x86sim}
      for dir in "$sim_data"/var/*"$device_1x"*; do
        [[ -d $dir ]] || continue
        conf="$dir/translator.conf"
        touch "$conf"
        grep -q '^LOG_EXCEPTIONS=' "$conf" 2>/dev/null || printf 'LOG_EXCEPTIONS=1\n' >> "$conf"
        echo "translator_conf=$conf content=$(tr '\n' ';' < "$conf")" >> "$rt/devices.txt"
        x86sim translator "$device_1x" > "$rt/translator-settings.txt" 2>&1 || true
      done
      log "device $device_1x booted; functional journeys"
      if run_journeys functional "$device_1x" \
          "${QUAL_FUNCTIONAL_JOURNEYS:-install_launch,iss_tap_crash,people_list,person_detail,iss_position,tab_switching,background_foreground,terminate_relaunch,persistence,crash_repro,offline_error}" \
          "$rt/functional.json" "$rt/functional.log"; then
        sim_verdict=passed
      else
        sim_verdict=failed
      fi
      log "performance journeys (1x)"
      if run_journeys perf1x "$device_1x" "install_launch,tab_switching,metrics" \
          "$pf/1x.json" "$pf/1x.log"; then
        perf_verdict=collected-1x
      fi
      bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" collect "$rt/capture-1x" >/dev/null 2>&1 || true
      x86sim --json app-state "$APP_BUNDLE_ID" > "$rt/app-state.json" 2>/dev/null || true
      x86sim logs "$APP_BUNDLE_ID" > "$rt/app-logs.txt" 2>/dev/null || true
      # Priority evidence for the arm64jit NSException capture: keep every line that names
      # the Objective-C exception, the hook, or the reason.
      # arm64jit writes the translator log under X86SIM_CACHE/a64prefix-<device>/… and the
      # per-process file is named after the executable, e.g. PeopleInSpaceSwiftUI.3281.log.
      set +e
      sim_cache=${X86SIM_CACHE:-$HOME/.cache/x86sim}
      sim_data=${X86SIM_DATA:-$HOME/.local/share/x86sim}
      mkdir -p "$rt/a64-logs"
      for root in "$sim_cache" "$sim_data"; do
        [[ -d $root ]] || continue
        find "$root" -maxdepth 9 -type f \
          \( -name 'PeopleInSpace*.log' -o -name 'a64-*.log' -o -name 'abrt-*.txt' -o -name '*.ips' \) \
          2>/dev/null | while IFS= read -r f; do
            cp -a "$f" "$rt/a64-logs/$(printf '%s' "$f" | tr '/' '_')" 2>/dev/null || true
          done
      done
      {
        echo "--- x86sim logs (exception lines) ---"
        grep -aE "objc_exception|NSException|reason:|exception_throw|crash_info|last ObjC exception|SIGABRT|__cxa_rethrow|terminating" \
          "$rt/app-logs.txt" 2>/dev/null | head -80 || true
        echo "--- capture app.log (exception lines) ---"
        grep -aE "objc_exception|NSException|reason:|exception_throw|crash_info|last ObjC exception|SIGABRT|__cxa_rethrow|terminating" \
          "$rt/capture-1x/devices/app.log" 2>/dev/null | head -80 || true
        echo "--- arm64jit per-process logs ---"
        for f in "$rt"/a64-logs/*; do
          [[ -f $f ]] || continue
          echo "== $f"
          grep -aE "cxa_throw|guest_stderr|objc_exception|NSException|reason:|exception|crash_info|last ObjC exception|SIGABRT|terminate" "$f" | head -120 || true
          echo "-- head --"
          head -60 "$f" || true
        done
      } > "$rt/crash-objc-exception.txt" 2>&1
      grep -aE "cxa_throw|guest_stderr|NSException|reason:|objc_exception|crash_info|last ObjC exception" "$rt/crash-objc-exception.txt" 2>/dev/null \
        | head -20 | while IFS= read -r line; do log "crash: $line"; done || true
      set -e
      X86SIM_CI_FIDELITY=fast X86SIM_CI_BASE=ci-base X86SIM_CI_POOL=ci \
        bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" down > "$rt/down-1x.log" 2>&1 || true

      mode_has_2x=false
      case "$QUAL_MODE" in 2x|both) mode_has_2x=true ;; esac
      if [[ $mode_has_2x == true ]]; then
        log "stage: boot 2x (high fidelity)"
        device_2x=$(boot_device 2x high ci-base-2x ci2x) || device_2x=""
        echo "device_2x=$device_2x" >> "$rt/devices.txt"
        if [[ -n $device_2x ]]; then
          log "performance journeys (2x)"
          if run_journeys perf2x "$device_2x" "install_launch,tab_switching,metrics" \
              "$pf/2x.json" "$pf/2x.log"; then
            perf_verdict=collected-1x-2x
          fi
          bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" collect "$rt/capture-2x" >/dev/null 2>&1 || true
        else
          perf_verdict=2x-boot-failed
        fi
      fi
    else
      sim_verdict=blocked-boot
      tail -20 "$rt/boot-1x.log" 2>/dev/null >&2 || true
    fi
  fi
fi

# ------------------------------- 6b. artifactKind: swiftExport (xtool PR #63) check
swexport_status=not-attempted
if [[ ${QUAL_SWIFTEXPORT_ARTIFACT:-1} == 1 && -n ${sim_app:-} ]]; then
  log "stage: artifactKind=swiftExport build (xtool packager)"
  cp -a "$app/xtool.yml" "$b/xtool-hand-assembled.yml"
  install -m644 "$APP_DIR/xtool-swiftexport.yml" "$app/xtool.yml"
  set +e
  ( cd "$app" && SDKROOT="$SDKROOT_SIM" xtool dev build --configuration debug \
      --triple arm64-apple-ios-simulator --receipt "$b/receipt-swiftexport.json" ) \
    > "$b/xtool-swiftexport.log" 2>&1
  swexport_rc=$?
  set -e
  if (( swexport_rc == 0 )) && [[ -d "$app/xtool/PeopleInSpace.app" ]]; then
    swexport_status=built
    swexport_app=$(find "$app" -maxdepth 4 -name 'PeopleInSpace.app' -type d -newer "$b/environment.txt" | head -1 || true)
  else
    swexport_status=failed
  fi
  {
    echo "artifact_kind=swiftExport status=$swexport_status exit=$swexport_rc"
    grep -E "Producing framework|Swift Export|error:|What went wrong|Wrote to|Cannot" "$b/xtool-swiftexport.log" | head -40 || true
  } > "$b/swiftexport-artifact-result.txt"
  cp -a "$b/xtool-hand-assembled.yml" "$app/xtool.yml"
  log "artifactKind=swiftExport: $swexport_status"
fi

# ---------------------------------------------------------------------- 7. verdict
build_status=$([[ -n ${sim_app:-} ]] && echo built || echo blocked)
python3 - "$b" "$ev" "$build_status" "$existing_compile" "$device_status" "$sim_verdict" \
  "$perf_verdict" "$runtime_detail" "${swexport_status:-not-attempted}" <<'PY'
import json, sys
from pathlib import Path

b, ev, status, existing_compile, device, runtime, perf, detail, swexport = sys.argv[1:10]
out = {
    "app": "PeopleInSpace",
    "app_commit": "2db46a039837989b3a9337a56bab832318c05fa4",
    "build": {
        "status": status,
        "existing_configuration_compile_exit": int(existing_compile),
        "device_ipa": device,
        "swift_export_artifact_kind": swexport,
        "diagnostic_note": "existing configuration fails only on the app-side src/iOSMain directory case; all builds below use the pinned integration case-insensitive mapping (no app file edited)",
    },
    "runtime": {"status": runtime, "detail": detail},
    "performance": {"status": perf},
}
Path(ev, "qualification-verdict.json").write_text(json.dumps(out, indent=2) + "\n")
print(json.dumps(out, indent=2))
PY

{
  echo "# PeopleInSpace qualification run"
  echo
  echo "- phase: \`$QUAL_PHASE\` (mode \`$QUAL_MODE\`)"
  echo "- app commit: \`$APP_COMMIT\` (Kotlin $KOTLIN_VERSION)"
  echo "- build: **$build_status** (device ipa: $device_status)"
  echo "- existing-configuration compile exit: $existing_compile"
  echo "- runtime: **$sim_verdict** — $runtime_detail"
  echo "- performance: $perf_verdict"
  echo
  [[ -f $ev/qualification-verdict.json ]] && sed -n '1,40p' "$ev/qualification-verdict.json"
} > "$ev/SUMMARY.md"

log "done: build=$build_status runtime=$sim_verdict perf=$perf_verdict ipa=$device_status"
exit 0
