#!/usr/bin/env bash
# Xcode-project path: build Wikimedia's real Wikipedia.xcodeproj with x86sim's
# native Linux `xcodebuild` (Apple open-source Swift Build) + momc/ibtool/actool,
# then drive the produced .app through the simulator and ui-test-actions.
#
# This is the path that bypasses xtool's SwiftPM resource-tool staging
# (ios-linux/xtool#22): x86sim provides `xcodebuild`, `momc`, `ibtool`, `actool`
# and an `xcrun` shim that maps build-phase host tools onto the Linux toolchain,
# which is what the `WMF` target's `xcrun --sdk macosx swiftc` step needs.
set -uo pipefail

APP_REPO="https://github.com/wikimedia/wikipedia-ios.git"
APP_SHA="b64bc6201c60bef3b4687aaae47d3f77185a5be1"
BUNDLE_ID="org.wikimedia.wikipedia"

: "${APP_DIR:?}" "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${UITA_DIR:?}"
QUAL_PHASE=${QUAL_PHASE:-build}
QUAL_MODE=${QUAL_MODE:-1x}

mkdir -p "$EVIDENCE_DIR" "$WORK_DIR"
export PYTHONDONTWRITEBYTECODE=1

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
  tail -12 "$EVIDENCE_DIR/$name.log" 2>/dev/null || true
  return 0
}

# ---------------------------------------------------------------------------
# 0. Identity
# ---------------------------------------------------------------------------
log "platform identity"
{
  echo "swift=$(swift --version 2>&1 | head -1)"
  echo "xtool=$(xtool --version 2>&1 | head -1)"
  echo "sdkroot_sim=${SDKROOT_SIM:-unset}"
  echo "sdkroot_ios=${SDKROOT_IOS:-unset}"
  echo "xcode_app_dir=${XCODE_APP_DIR:-unset}"
} > "$EVIDENCE_DIR/platform-identity.txt" 2>&1
cat "$EVIDENCE_DIR/platform-identity.txt"

# ---------------------------------------------------------------------------
# 1. Pinned application checkout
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
git -C "$WORK_DIR/app-src" status --porcelain > "$EVIDENCE_DIR/app-clean.txt"
record "app_sha=$APP_SHA"
record "app_clean_bytes=$(wc -c < "$EVIDENCE_DIR/app-clean.txt")"

# ---------------------------------------------------------------------------
# 2. x86sim's native Linux Xcode toolchain
# ---------------------------------------------------------------------------
log "x86sim dev setup swiftbuild"
run_capped x86sim-setup-swiftbuild 1800 x86sim dev setup swiftbuild
export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
run_capped xcodebuild-version 120 xcodebuild -version
for tool in xcrun xcodebuild momc ibtool actool swiftc clang; do
  printf '%s=%s\n' "$tool" "$(command -v "$tool" 2>/dev/null || echo absent)" >> "$EVIDENCE_DIR/tool-paths.txt"
done
cat "$EVIDENCE_DIR/tool-paths.txt"

# ---------------------------------------------------------------------------
# 2b. Build tree = a copy of the pinned checkout + the config file the project's
#     own scripts/setup_bundle_id generates (Configurations/OpenSourceDebug.xcconfig,
#     gitignored). The upstream checkout itself stays byte-identical.
# ---------------------------------------------------------------------------
BUILD_DIR="$WORK_DIR/app-build"
if [[ ! -d "$BUILD_DIR/.git" ]]; then
  rm -rf "$BUILD_DIR"
  cp -a "$WORK_DIR/app-src" "$BUILD_DIR"
fi
mkdir -p "$BUILD_DIR/Configurations"
cat > "$BUILD_DIR/Configurations/OpenSourceDebug.xcconfig" <<'XCCONFIG'
// This file was automatically generated, do not edit directly.

DEVELOPMENT_TEAM=AKK7J2GV64

SIGNING_DISAMBIGUATOR=
XCCONFIG
record "generated_xcconfig=Configurations/OpenSourceDebug.xcconfig"
git -C "$WORK_DIR/app-src" status --porcelain > "$EVIDENCE_DIR/app-clean-after-setup.txt"
record "upstream_clean_after_setup_bytes=$(wc -c < "$EVIDENCE_DIR/app-clean-after-setup.txt")"

# ---------------------------------------------------------------------------
# 3. Build the real project
# ---------------------------------------------------------------------------
build_app() {
  local configuration=$1 derive=$2
  log "xcodebuild $configuration (iphonesimulator, generic)"
  run_capped "xcodebuild-$configuration" 4200 xcodebuild build \
    -project "$BUILD_DIR/Wikipedia.xcodeproj" \
    -scheme Wikipedia \
    -configuration "$configuration" \
    -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$WORK_DIR/dd-$derive" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    ENABLE_DEBUG_DYLIB=NO
  find "$WORK_DIR/dd-$derive" -maxdepth 6 -name 'Wikipedia.app' -type d 2>/dev/null \
    | tee "$EVIDENCE_DIR/app-paths-$derive.txt"

  grep -m3 -E "error: " "$EVIDENCE_DIR/xcodebuild-$configuration.log" > "$EVIDENCE_DIR/xcodebuild-$configuration-errors.txt" 2>/dev/null || true
}

# Target-level probe: the `WMF` target carries the Obj-C framework, the Core Data
# models and the `xcrun --sdk macosx swiftc` localisation phase, without the
# sticker-pack extension that the app scheme embeds.
build_wmf_target() {
  log "xcodebuild -target WMF (framework only)"
  run_capped xcodebuild-WMF-target 3000 xcodebuild build \
    -project "$BUILD_DIR/Wikipedia.xcodeproj" \
    -target WMF \
    -configuration Debug \
    -sdk iphonesimulator \
    -derivedDataPath "$WORK_DIR/dd-wmf" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
  find "$WORK_DIR/dd-wmf" -maxdepth 6 -name 'WMF.framework' -type d 2>/dev/null \
    | tee "$EVIDENCE_DIR/wmf-framework-paths.txt"
  grep -m3 -E "error: " "$EVIDENCE_DIR/xcodebuild-WMF-target.log" \
    > "$EVIDENCE_DIR/xcodebuild-WMF-target-errors.txt" 2>/dev/null || true
}

if [[ "$QUAL_PHASE" == "build" || "$QUAL_PHASE" == "all" ]]; then
  build_wmf_target
  build_app Debug debug
  APP_PATH=$(find "$WORK_DIR/dd-debug" -maxdepth 6 -name 'Wikipedia.app' -type d 2>/dev/null | head -1 || true)
  if [[ -n "$APP_PATH" ]]; then
    build_app Release release
    find "$WORK_DIR/dd-release" -maxdepth 6 \( -name '*.app' -o -name '*.appex' -o -name '*.dSYM' \) -print \
      | tee "$EVIDENCE_DIR/release-artifacts.txt"
  fi
else
  build_app Debug debug
  APP_PATH=$(find "$WORK_DIR/dd-debug" -maxdepth 6 -name 'Wikipedia.app' -type d 2>/dev/null | head -1 || true)
fi

APP_PATH=${APP_PATH:-}
record "app_path=${APP_PATH:-none}"
if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  log "no app produced"
  record "runtime=skipped_no_app"
  { echo '## Wikipedia 14 — xcodeproj build'; echo '```'; cat "$EVIDENCE_DIR/status.txt"; echo '```'; } \
    > "$EVIDENCE_DIR/summary.md"
  exit 0
fi

if [[ "$QUAL_PHASE" == "build" ]]; then
  record "build=ok"
  { echo '## Wikipedia 14 — xcodeproj build'; echo '```'; cat "$EVIDENCE_DIR/status.txt"; echo '```'; } \
    > "$EVIDENCE_DIR/summary.md"
  exit 0
fi

# ---------------------------------------------------------------------------
# 4. Runtime
# ---------------------------------------------------------------------------
log "x86sim runtime"
export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$RUNNER_TEMP/baseline-tools/simulator}"
export X86SIM_CI_FIDELITY=fast
[[ "$QUAL_MODE" == "2x" ]] && export X86SIM_CI_FIDELITY=high
export X86SIM_NO_AUTO_AOT=1
record "x86sim_ci_dir=$X86SIM_CI_DIR"

if [[ -d "${XCODE_APP_DIR:-/nonexistent}" ]]; then
  # `dev setup sdk --xip` insists on a file; the xcrt setup entry point accepts
  # the extracted Xcode.app directory and extracts Apple's simulator parts.
  run_capped x86sim-setup-sim-parts 1200 \
    x86sim ctl xcrt setup --xip "$XCODE_APP_DIR"
fi

X86SIM_CI="$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh"
run_capped x86sim-prepare 3600 bash "$X86SIM_CI" prepare
run_capped x86sim-boot 1200 bash "$X86SIM_CI" boot 1

PHONE=$(awk -F= '/^device=/{print $2}' "$GITHUB_OUTPUT" 2>/dev/null | tail -1)
if [[ -z "$PHONE" ]]; then
  PHONE=$(grep -vE '^(x86sim-ci:|::|\[)' "$EVIDENCE_DIR/x86sim-boot.log" 2>/dev/null \
    | grep -E '^[A-Za-z0-9._-]+$' | tail -1)
fi
record "phone=${PHONE:-none}"
if [[ -z "$PHONE" ]]; then
  record "runtime=skipped_no_device"
  exit 0
fi

X86SIM_BIN=$(command -v x86sim)
run_capped install-wikipedia 600 "$X86SIM_BIN" install "$PHONE" "$APP_PATH"
run_capped launch-wikipedia 300 "$X86SIM_BIN" launch "$PHONE" "$BUNDLE_ID" \
  -WMFSuppressHomeOnboardingForTesting 1 -WMFHideTipsForTesting 1

# --- ui-test-actions session ------------------------------------------------
run_uita_phase() {
  local phase=$1
  local token_file="$WORK_DIR/uit-token-$phase"
  umask 077
  # no trailing newline: the digest must cover exactly the bytes the client sends
  printf '%s' "$(openssl rand -hex 32)" > "$token_file"
  local digest
  digest=$(openssl dgst -sha256 -hex < "$token_file" | awk '{print $NF}')

  export UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$X86SIM_BIN"
  export UI_TEST_DEVICE="$PHONE" UI_TEST_TOKEN_SHA256="$digest"
  export UI_TEST_DURATION=25 UI_TEST_STARTUP_TIMEOUT=300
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

  if ! python3 "$UITA_DIR/lifecycle.py" start > "$EVIDENCE_DIR/uita-$phase-start.log" 2>&1; then
    record "uita_start_$phase=failed"; tail -15 "$EVIDENCE_DIR/uita-$phase-start.log" || true; return 1
  fi
  local connection
  connection=$(find "$RUNNER_TEMP" -maxdepth 2 -name connection.json -newer "$token_file" 2>/dev/null | tail -1)
  if [[ -z "$connection" ]]; then record "uita_session_$phase=no_connection"; return 1; fi
  record "uita_session_$phase=$connection"
  mkdir -p "$EVIDENCE_DIR/uita"

  python3 "$APP_DIR/uitest/qualify_wikipedia.py" \
    --agent "$UITA_DIR/agent.py" --connection "$connection" --token-file "$token_file" \
    --bundle-id "$BUNDLE_ID" --phase "$phase" --release \
    --out "$EVIDENCE_DIR/uita" > "$EVIDENCE_DIR/uita-$phase-driver.log" 2>&1
  record "uita_driver_$phase=$?"
  tail -15 "$EVIDENCE_DIR/uita-$phase-driver.log" || true

  local work; work=$(dirname "$connection")
  touch "$work/stop" 2>/dev/null || true
  sleep 2
  pkill -f "session.py $work" 2>/dev/null || true
  return 0
}

run_uita_phase main
run_uita_phase rtl
if [[ "$QUAL_MODE" == "both" || "$QUAL_MODE" == "2x" ]]; then
  export X86SIM_CI_FIDELITY=high
  run_uita_phase theme
fi

run_capped x86sim-collect 900 bash "$X86SIM_CI" collect "$EVIDENCE_DIR/capture"
bash "$X86SIM_CI" down --delete > "$EVIDENCE_DIR/x86sim-down.log" 2>&1 || true
record "runtime=complete"

{
  echo '## Wikipedia 14 — xcodeproj build + runtime'
  echo '```'; cat "$EVIDENCE_DIR/status.txt"; echo '```'
  for report in "$EVIDENCE_DIR"/uita/report-*.md; do
    [[ -f "$report" ]] && cat "$report"
  done
} > "$EVIDENCE_DIR/summary.md"
exit 0
