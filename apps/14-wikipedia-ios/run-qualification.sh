#!/usr/bin/env bash
# Executed by ios-linux/ios-linux-qualification `campaign-14app-runner.yml`.
#
# Contract (exported by the runner before this script is invoked):
#   APP_DIR, CAMPAIGN_DIR, EVIDENCE_DIR, WORK_DIR, UITA_DIR,
#   SDKROOT_SIM, SDKROOT_IOS, SWIFT_SDK_BUNDLE, XCODE_APP_DIR, LLVM_HOME,
#   QUAL_PHASE (build|runtime|all), QUAL_MODE (1x|2x|both)
#   PATH already contains pinned xtool / x86sim / actool wrappers.
#
# Everything here is read-only with respect to the application: the pinned
# checkout is cloned into WORK_DIR and never edited. Evidence goes to
# EVIDENCE_DIR only.
set -uo pipefail

APP_REPO="https://github.com/wikimedia/wikipedia-ios.git"
APP_SHA="b64bc6201c60bef3b4687aaae47d3f77185a5be1"
HARNESS_BUNDLE_ID="org.wikimedia.qualification.wikipedia14"

: "${APP_DIR:?}" "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${UITA_DIR:?}"
QUAL_PHASE=${QUAL_PHASE:-build}
QUAL_MODE=${QUAL_MODE:-both}

mkdir -p "$EVIDENCE_DIR" "$WORK_DIR"
export PYTHONDONTWRITEBYTECODE=1

log() { printf '\n===== %s =====\n' "$*"; }
record() { printf '%s\n' "$*" >> "$EVIDENCE_DIR/status.txt"; }
# run_capped <name> <timeout-seconds> <command...>
run_capped() {
  local name=$1 cap=$2; shift 2
  local start end rc
  start=$(date +%s)
  timeout --signal=TERM --kill-after=60 "$cap" "$@" > "$EVIDENCE_DIR/$name.log" 2>&1
  rc=$?
  end=$(date +%s)
  record "$name exit=$rc seconds=$((end - start))"
  printf '[%s] exit=%s seconds=%s\n' "$name" "$rc" "$((end - start))"
  tail -15 "$EVIDENCE_DIR/$name.log" 2>/dev/null || true
  return 0
}

# ---------------------------------------------------------------------------
# 0. Record the provisioned platform identity (versions only, no SDK bytes)
# ---------------------------------------------------------------------------
log "platform identity"
{
  echo "swift=$(swift --version 2>&1 | head -1)"
  echo "xtool=$(xtool --version 2>&1 | head -1)"
  echo "x86sim=$(x86sim --version 2>&1 | head -1 || true)"
  echo "clang=$(clang --version 2>&1 | head -1)"
  echo "sdkroot_sim=${SDKROOT_SIM:-unset}"
  echo "sdkroot_ios=${SDKROOT_IOS:-unset}"
  echo "swift_sdk_bundle=${SWIFT_SDK_BUNDLE:-unset}"
  if [[ -n "${SWIFT_SDK_BUNDLE:-}" && -f "$SWIFT_SDK_BUNDLE/swift-sdk.json" ]]; then
    jq -r '.targetTriples | keys[] | "triple=" + .' "$SWIFT_SDK_BUNDLE/swift-sdk.json"
  fi
  echo "--- host tools on PATH ---"
  for tool in ibtool actool momc swiftc clang ld64.lld dsymutil; do
    printf '%s=%s\n' "$tool" "$(command -v "$tool" 2>/dev/null || echo absent)"
  done
  echo "--- Swift SDK toolset/bin ---"
  ls -la "${SWIFT_SDK_BUNDLE:-/nonexistent}/toolset/bin" 2>/dev/null | head -40 || true
  echo "--- ACTOOL_BIN / X86SIM_BIN ---"
  printf 'ACTOOL_BIN=%s\nX86SIM_BIN=%s\n' "${ACTOOL_BIN:-unset}" "${X86SIM_BIN:-unset}"
} > "$EVIDENCE_DIR/platform-identity.txt" 2>&1
cat "$EVIDENCE_DIR/platform-identity.txt"

# ---------------------------------------------------------------------------
# 1. Pinned application checkout (read-only)
# ---------------------------------------------------------------------------
log "pinned checkout $APP_SHA"
if [[ ! -d "$WORK_DIR/app-src/.git" ]]; then
  git init -q "$WORK_DIR/app-src"
  git -C "$WORK_DIR/app-src" remote add origin "$APP_REPO"
  git -C "$WORK_DIR/app-src" -c protocol.version=2 fetch -q --depth 1 origin "$APP_SHA"
  git -C "$WORK_DIR/app-src" checkout -q --detach FETCH_HEAD
fi
if [[ "$(git -C "$WORK_DIR/app-src" rev-parse HEAD)" != "$APP_SHA" ]]; then
  log "pinned SHA mismatch"; record "app_sha_mismatch=1"; exit 1
fi
git -C "$WORK_DIR/app-src" status --porcelain > "$EVIDENCE_DIR/app-clean.txt"
record "app_sha=$APP_SHA"
record "app_clean_bytes=$(wc -c < "$EVIDENCE_DIR/app-clean.txt")"
python3 "$CAMPAIGN_DIR/apps/14-wikipedia-ios/audit/inventory.py" \
  "$WORK_DIR/app-src" "$EVIDENCE_DIR/inventory.json" > "$EVIDENCE_DIR/inventory-stdout.txt" 2>&1 || true

# ---------------------------------------------------------------------------
# 2. External harness package (the app's four real Swift packages)
# ---------------------------------------------------------------------------
log "prepare harness package"
rm -rf "$WORK_DIR/harness" "$WORK_DIR/harness-loc"
cp -R "$APP_DIR/manifest" "$WORK_DIR/harness"
cp -R "$APP_DIR/manifest-localizations" "$WORK_DIR/harness-loc"
sed -i 's#\.\./\.\./\.\./app-src/#../app-src/#g' "$WORK_DIR/harness/Package.swift"
sed -i 's#\.\./\.\./\.\./app-src/#../app-src/#g' "$WORK_DIR/harness-loc/Package.swift"
grep -n 'app-src' "$WORK_DIR/harness/Package.swift" | tee "$EVIDENCE_DIR/harness-package-paths.txt"
( cd "$WORK_DIR/harness" && swift package --disable-sandbox resolve ) \
  > "$EVIDENCE_DIR/swiftpm-resolve.log" 2>&1 || true

# ---------------------------------------------------------------------------
# 3. Build phases
# ---------------------------------------------------------------------------
build_harness_debug() {
  log "harness Debug (arm64 simulator)"
  run_capped harness-debug 2700 bash -c \
    "cd '$WORK_DIR/harness' && xtool dev build --configuration debug \
      --triple arm64-apple-ios-simulator --receipt '$EVIDENCE_DIR/receipt-debug.json'"
  find "$WORK_DIR/harness" -maxdepth 3 -name '*.app' -type d | tee "$EVIDENCE_DIR/harness-app-paths.txt"
}

build_harness_loc() {
  log "localization-only harness Debug (arm64 simulator)"
  run_capped harness-loc-debug 1800 bash -c \
    "cd '$WORK_DIR/harness-loc' && xtool dev build --configuration debug \
      --triple arm64-apple-ios-simulator --receipt '$EVIDENCE_DIR/receipt-loc-debug.json'"
  find "$WORK_DIR/harness-loc" -maxdepth 3 -name '*.app' -type d | tee "$EVIDENCE_DIR/harness-loc-app-paths.txt"
}

build_harness_release() {
  log "harness Release (arm64 simulator)"
  run_capped harness-release-sim 2400 bash -c \
    "cd '$WORK_DIR/harness' && xtool dev build --configuration release \
      --triple arm64-apple-ios-simulator --receipt '$EVIDENCE_DIR/receipt-release-sim.json'"
}

build_device_ipa() {
  log "harness Release device .ipa"
  run_capped harness-device-ipa 2400 bash -c \
    "cd '$WORK_DIR/harness' && xtool dev build --configuration release \
      --triple arm64-apple-ios --ipa --receipt '$EVIDENCE_DIR/receipt-release-device.json'"
  find "$WORK_DIR/harness" -maxdepth 3 \( -name '*.ipa' -o -name '*.dSYM' -o -name '*.app' \) \
    | tee "$EVIDENCE_DIR/device-artifacts.txt"
}

# Empirically probe the real app target through an external Option-A manifest.
probe_app_host_manifest() {
  log "external app manifest probe"
  mkdir -p "$WORK_DIR/host-probe"
  python3 "$CAMPAIGN_DIR/apps/14-wikipedia-ios/audit/generate_host_manifest.py" \
    "$WORK_DIR/app-src" "$WORK_DIR/host-probe/xtool.yml" --manifest-root "$WORK_DIR/host-probe" \
    > "$EVIDENCE_DIR/host-manifest-generation.log" 2>&1 || true
  cp "$WORK_DIR/host-probe/xtool.yml" "$EVIDENCE_DIR/host-manifest.yml" 2>/dev/null || true
  run_capped host-manifest-build 1200 \
    bash -c "cd '$WORK_DIR/host-probe' && xtool dev build --configuration debug --triple arm64-apple-ios-simulator"
}

if [[ "$QUAL_PHASE" == "build" || "$QUAL_PHASE" == "all" ]]; then
  build_harness_debug
  build_harness_loc
  build_harness_release
  build_device_ipa
  probe_app_host_manifest
  if [[ "${RUN_SWB_PROBE:-1}" == "1" ]]; then
    log "SwiftPM resource-pipeline probes"
    run_capped swb-resource-probe 2700 bash \
      "$CAMPAIGN_DIR/apps/14-wikipedia-ios/audit/swb-resource-probe.sh" \
      "$WORK_DIR/swb-probes" "$EVIDENCE_DIR"
  fi
elif [[ "$QUAL_PHASE" == "runtime" ]]; then
  # Runtime needs one working simulator slice.
  build_harness_debug
  build_harness_loc
fi

HARNESS_APP=$(find "$WORK_DIR/harness" -maxdepth 3 -name '*.app' -type d | head -1 || true)
HARNESS_BUNDLE_ID="org.wikimedia.qualification.wikipedia14"
if [[ -z "$HARNESS_APP" ]]; then
  HARNESS_APP=$(find "$WORK_DIR/harness-loc" -maxdepth 3 -name '*.app' -type d | head -1 || true)
  HARNESS_BUNDLE_ID="org.wikimedia.qualification.wikipedia14.loc"
fi
record "harness_app=${HARNESS_APP:-none}"
record "harness_bundle=${HARNESS_BUNDLE_ID}"

if [[ -z "$HARNESS_APP" || ! -d "$HARNESS_APP" ]]; then
  log "no .app produced; runtime phases skipped"
  record "runtime=skipped_no_app"
  {
    echo '## Wikipedia 14 — build phase'
    echo ''
    grep -E '^(app_sha|app_clean_bytes|harness_app)=' "$EVIDENCE_DIR/status.txt" || true
    echo ''
    echo '```'
    cat "$EVIDENCE_DIR/status.txt"
    echo '```'
  } > "$EVIDENCE_DIR/summary.md"
  exit 0
fi

if [[ "$QUAL_PHASE" == "build" ]]; then
  log "phase=build complete; runtime not requested"
  {
    echo '## Wikipedia 14 — build phase'
    echo ''
    echo '```'
    cat "$EVIDENCE_DIR/status.txt"
    echo '```'
  } > "$EVIDENCE_DIR/summary.md"
  exit 0
fi

# ---------------------------------------------------------------------------
# 4. Runtime: x86sim pool, harness install, SPM tests, UITA session
# ---------------------------------------------------------------------------
log "x86sim runtime"
# Reuse the runner's own pinned installation instead of re-installing: it lives
# next to the x86sim wrapper it exported as X86SIM_BIN.
export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$RUNNER_TEMP/baseline-tools/simulator}"
export X86SIM_CI_FIDELITY=fast
if [[ "$QUAL_MODE" == "2x" ]]; then export X86SIM_CI_FIDELITY=high; fi
# Share the runtime/cache location with the runner's optional prefetch
# (scripts/qualification/x86sim-fetch-runtime.sh uses x86Sim's own defaults).
export X86SIM_NO_AUTO_AOT=1
record "x86sim_data=${X86SIM_DATA:-$HOME/.local/share/x86sim}"
df -h / "$HOME" 2>/dev/null | tee -a "$EVIDENCE_DIR/disk.txt" || true

X86SIM_CI="$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh"
# x86Sim needs Apple's SimulatorHID / CoreSimulatorBridge (and the xctest agents)
# from the Xcode archive before any device can boot. The runner decrypts the
# Xcode.app but does not run this step, so do it here when the tree exists.
if [[ -d "${XCODE_APP_DIR:-/nonexistent}" ]]; then
  run_capped x86sim-setup-sim-parts 1200 \
    bash -c "x86sim dev setup sdk --xip '$XCODE_APP_DIR'"
fi
record "x86sim_ci_dir=$X86SIM_CI_DIR"
test -x "$X86SIM_CI_DIR/bin/x86sim" && record "x86sim_ci_bin=ok" || record "x86sim_ci_bin=missing"
run_capped x86sim-prepare 3600 bash "$X86SIM_CI" prepare
run_capped x86sim-boot 1200 bash "$X86SIM_CI" boot 1

PHONE=""
if [[ -n "${GITHUB_OUTPUT:-}" && -f "$GITHUB_OUTPUT" ]]; then
  PHONE=$(awk -F= '/^device=/{print $2}' "$GITHUB_OUTPUT" | tail -1)
fi
if [[ -z "$PHONE" ]]; then
  PHONE=$(grep -vE '^(x86sim-ci:|::|\[)' "$EVIDENCE_DIR/x86sim-boot.log" 2>/dev/null | grep -E '^[A-Za-z0-9._-]+$' | tail -1)
fi
record "phone=${PHONE:-none}"
if [[ -z "$PHONE" ]]; then
  log "no device booted"
  record "runtime=skipped_no_device"
  exit 0
fi

X86SIM_BIN=$(command -v x86sim)
record "x86sim_bin=$X86SIM_BIN"

start=$(date +%s)
run_capped x86sim-install-app 600 "$X86SIM_BIN" install "$PHONE" "$HARNESS_APP"
run_capped x86sim-launch-app 300 "$X86SIM_BIN" launch "$PHONE" "$HARNESS_BUNDLE_ID" -WMFQualificationHarness 1
record "install_launch_seconds=$(( $(date +%s) - start ))"

run_capped xctest-wmfdata 1500 "$X86SIM_BIN" test "$PHONE" --spm "$WORK_DIR/app-src/WMFData" \
  --junit "$EVIDENCE_DIR/junit-wmfdata.xml"
run_capped xctest-wmflocalizations 1200 "$X86SIM_BIN" test "$PHONE" --spm "$WORK_DIR/app-src/WMFLocalizations" \
  --junit "$EVIDENCE_DIR/junit-wmflocalizations.xml"

# --- ui-test-actions session, driven by the committed scenario script --------
session_env() {
  export UI_TEST_TARGET=ios
  export UI_TEST_IOS_BACKEND=x86sim
  export UI_TEST_IOS_X86SIM="$X86SIM_BIN"
  export UI_TEST_DEVICE="$PHONE"
  export UI_TEST_TOKEN_SHA256="$1"
  export UI_TEST_DURATION=25
  export UI_TEST_STARTUP_TIMEOUT=300
  export UI_TEST_APP_IDS="$HARNESS_BUNDLE_ID"
  export UI_TEST_APP_INSTALLS="{\"$HARNESS_BUNDLE_ID\":\"$HARNESS_APP\"}"
  export UI_TEST_LAUNCH="$X86SIM_BIN install '$PHONE' '$HARNESS_APP' && $X86SIM_BIN launch '$PHONE' '$HARNESS_BUNDLE_ID'"
  export UI_TEST_READY="$X86SIM_BIN launch '$PHONE' '$HARNESS_BUNDLE_ID'"
  export UI_TEST_TRANSPORT=local
  export UI_TEST_DISPLAY_SIZE=1280x800
  export UI_TEST_ANDROID_IME=0
  export UI_TEST_ANDROID_A11Y_DAEMON=0
  export UI_TEST_IOS_XCTEST_IN_TUNNEL=never
  export UI_TEST_DEVICE_ISOLATION=0
  export UI_TEST_FILE_EXCHANGE=0
  export UI_TEST_DISMISS_HOST_NETWORK_PROMPT=0
  export UI_TEST_WEBDRIVER_CAPS='{}'
  export UI_TEST_DESKTOP_APPS='{}'
  export UI_TEST_APP_ENVIRONMENT='{}'
  export GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-$EVIDENCE_DIR/step-summary.md}"
}

run_uita_phase() {
  local phase=$1
  local token_file="$WORK_DIR/uit-token-$phase"
  umask 077
  # no trailing newline: the digest must cover exactly the bytes the client sends
  printf '%s' "$(openssl rand -hex 32)" > "$token_file"
  local digest
  digest=$(openssl dgst -sha256 -hex < "$token_file" | awk '{print $NF}')

  session_env "$digest"
  log "ui-test-actions session start ($phase)"
  if ! python3 "$UITA_DIR/lifecycle.py" start > "$EVIDENCE_DIR/uita-$phase-start.log" 2>&1; then
    record "uita_start_$phase=failed"
    tail -20 "$EVIDENCE_DIR/uita-$phase-start.log" >&2 || true
    return 1
  fi
  local connection
  connection=$(find "$RUNNER_TEMP" -maxdepth 2 -name connection.json -newer "$token_file" 2>/dev/null | tail -1)
  if [[ -z "$connection" ]]; then
    record "uita_session_$phase=no_connection"
    return 1
  fi
  record "uita_session_$phase=$connection"
  mkdir -p "$EVIDENCE_DIR/uita"

  set +e
  python3 "$APP_DIR/uitest/qualify_wikipedia.py" \
    --agent "$UITA_DIR/agent.py" \
    --connection "$connection" \
    --token-file "$token_file" \
    --bundle-id "$HARNESS_BUNDLE_ID" \
    --phase "$phase" \
    --release \
    --out "$EVIDENCE_DIR/uita" > "$EVIDENCE_DIR/uita-$phase-driver.log" 2>&1
  local rc=$?
  set -e
  record "uita_driver_$phase=$rc"
  tail -20 "$EVIDENCE_DIR/uita-$phase-driver.log" || true

  # Stop the session even if the driver failed.
  local work
  work=$(dirname "$connection")
  touch "$work/stop" 2>/dev/null || true
  sleep 2
  pkill -f "session.py $work" 2>/dev/null || true
  return 0
}

UITA_PHASE=harness
if [[ "$HARNESS_BUNDLE_ID" == *.loc ]]; then UITA_PHASE=harness-loc; fi
run_uita_phase "$UITA_PHASE"
if [[ "$QUAL_MODE" == "both" || "$QUAL_MODE" == "2x" ]]; then
  export X86SIM_CI_FIDELITY=high
  run_uita_phase rtl
fi

log "collect device captures"
run_capped x86sim-collect 600 bash "$X86SIM_CI" collect "$EVIDENCE_DIR/capture"
bash "$X86SIM_CI" down --delete > "$EVIDENCE_DIR/x86sim-down.log" 2>&1 || true

record "runtime=complete"
{
  echo '## Wikipedia 14 — build + runtime'
  echo ''
  echo '```'
  cat "$EVIDENCE_DIR/status.txt"
  echo '```'
  for report in "$EVIDENCE_DIR"/uita/report-*.md; do
    [[ -f "$report" ]] && cat "$report"
  done
} > "$EVIDENCE_DIR/summary.md"

exit 0
