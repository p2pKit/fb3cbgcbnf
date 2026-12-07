#!/usr/bin/env bash
# One-run verification of ios-linux/xtool#22 (Swift Build resource-tool shims),
# #27 status, and the fixed ui-test-actions driver, against Wikipedia's real
# packages and the 5-package minimal matrix.
#
# Produces, in EVIDENCE_DIR:
#   swb-resource-probe.txt      plain/strings/assets/xib/coredata results
#   build-full-harness.log      WMFComponents + WMFData + WMFLocalizations build
#   uita/report-harness.md      ui-test-actions assertions incl. Core Data & assets
set -uo pipefail

APP_REPO="https://github.com/wikimedia/wikipedia-ios.git"
APP_SHA="b64bc6201c60bef3b4687aaae47d3f77185a5be1"
BUNDLE_ID="org.wikimedia.qualification.wikipedia14"

: "${APP_DIR:?}" "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${UITA_DIR:?}"
mkdir -p "$EVIDENCE_DIR" "$WORK_DIR"

log() { printf '\n===== %s =====\n' "$*"; }
record() { printf '%s\n' "$*" >> "$EVIDENCE_DIR/status.txt"; }
run_capped() {
  local name=$1 cap=$2; shift 2
  local start end rc
  start=$(date +%s)
  timeout --signal=TERM --kill-after=60 "$cap" "$@" > "$EVIDENCE_DIR/$name.log" 2>&1
  rc=$?
  end=$(date +%s)
  record "$name exit=$rc seconds=$((end - start))"
  printf '[%s] exit=%s seconds=%s\n' "$name" "$rc" "$((end - start))"
  return 0
}

# ---------------------------------------------------------------------------
# 0. Identity + shim inventory (the direct #22 subject)
# ---------------------------------------------------------------------------
log "toolchain identity and resource-tool shims"
{
  echo "swift=$(swift --version 2>&1 | head -1)"
  echo "xtool=$(xtool --version 2>&1 | head -1)"
  echo "sdk_bundle=${SWIFT_SDK_BUNDLE:-unset}"
  if [[ -n "${SWIFT_SDK_BUNDLE:-}" ]]; then
    for platform in iPhoneSimulator iPhoneOS; do
      dir="$SWIFT_SDK_BUNDLE/Developer/Platforms/$platform.platform/Developer/usr/bin"
      echo "--- $platform: $dir"
      ls -l "$dir" 2>/dev/null || echo "(absent)"
    done
    echo "--- toolset/bin"
    ls -l "$SWIFT_SDK_BUNDLE/toolset/bin" 2>/dev/null || true
  fi
  echo "--- PATH tools"
  for tool in actool ibtool momc xcstringstool swiftc clang; do
    printf '%s=%s\n' "$tool" "$(command -v "$tool" 2>/dev/null || echo absent)"
  done
} > "$EVIDENCE_DIR/toolchain-shims.txt" 2>&1
cat "$EVIDENCE_DIR/toolchain-shims.txt"

# ---------------------------------------------------------------------------
# 1. Pinned checkout
# ---------------------------------------------------------------------------
log "pinned checkout $APP_SHA"
if [[ ! -d "$WORK_DIR/app-src/.git" ]]; then
  git init -q "$WORK_DIR/app-src"
  git -C "$WORK_DIR/app-src" remote add origin "$APP_REPO"
  git -C "$WORK_DIR/app-src" -c protocol.version=2 fetch -q --depth 1 origin "$APP_SHA"
  git -C "$WORK_DIR/app-src" checkout -q --detach FETCH_HEAD
fi
if [[ "$(git -C "$WORK_DIR/app-src" rev-parse HEAD)" != "$APP_SHA" ]]; then
  record "app_sha_mismatch=1"; exit 1
fi
record "app_sha=$APP_SHA"

# ---------------------------------------------------------------------------
# 2. #22 minimal matrix (no application code involved)
# ---------------------------------------------------------------------------
log "5-package resource probe"
run_capped swb-resource-probe 2400 bash \
  "$CAMPAIGN_DIR/apps/14-wikipedia-ios/audit/swb-resource-probe.sh" \
  "$WORK_DIR/swb-probes" "$EVIDENCE_DIR"
cat "$EVIDENCE_DIR/swb-resource-probe.txt" 2>/dev/null | head -40

# ---------------------------------------------------------------------------
# 3. #22 against the application's real packages
# ---------------------------------------------------------------------------
log "full harness (WMFComponents + WMFData + WMFLocalizations)"
rm -rf "$WORK_DIR/harness"
cp -R "$APP_DIR/manifest" "$WORK_DIR/harness"
sed -i 's#\.\./\.\./\.\./app-src/#../app-src/#g' "$WORK_DIR/harness/Package.swift"
run_capped harness-full 3000 bash -c \
  "cd '$WORK_DIR/harness' && xtool dev build --configuration debug \
    --triple arm64-apple-ios-simulator --receipt '$EVIDENCE_DIR/receipt-harness.json'"
APP_PATH=$(find "$WORK_DIR/harness" -maxdepth 3 -name '*.app' -type d | head -1 || true)
record "full_harness_app=${APP_PATH:-none}"
if [[ -n "$APP_PATH" ]]; then
  find "$APP_PATH" -maxdepth 2 \( -name 'Assets.car' -o -name '*.momd' -o -name '*.bundle' \) \
    | tee "$EVIDENCE_DIR/harness-bundle-contents.txt"
fi

# Fall back to the localization harness only if the full one did not build.
if [[ -z "$APP_PATH" ]]; then
  log "localization-only harness fallback"
  rm -rf "$WORK_DIR/harness-loc"
  cp -R "$APP_DIR/manifest-localizations" "$WORK_DIR/harness-loc"
  sed -i 's#\.\./\.\./\.\./app-src/#../app-src/#g' "$WORK_DIR/harness-loc/Package.swift"
  run_capped harness-loc 1800 bash -c \
    "cd '$WORK_DIR/harness-loc' && xtool dev build --configuration debug --triple arm64-apple-ios-simulator"
  APP_PATH=$(find "$WORK_DIR/harness-loc" -maxdepth 3 -name '*.app' -type d | head -1 || true)
  BUNDLE_ID="org.wikimedia.qualification.wikipedia14.loc"
  record "loc_harness_app=${APP_PATH:-none}"
fi
[[ -n "$APP_PATH" ]] || exit 0

if [[ "$QUAL_PHASE" == "build" ]]; then
  log "phase=build: skipping device/runtime"
  record "verify=build_only"
  {
    echo '## Wikipedia 14 — #22 verification (build only)'
    echo '```'; cat "$EVIDENCE_DIR/status.txt"; echo '```'
    echo; echo '### 5-package matrix'; echo '```'
    cat "$EVIDENCE_DIR/swb-resource-probe.txt" 2>/dev/null; echo '```'
  } > "$EVIDENCE_DIR/summary.md"
  exit 0
fi

# ---------------------------------------------------------------------------
# 4. Runtime: device, install, launch, UITA assertions
# ---------------------------------------------------------------------------
log "device"
export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$RUNNER_TEMP/baseline-tools/simulator}"
export X86SIM_CI_FIDELITY=fast
export X86SIM_NO_AUTO_AOT="${X86SIM_NO_AUTO_AOT:-1}"
X86SIM_CI="$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh"
PHONE=""
run_capped x86sim-prepare 1200 bash "$X86SIM_CI" prepare
if [[ -f "$EVIDENCE_DIR/x86sim-prepare.log" ]] && \
   ! grep -qE "did not reach its home screen" "$EVIDENCE_DIR/x86sim-prepare.log"; then
  run_capped x86sim-boot 900 bash "$X86SIM_CI" boot 1
  PHONE=$(awk -F= '/^device=/{print $2}' "$GITHUB_OUTPUT" 2>/dev/null | tail -1)
fi
if [[ -z "$PHONE" ]]; then
  name="ci-wikipedia-$$"
  run_capped device-create 300 x86sim device create --model "iPhone 17 Pro" "$name"
  run_capped device-fidelity 120 x86sim fidelity "$name" fast
  run_capped device-start 600 x86sim start "$name" --wait 120
  run_capped device-wait-home 1200 x86sim --phone "$name" wait home 900
  if [[ -f "$EVIDENCE_DIR/device-wait-home.log" ]] && \
     ! grep -qiE "not reach|error|fail" "$EVIDENCE_DIR/device-wait-home.log"; then
    PHONE="$name"
  fi
fi
record "phone=${PHONE:-none}"
[[ -n "$PHONE" ]] || exit 0

X86SIM_BIN=$(command -v x86sim)
run_capped install-harness 600 "$X86SIM_BIN" install "$PHONE" "$APP_PATH"
run_capped launch-harness 300 "$X86SIM_BIN" launch "$PHONE" "$BUNDLE_ID"

token_file="$WORK_DIR/uit-token"
umask 077
printf '%s' "$(openssl rand -hex 32)" > "$token_file"
digest=$(openssl dgst -sha256 -hex < "$token_file" | awk '{print $NF}')
export UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$X86SIM_BIN"
export UI_TEST_DEVICE="$PHONE" UI_TEST_TOKEN_SHA256="$digest"
export UI_TEST_DURATION=20 UI_TEST_STARTUP_TIMEOUT=300
export UI_TEST_APP_IDS="$BUNDLE_ID"
export UI_TEST_APP_INSTALLS="{\"$BUNDLE_ID\":\"$APP_PATH\"}"
export UI_TEST_LAUNCH="$X86SIM_BIN install '$PHONE' '$APP_PATH' && $X86SIM_BIN launch '$PHONE' '$BUNDLE_ID'"
export UI_TEST_READY="$X86SIM_BIN launch '$PHONE' '$BUNDLE_ID'"
export UI_TEST_TRANSPORT=local UI_TEST_DISPLAY_SIZE=1280x800
export UI_TEST_ANDROID_IME=0 UI_TEST_ANDROID_A11Y_DAEMON=0
export UI_TEST_IOS_XCTEST_IN_TUNNEL=never UI_TEST_DEVICE_ISOLATION=0
export UI_TEST_FILE_EXCHANGE=0 UI_TEST_DISMISS_HOST_NETWORK_PROMPT=0
export UI_TEST_WEBDRIVER_CAPS='{}' UI_TEST_DESKTOP_APPS='{}' UI_TEST_APP_ENVIRONMENT='{}'
export GITHUB_STEP_SUMMARY="${GITHUB_STEP_SUMMARY:-$EVIDENCE_DIR/step-summary.md}"

if python3 "$UITA_DIR/lifecycle.py" start > "$EVIDENCE_DIR/uita-start.log" 2>&1; then
  connection=$(find "$RUNNER_TEMP" -maxdepth 2 -name connection.json -newer "$token_file" | tail -1)
  record "uita_session=${connection:-none}"
  if [[ -n "$connection" ]]; then
    mkdir -p "$EVIDENCE_DIR/uita"
    phase=harness
    [[ "$BUNDLE_ID" == *.loc ]] && phase=harness-loc
    python3 "$APP_DIR/uitest/qualify_wikipedia.py" \
      --agent "$UITA_DIR/agent.py" --connection "$connection" --token-file "$token_file" \
      --bundle-id "$BUNDLE_ID" --phase "$phase" --release \
      --out "$EVIDENCE_DIR/uita" > "$EVIDENCE_DIR/uita-driver.log" 2>&1
    record "uita_driver=$?"
    tail -25 "$EVIDENCE_DIR/uita-driver.log" || true
    work=$(dirname "$connection"); touch "$work/stop" 2>/dev/null || true
    sleep 2; pkill -f "session.py $work" 2>/dev/null || true
  fi
else
  record "uita_start=failed"; tail -15 "$EVIDENCE_DIR/uita-start.log" || true
fi

run_capped x86sim-collect 900 bash "$X86SIM_CI" collect "$EVIDENCE_DIR/capture"
bash "$X86SIM_CI" down --delete > "$EVIDENCE_DIR/x86sim-down.log" 2>&1 || true
record "verify=complete"
{
  echo '## Wikipedia 14 — #22 / #27 verification'
  echo '```'; cat "$EVIDENCE_DIR/status.txt"; echo '```'
  echo; echo '### 5-package matrix'; echo '```'
  cat "$EVIDENCE_DIR/swb-resource-probe.txt" 2>/dev/null; echo '```'
  for report in "$EVIDENCE_DIR"/uita/report-*.md; do [[ -f "$report" ]] && cat "$report"; done
} > "$EVIDENCE_DIR/summary.md"
exit 0
