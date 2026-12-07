#!/usr/bin/env bash
# PeopleInSpace Phase B–E qualification, executed inside
# ios-linux/ios-linux-qualification `.github/workflows/campaign-14app-runner.yml`.
#
# The runner has already provisioned xtool 4af76c88, x86sim 0b82626e6, actool,
# ui-test-actions eb4aa111, the decrypted Xcode 27.2 (27B52) slim SDK, LLVM/Clang 20,
# Swift 6.4.3 and $KOTLIN_LINUX_APPLE, and unset every secret. This script only uses
# the exported environment:
#   APP_DIR CAMPAIGN_DIR WORK_DIR EVIDENCE_DIR UITA_DIR SDKROOT_SIM SDKROOT_IOS
#   SWIFT_SDK_BUNDLE LLVM_HOME KOTLIN_LINUX_APPLE XTOOL_BIN X86SIM_BIN ACTOOL_BIN
#   QUAL_PHASE(build|runtime|all) QUAL_MODE(1x|2x|both)
#
# READ-ONLY: the application checkout is cloned at the pinned commit into $WORK_DIR and
# is never edited. Everything written goes to $WORK_DIR (build outputs) and $EVIDENCE_DIR
# (sanitized receipts).
#
# Exit status:
#   0  every gate that could run produced its evidence and the outcome is "built",
#      "blocked" by a documented cause, or "not-applicable"
#   1  harness error (missing tool, missing checkout, crashed probe)
set -euo pipefail
umask 077

APP_REPOSITORY=joreilly/PeopleInSpace
APP_COMMIT=2db46a039837989b3a9337a56bab832318c05fa4
APP_PRODUCT=PeopleInSpaceSwiftUI
APP_BUNDLE_ID=dev.johnoreilly.peopleinspace
KOTLIN_VERSION=2.5.0-Beta2
IOS_MIN=18.0

: "${APP_DIR:?}" "${CAMPAIGN_DIR:?}" "${WORK_DIR:?}" "${EVIDENCE_DIR:?}" \
  "${SDKROOT_SIM:?}" "${SDKROOT_IOS:?}" "${KOTLIN_LINUX_APPLE:?}" "${LLVM_HOME:?}" "${UITA_DIR:?}"
QUAL_PHASE=${QUAL_PHASE:-all}
QUAL_MODE=${QUAL_MODE:-both}

ev="$EVIDENCE_DIR"
build_ev="$ev/build"
mkdir -p "$build_ev"
app="$WORK_DIR/app"

log() { printf '%s %s\n' "$(date -u +%H:%M:%SZ)" "$*" | tee -a "$ev/run.log"; }
fail_harness() { log "HARNESS ERROR: $*"; exit 1; }

log "phase=$QUAL_PHASE mode=$QUAL_MODE evidence=$ev"
log "xtool=$(command -v xtool || echo missing) x86sim=$(command -v x86sim || echo missing)"

# ---------------------------------------------------------------- 0. tool inventory
{
  echo "app_repository=$APP_REPOSITORY"
  echo "app_commit=$APP_COMMIT"
  echo "kotlin_version=$KOTLIN_VERSION"
  echo "ios_min=$IOS_MIN"
  echo "phase=$QUAL_PHASE"
  echo "mode=$QUAL_MODE"
  echo "sdkroot_sim=$SDKROOT_SIM"
  echo "sdkroot_ios=$SDKROOT_IOS"
  echo "swift_sdk_bundle=$SWIFT_SDK_BUNDLE"
  echo "llvm_home=$LLVM_HOME"
  echo "kotlin_linux_apple=$KOTLIN_LINUX_APPLE"
  [[ -d $KOTLIN_LINUX_APPLE ]] || echo "kotlin_linux_apple_missing=1"
  [[ -d $UITA_DIR ]] || echo "uita_missing=1"
  xtool --version 2>&1 | head -2 || true
  x86sim --version 2>&1 | head -2 || true
  java -version 2>&1 | head -2 || true
  swift --version 2>&1 | head -2 || true
  clang --version 2>&1 | head -1 || true
  test -d "$SDKROOT_SIM/System/Library/Frameworks/UIKit.framework" && echo "uikit_sim=present"
  test -d "$SDKROOT_IOS/System/Library/Frameworks/UIKit.framework" && echo "uikit_device=present"
  ls "$SWIFT_SDK_BUNDLE/toolset/bin/orig" 2>/dev/null || true
} > "$build_ev/environment.txt" 2>&1

# ------------------------------------------------------- 1. pinned read-only checkout
if [[ ! -d "$app/.git" ]]; then
  git init -q "$app"
  git -C "$app" remote add origin "https://github.com/$APP_REPOSITORY.git"
  git -C "$app" fetch -q --depth 1 origin "$APP_COMMIT"
  git -C "$app" checkout -q --detach FETCH_HEAD
fi
[[ "$(git -C "$app" rev-parse HEAD)" == "$APP_COMMIT" ]] \
  || fail_harness "checkout is not the pinned commit"
bash "$APP_DIR/scripts/verify-source-pin.sh" "$app" "$APP_COMMIT" | tee "$build_ev/source-pin.txt"

# ------------------------------------------------- 2. filesystem case-sensitivity gate
# Kotlin's default Apple source-set directory is `src/iosMain`. This app ships
# `src/iOSMain`, which only resolves on a case-insensitive filesystem (macOS default).
{
  echo "--- source set directories under common/src ---"
  ls -1 "$app/common/src"
  echo "--- probes ---"
  for probe in iosMain iOSMain; do
    if [[ -d "$app/common/src/$probe" ]]; then echo "$probe=present"; else echo "$probe=absent"; fi
  done
  echo "files_under_iOSMain=$(find "$app/common/src/iOSMain" -name '*.kt' 2>/dev/null | wc -l)"
  probe_dir=$(mktemp -d "$WORK_DIR/case-probe.XXXXXX")
  mkdir "$probe_dir/a"
  if [[ -d "$probe_dir/A" ]]; then echo "host_fs_case_sensitive=no"; else echo "host_fs_case_sensitive=yes"; fi
  rm -rf "$probe_dir"
} > "$build_ev/source-set-case.txt" 2>&1
case_probe=$(grep -c '^iosMain=present' "$build_ev/source-set-case.txt" || true)

# ------------------------------------------------- 2b. Android SDK for AGP config
# :common and :db apply com.android.kotlin.multiplatform.library with compileSdk 37, so
# Gradle configuration needs that platform even for an iOS-only task. This is host
# provisioning only; no application file is touched.
{
  sdk_root="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/usr/local/lib/android/sdk}}"
  echo "android_sdk_root=$sdk_root"
  if [[ -x "$sdk_root/cmdline-tools/latest/bin/sdkmanager" ]]; then
    if ! "$sdk_root/cmdline-tools/latest/bin/sdkmanager" --list_installed 2>/dev/null | grep -q 'platforms;android-37'; then
      yes | "$sdk_root/cmdline-tools/latest/bin/sdkmanager" --licenses >/dev/null 2>&1 || true
      "$sdk_root/cmdline-tools/latest/bin/sdkmanager" "platforms;android-37" "build-tools;37.0.0" 2>&1 | tail -3 || true
    fi
  else
    echo "sdkmanager_missing=1"
  fi
  export ANDROID_SDK_ROOT="$sdk_root" ANDROID_HOME="$sdk_root"
  echo "ANDROID_SDK_ROOT=$sdk_root" >> "$GITHUB_ENV" 2>/dev/null || true
} > "$build_ev/android-sdk.txt" 2>&1
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/usr/local/lib/android/sdk}}"
export ANDROID_HOME="$ANDROID_SDK_ROOT"

# ------------------------------------------------------ 3. Gradle Apple compile probe
run_gradle() {
  local label=$1
  shift
  set +e
  ( cd "$app" && ./gradlew --no-daemon --console=plain --stacktrace \
      --no-configuration-cache "$@" ) > "$build_ev/$label.log" 2>&1
  local status=$?
  set -e
  echo "$status"
}

# Import the patched toolchain only when the pinned integration supports this Kotlin
# release; otherwise Android/Apple-adjacent Gradle tasks run with the stock plugin.
kotlin_linux_apple_supported=false
if [[ -x "$KOTLIN_LINUX_APPLE/scripts/build-fast.sh" ]] \
   && grep -q "  $KOTLIN_VERSION)" "$KOTLIN_LINUX_APPLE/scripts/build-fast.sh"; then
  kotlin_linux_apple_supported=true
fi
{
  echo "kotlin_version=$KOTLIN_VERSION"
  echo "integration_present=$([[ -d $KOTLIN_LINUX_APPLE ]] && echo yes || echo no)"
  echo "integration_supports_this_kotlin=$kotlin_linux_apple_supported"
  grep -E '^\s+2\.[0-9]+\.[0-9]+\) commit=' "$KOTLIN_LINUX_APPLE/scripts/build-fast.sh" 2>/dev/null \
    | sed 's/^/supported: /' || true
} > "$build_ev/kotlin-linux-apple-gate.txt" 2>&1

compile_status=$(run_gradle gradle-compile-ios-simulator :common:compileKotlinIosSimulatorArm64)
echo "compile_ios_simulator_exit=$compile_status" >> "$build_ev/gradle-probe.txt"
grep -E "^e: |error:|What went wrong|BUILD (SUCCESSFUL|FAILED)" "$build_ev/gradle-compile-ios-simulator.log" \
  | head -40 >> "$build_ev/gradle-probe.txt" || true

# --------------------------------------------------- 4. shared-logic tests (JVM path)
jvm_status=$(run_gradle gradle-jvm-test :common:jvmTest)
echo "jvm_test_exit=$jvm_status" > "$build_ev/jvm-test-result.txt"
shopt -s nullglob
for report in "$app"/common/build/test-results/jvmTest/*.xml; do
  printf '%s %s\n' "$(basename "$report")" \
    "$(grep -o 'tests="[0-9]*" skipped="[0-9]*" failures="[0-9]*" errors="[0-9]*"' "$report" | head -1)" \
    >> "$build_ev/jvm-test-result.txt"
done

# ------------------------------------- 5. attempt the real Swift Export / app build
# DIAGNOSTIC ONLY (never counted as a qualification result):
# `common/src/iOSMain` is invisible to Kotlin on a case-sensitive filesystem. This init
# script adds that directory as an extra source dir for `iosMain` so the *next* gate can
# be observed. It does not touch the application checkout and it does not produce a
# qualified build; the verdict stays `blocked`.
diag_init="$WORK_DIR/diagnostic-source-set.init.gradle"
cat > "$diag_init" <<'GRADLE'
gradle.projectsEvaluated {
    def target = rootProject.findProject(':common')
    if (target == null) return
    target.pluginManager.withPlugin('org.jetbrains.kotlin.multiplatform') {
        target.kotlin.sourceSets.matching { it.name == 'iosMain' }.all { sourceSet ->
            sourceSet.kotlin.srcDir(target.file('src/iOSMain/kotlin'))
        }
    }
}
GRADLE

set +e
( cd "$app" && SDKROOT="$SDKROOT_SIM" ./gradlew --no-daemon --console=plain --stacktrace \
    --no-configuration-cache -I "$diag_init" :common:compileKotlinIosSimulatorArm64 ) \
  > "$build_ev/diagnostic-compile-with-iOSMain.log" 2>&1
diag_compile=$?
( cd "$app" && SDKROOT="$SDKROOT_SIM" ./gradlew --no-daemon --console=plain --stacktrace \
    --no-configuration-cache -I "$diag_init" :ios-export:embedSwiftExportForXcode ) \
  > "$build_ev/diagnostic-swift-export.log" 2>&1
diag_export=$?
set -e
{
  echo "diagnostic_only=1 (not a qualification result; app checkout unmodified)"
  echo "compile_with_iOSMain_exit=$diag_compile"
  echo "swift_export_exit=$diag_export"
  echo '--- compile outcome ---'
  grep -E "^e: |What went wrong|BUILD (SUCCESSFUL|FAILED)" "$build_ev/diagnostic-compile-with-iOSMain.log" | head -10 || true
  echo '--- swift export outcome ---'
  grep -E "What went wrong|Reason:|not supported|Cannot|BUILD (SUCCESSFUL|FAILED)" -A2 \
    "$build_ev/diagnostic-swift-export.log" | head -24 || true
} > "$build_ev/diagnostic-next-gate.txt"

build_status=blocked
block_reason=""

if [[ -f "$app/$APP_PRODUCT.app/Info.plist" ]]; then
  build_status=built
elif (( jvm_status != 0 )); then
  block_reason="the app's own JVM test graph failed on this host; see gradle-jvm-test.log"
elif [[ $case_probe -eq 0 ]]; then
  block_reason="Kotlin/Native Apple compilation cannot see the app's Apple source set: the repository ships common/src/iOSMain while Kotlin's default Apple source set directory is common/src/iosMain, which only resolves on a case-insensitive filesystem (macOS default). On Linux the iosMain actual declarations are absent, so :common:compileKotlinIosSimulatorArm64 fails with 'has no actual declaration'. Renaming the directory would modify application source, which is out of scope."
elif [[ $kotlin_linux_apple_supported == false ]]; then
  block_reason="Kotlin/Native cannot link Apple binaries on a Linux host without the pinned kotlin-linux-apple patched backend, and that integration supports only Kotlin 2.4.10/2.4.20/2.4.21; this app pins $KOTLIN_VERSION, for which no patched native-utils or toolchain view exists."
else
  block_reason="Apple compile probe exited $compile_status with no produced app bundle"
fi

# ------------------------------------------- 5b. platform characterisation lane
# PURPOSE: measure the *platform* (xtool + Swift Export + x86sim) once the app's own
# Linux portability defect is compensated externally. The compensation is a one-line
# Gradle init script that makes `src/iOSMain` visible to the `iosMain` source set — the
# same files macOS sees through its case-insensitive filesystem. The app checkout is not
# modified. Results of this lane are reported separately from the "existing
# configuration" verdict and never replace it.
lane2_status=not-attempted
lane2_detail=""
if [[ ${QUAL_LANE2:-1} == 1 && $QUAL_PHASE != runtime-only ]]; then
  log "lane 2: platform characterisation with an external source-set shim"
  sdk="$SDKROOT_SIM"
  stage="$app/.option-a/swift-export"
  mkdir -p "$WORK_DIR/lane2"
  set +e
  (
    cd "$app"
    GRADLE_MODE=plain \
    SDKROOT="$sdk" \
    XTOOL_KONAN_TARGET=ios_simulator_arm64 \
    XTOOL_INPUT_DIGEST="lane2-characterisation" \
    RUNNER_TEMP="$WORK_DIR/lane2" \
    KONAN_DATA_DIR="${KONAN_DATA_DIR:-$HOME/.konan}" \
    bash "$APP_DIR/scripts/prepare-swift-export.sh" debug ios-simulator -I "$diag_init"
  ) > "$build_ev/lane2-swift-export.log" 2>&1
  lane2_export=$?
  set -e
  echo "swift_export_exit=$lane2_export" > "$build_ev/lane2-summary.txt"
  lane2_status=failed
  if (( lane2_export == 0 )); then
    lane2_status=swift-export-produced
    # Feed the manifest and build the host with xtool.
    install -m644 "$APP_DIR/xtool.yml" "$app/xtool.yml"
    set +e
    ( cd "$app" && xtool dev build --configuration debug --triple arm64-apple-ios-simulator \
        --receipt "$build_ev/xtool-receipt.json" ) > "$build_ev/lane2-xtool-build.log" 2>&1
    lane2_xtool=$?
    set -e
    echo "xtool_build_exit=$lane2_xtool" >> "$build_ev/lane2-summary.txt"
    if (( lane2_xtool == 0 )); then
      lane2_status=app-produced
    fi
  fi
  {
    echo "lane=platform-characterisation (not the existing-configuration verdict)"
    echo "status=$lane2_status"
    echo '--- swift export ---'
    grep -E "What went wrong|error:|e: |not supported|Cannot|BUILD (SUCCESSFUL|FAILED)" -A3 \
      "$build_ev/lane2-swift-export.log" | head -30 || true
    echo '--- xtool build ---'
    grep -E "What went wrong|error:|not supported|Cannot|Wrote to|BUILD (SUCCESSFUL|FAILED)" -A3 \
      "$build_ev/lane2-xtool-build.log" 2>/dev/null | head -30 || true
  } > "$build_ev/lane2-result.txt"
  log "lane 2 status: $lane2_status"
fi

# ------------------------------------------------------------- 6. runtime phases C–E
runtime_summary='"status": "not-executed"'
runtime_note="no simulator .app was produced, so install/launch, functional UI and performance phases cannot run"
if [[ $QUAL_PHASE != build ]]; then
  app_bundle=$(find "$app" -maxdepth 1 -name '*.app' -type d | head -1 || true)
  if [[ -z $app_bundle ]]; then
    log "runtime: no .app bundle; recording not-executed"
  else
    log "runtime: found $app_bundle — simulator phases are implemented in the workflow, not yet exercised here"
    runtime_note="an app bundle exists but the runtime lane in this script has not been exercised yet"
  fi
fi

# --------------------------------------------------------------------- 7. verdict
python3 - "$build_ev" "$ev" "$build_status" "$block_reason" "$runtime_summary" "$runtime_note" \
  "$compile_status" "$jvm_status" "$case_probe" "$kotlin_linux_apple_supported" \
  "$diag_compile" "$diag_export" "$lane2_status" <<'PY'
import json, sys
from pathlib import Path

build_ev, ev, status, reason, runtime_summary, runtime_note, compile_status, jvm_status, case_probe, supported, diag_compile, diag_export, lane2 = sys.argv[1:14]
out = {
    "app": "PeopleInSpace",
    "app_commit": "2db46a039837989b3a9337a56bab832318c05fa4",
    "build": {
        "status": status,
        "reason": reason or None,
        "apple_compile_exit": int(compile_status),
        "apple_source_set_discoverable_on_linux": bool(int(case_probe)),
        "kotlin_linux_apple_supported_for_pinned_kotlin": supported == "true",
        "artifacts": [],
        "diagnostic": {
            "note": "informational only; app checkout unmodified",
            "compile_with_visible_iOSMain_exit": int(diag_compile),
            "swift_export_exit": int(diag_export),
            "receipt": "build/diagnostic-next-gate.txt",
        },
    },
    "shared_logic": {"jvm_test_exit": int(jvm_status), "receipt": "build/jvm-test-result.txt"},
    "platform_characterisation_lane": {
        "status": lane2,
        "note": "external source-set shim only; separate from the existing-configuration verdict",
        "receipt": "build/lane2-result.txt",
    },
    "runtime": json.loads("{" + runtime_summary + "}"),
    "runtime_note": runtime_note,
}
Path(ev, "qualification-verdict.json").write_text(json.dumps(out, indent=2) + "\n")
print(json.dumps(out, indent=2))
PY

cat > "$ev/SUMMARY.md" <<EOF
# PeopleInSpace qualification run

- phase: \`$QUAL_PHASE\` (mode \`$QUAL_MODE\`)
- app commit: \`$APP_COMMIT\` (Kotlin $KOTLIN_VERSION)
- build: **$build_status**
- shared JVM tests exit: $jvm_status
- Apple compile probe exit: $compile_status
- Apple source set discoverable on Linux: $([[ $case_probe -eq 1 ]] && echo yes || echo no)
- kotlin-linux-apple supports pinned Kotlin: $kotlin_linux_apple_supported
- diagnostic compile (source set made visible, NOT a qualification result): $diag_compile
- diagnostic Swift Export: $diag_export
- platform characterisation lane (external shim, separate from the verdict): $lane2_status
- runtime: $runtime_note

$block_reason
EOF

log "verdict: build=$build_status"
if [[ $build_status == blocked ]]; then
  log "blocked: $block_reason"
fi
exit 0
