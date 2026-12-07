#!/usr/bin/env bash
# Runtime-focused probe: bring an x86sim device up with Apple's simulator parts
# extracted from the campaign's Xcode.app, then install/launch the
# localization-only harness (application-owned code) and drive ui-test-actions.
set -uo pipefail

APP_REPO="https://github.com/wikimedia/wikipedia-ios.git"
APP_SHA="b64bc6201c60bef3b4687aaae47d3f77185a5be1"
BUNDLE_ID="org.wikimedia.qualification.wikipedia14.loc"

: "${APP_DIR:?}" "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${UITA_DIR:?}"
QUAL_MODE=${QUAL_MODE:-1x}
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
  tail -10 "$EVIDENCE_DIR/$name.log" 2>/dev/null || true
  return 0
}

log "pinned checkout"
if [[ ! -d "$WORK_DIR/app-src/.git" ]]; then
  git init -q "$WORK_DIR/app-src"
  git -C "$WORK_DIR/app-src" remote add origin "$APP_REPO"
  git -C "$WORK_DIR/app-src" -c protocol.version=2 fetch -q --depth 1 origin "$APP_SHA"
  git -C "$WORK_DIR/app-src" checkout -q --detach FETCH_HEAD
fi
record "app_sha=$(git -C "$WORK_DIR/app-src" rev-parse HEAD)"

log "build localization-only harness"
rm -rf "$WORK_DIR/harness-loc"
cp -R "$APP_DIR/manifest-localizations" "$WORK_DIR/harness-loc"
sed -i 's#\.\./\.\./\.\./app-src/#../app-src/#g' "$WORK_DIR/harness-loc/Package.swift"
run_capped harness-loc 1800 bash -c \
  "cd '$WORK_DIR/harness-loc' && xtool dev build --configuration debug --triple arm64-apple-ios-simulator"
APP_PATH=$(find "$WORK_DIR/harness-loc" -maxdepth 3 -name '*.app' -type d | head -1 || true)
record "app_path=${APP_PATH:-none}"
[[ -n "$APP_PATH" ]] || exit 0

log "Apple simulator parts"
if [[ -d "${XCODE_APP_DIR:-/nonexistent}" ]] \
   && [[ -f "$XCODE_APP_DIR/Contents/Resources/Packages/XcodeSystemResources.pkg" ]]; then
  run_capped xcrt-setup 900 x86sim ctl xcrt setup --xip "$XCODE_APP_DIR"
else
  record "xcrt_setup=skipped (no XcodeSystemResources.pkg; the runner preinstalls the parts)"
fi
run_capped xcrt-check 60 bash -c "x86sim ctl xcrt check --json || true"

log "x86sim prepare + boot"
export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$RUNNER_TEMP/baseline-tools/simulator}"
export X86SIM_CI_FIDELITY=fast
[[ "$QUAL_MODE" == "2x" ]] && export X86SIM_CI_FIDELITY=high
export X86SIM_NO_AUTO_AOT=1
X86SIM_CI="$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh"
run_capped x86sim-prepare 3600 bash "$X86SIM_CI" prepare
PHONE=""
if [[ -f "$EVIDENCE_DIR/x86sim-prepare.log" ]] \
   && ! grep -q "did not reach its home screen" "$EVIDENCE_DIR/x86sim-prepare.log"; then
  run_capped x86sim-boot 1200 bash "$X86SIM_CI" boot 1
  PHONE=$(awk -F= '/^device=/{print $2}' "$GITHUB_OUTPUT" 2>/dev/null | tail -1)
  if [[ -z "$PHONE" ]]; then
    PHONE=$(grep -vE '^(x86sim-ci:|::|\[)' "$EVIDENCE_DIR/x86sim-boot.log" 2>/dev/null \
      | grep -E '^[A-Za-z0-9._-]+$' | tail -1)
  fi
fi

# Fallback: prepare's `aot update` can end non-zero when the JIT cache is empty,
# aborting before the pool exists. Create and start one device directly.
if [[ -z "$PHONE" ]]; then
  log "direct device fallback"
  name="ci-wikipedia-$$"
  run_capped device-create 300 x86sim device create --model "iPhone 17 Pro" "$name"
  run_capped device-fidelity 120 x86sim fidelity "$name" "$X86SIM_CI_FIDELITY"
  run_capped device-start 600 x86sim start "$name" --wait 120
  run_capped device-wait-home 1200 x86sim --phone "$name" wait home 900
  if [[ -f "$EVIDENCE_DIR/device-wait-home.log" ]] \
     && ! grep -qiE "not reach|error|fail" "$EVIDENCE_DIR/device-wait-home.log"; then
    PHONE="$name"
  fi
fi
record "phone=${PHONE:-none}"
[[ -n "$PHONE" ]] || exit 0

X86SIM_BIN=$(command -v x86sim)
run_capped install-harness 600 "$X86SIM_BIN" install "$PHONE" "$APP_PATH"
run_capped launch-harness 300 "$X86SIM_BIN" launch "$PHONE" "$BUNDLE_ID"
run_capped app-status 120 "$X86SIM_BIN" app "$PHONE" status 2>/dev/null || true

# ui-test-actions session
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
    python3 "$APP_DIR/uitest/qualify_wikipedia.py" \
      --agent "$UITA_DIR/agent.py" --connection "$connection" --token-file "$token_file" \
      --bundle-id "$BUNDLE_ID" --phase harness-loc --release \
      --out "$EVIDENCE_DIR/uita" > "$EVIDENCE_DIR/uita-driver.log" 2>&1
    record "uita_driver=$?"
    tail -20 "$EVIDENCE_DIR/uita-driver.log" || true
    work=$(dirname "$connection"); touch "$work/stop" 2>/dev/null || true
    sleep 2; pkill -f "session.py $work" 2>/dev/null || true
  fi
else
  record "uita_start=failed"
  tail -15 "$EVIDENCE_DIR/uita-start.log" || true
fi

run_capped x86sim-collect 900 bash "$X86SIM_CI" collect "$EVIDENCE_DIR/capture"
bash "$X86SIM_CI" down --delete > "$EVIDENCE_DIR/x86sim-down.log" 2>&1 || true
record "runtime=complete"
{
  echo '## Wikipedia 14 — runtime probe'
  echo '```'; cat "$EVIDENCE_DIR/status.txt"; echo '```'
  for report in "$EVIDENCE_DIR"/uita/report-*.md; do [[ -f "$report" ]] && cat "$report"; done
} > "$EVIDENCE_DIR/summary.md"
exit 0
