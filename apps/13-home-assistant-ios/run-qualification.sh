#!/usr/bin/env bash
# Home Assistant for Apple Platforms — Phase B–E qualification driver.
#
# Runs inside ios-linux/ios-linux-qualification (campaign-14app-runner.yml),
# which has already provisioned the pinned xtool/x86sim/actool, the decrypted
# Xcode 27.2 slim SDK, $SDKROOT_SIM/$SDKROOT_IOS, $UITA_DIR, $WORK_DIR and
# $EVIDENCE_DIR, and has unset every secret.
#
# Read-only with respect to the application: it is cloned at a fixed commit and
# built as it ships. The only build-setting changes are command-line overrides,
# and each leg states which mode it used.
#
# The job has a 120-minute cap, so every step is time-boxed and the script
# writes evidence incrementally. Phase selection:
#   QUAL_PHASE=build    list, resolve, Debug (configured + override), Release if time
#   QUAL_PHASE=runtime  Debug build if needed, then install/launch/UITA/HA/metrics
#   QUAL_PHASE=all      both, in that order
#   QUAL_MODE=1x|2x|both fidelity for the runtime legs
#
# Nothing here fabricates a result: a skipped leg is recorded as skipped with
# the reason, and a failed leg keeps its full log.

set -uo pipefail

APP_REPO="${APP_REPO:-https://github.com/home-assistant/iOS.git}"
APP_SHA="${APP_SHA:-84edcaad60d8507ff41fc28b2f40649eeccb5d72}"
BUNDLE_ID="${BUNDLE_ID:-io.robbie.HomeAssistant.dev}"
QUAL_PHASE="${QUAL_PHASE:-all}"
QUAL_MODE="${QUAL_MODE:-both}"
BUDGET_MIN="${QUAL_BUDGET_MIN:-78}"      # leave headroom inside the 120-minute job
KEEP_APP="${QUAL_KEEP_APP:-1}"
START_EPOCH=$(date +%s)

: "${EVIDENCE_DIR:?campaign runner must export EVIDENCE_DIR}"
: "${WORK_DIR:?campaign runner must export WORK_DIR}"
: "${APP_DIR:?campaign runner must export APP_DIR}"
export PATH="${XTOOL_BIN:+$XTOOL_BIN:}${X86SIM_BIN:+$X86SIM_BIN:}${ACTOOL_BIN:+$ACTOOL_BIN:}$PATH"

LOGS="$EVIDENCE_DIR/logs"
BUILD="$EVIDENCE_DIR/build"
RUNTIME="$EVIDENCE_DIR/runtime"
mkdir -p "$LOGS" "$BUILD" "$RUNTIME" "$WORK_DIR"
RESULTS="$EVIDENCE_DIR/results.tsv"
SUMMARY="$EVIDENCE_DIR/SUMMARY.md"
: > "$RESULTS"

remaining() { echo $(( BUDGET_MIN * 60 - ( $(date +%s) - START_EPOCH ) )); }
have() { [ "$(remaining)" -ge "$1" ]; }

say() { printf '%s\n' "$*" | tee -a "$EVIDENCE_DIR/driver.txt" >&2; }

record() { # name status seconds note
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:-}" >> "$RESULTS"
  say "RESULT $1 status=$2 seconds=$3 ${4:-}"
}

# leg NAME LIMIT_SECONDS COMMAND...
leg() {
  local name=$1 limit=$2; shift 2
  local log="$LOGS/$name.log" began rc budget
  budget=$(( $(remaining) - 90 ))
  [ "$budget" -lt 60 ] && budget=60
  if [ "$limit" -gt "$budget" ]; then limit=$budget; fi
  began=$(date +%s)
  say "=== $name (limit ${limit}s) ==="
  if [ "$limit" -lt 30 ]; then
    record "$name" "skipped" 0 "no time budget left"
    return 99
  fi
  ( cd "$WORK_DIR/app" && timeout --signal=TERM --kill-after=60 "$limit" "$@" ) \
    </dev/null >"$log" 2>&1
  rc=$?
  local spent=$(( $(date +%s) - began ))
  if [ "$rc" -eq 0 ]; then record "$name" "passed" "$spent" ""
  elif [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then record "$name" "timeout" "$spent" "limit ${limit}s"
  else record "$name" "failed" "$spent" "exit $rc"; fi
  tail -n 25 "$log" >&2 || true
  return "$rc"
}

on_exit() {
  local rc=$?
  {
    echo "# Home Assistant for Apple Platforms — campaign runner evidence"
    echo
    echo "- phase: \`$QUAL_PHASE\`, mode: \`$QUAL_MODE\`"
    echo "- app: \`$APP_SHA\`"
    echo "- budget: ${BUDGET_MIN} min, used $(( ( $(date +%s) - START_EPOCH ) / 60 )) min"
    echo "- script exit: $rc"
    echo
    echo "| Leg | Status | Seconds | Note |"
    echo "|---|---|---|---|"
    awk -F'\t' '{printf "| %s | %s | %s | %s |\n", $1, $2, $3, $4}' "$RESULTS"
  } > "$SUMMARY"
  # Runtime resources are best-effort on the way out.
  ha_stop >/dev/null 2>&1 || true
  sim_down >/dev/null 2>&1 || true
  python3 - "$EVIDENCE_DIR" "$RESULTS" <<'PY' >/dev/null 2>&1 || true
import csv, json, sys, pathlib
out = pathlib.Path(sys.argv[1]) / "result.json"
rows = []
for line in pathlib.Path(sys.argv[2]).read_text().splitlines():
    parts = line.split("\t")
    if len(parts) >= 3:
        rows.append({"leg": parts[0], "status": parts[1], "seconds": int(parts[2]), "note": parts[3] if len(parts) > 3 else ""})
out.write_text(json.dumps({"legs": rows}, indent=2) + "\n")
PY
  say "evidence summary written to $SUMMARY"
}
trap on_exit EXIT

# ---------------------------------------------------------------------------
# 0. Environment
# ---------------------------------------------------------------------------
{
  echo "date=$(date -Is)"
  echo "kernel=$(uname -a)"
  echo "cpus=$(nproc)"
  free -h || true
  df -h / /mnt 2>/dev/null || true
  echo "QUAL_PHASE=$QUAL_PHASE QUAL_MODE=$QUAL_MODE BUDGET_MIN=$BUDGET_MIN"
  for tool in xtool x86sim actool swift clang jq oras docker; do
    printf '%s=%s\n' "$tool" "$(command -v "$tool" 2>/dev/null || echo missing)"
  done
  echo "XTOOL_REV=${XTOOL_REV:-} SIM_REV=${SIM_REV:-}"
  echo "XCODE_APP_DIR=${XCODE_APP_DIR:-} SWIFT_SDK_BUNDLE=${SWIFT_SDK_BUNDLE:-}"
  ls -d "${SWIFT_SDK_BUNDLE:-/nonexistent}" 2>/dev/null || true
} > "$EVIDENCE_DIR/environment.txt" 2>&1

if ! command -v xtool >/dev/null || ! command -v x86sim >/dev/null; then
  say "FATAL: pinned xtool/x86sim are not on PATH"
  exit 3
fi

# ---------------------------------------------------------------------------
# 1. Application checkout (never modified)
# ---------------------------------------------------------------------------
APP_CHECKOUT="$WORK_DIR/app"
clone_began=$(date +%s)
git clone --quiet --depth 1 "$APP_REPO" "$APP_CHECKOUT" >"$LOGS/clone-app.log" 2>&1
clone_rc=$?
record clone-app "$([ $clone_rc -eq 0 ] && echo passed || echo failed)" "$(( $(date +%s) - clone_began ))" "exit $clone_rc"
if [ ! -d "$APP_CHECKOUT/.git" ]; then
  say "FATAL: application clone failed"
  exit 4
fi
( cd "$APP_CHECKOUT" && git fetch --quiet --depth 1 origin "$APP_SHA" && git checkout --quiet "$APP_SHA" ) \
  >"$LOGS/pin-app.log" 2>&1
if [ "$(git -C "$APP_CHECKOUT" rev-parse HEAD)" != "$APP_SHA" ]; then
  say "FATAL: application checkout is not at $APP_SHA"
  exit 5
fi
record pin-app passed 0 "$(git -C "$APP_CHECKOUT" rev-parse HEAD)"
git -C "$APP_CHECKOUT" status --porcelain > "$EVIDENCE_DIR/app-clean.txt"

# ---------------------------------------------------------------------------
# 2. Swift Build (xcodebuild on Linux) for the Xcode project
# ---------------------------------------------------------------------------
# Always ensure Swift Build is installed: the campaign runner now puts a bare
# `xcodebuild` on PATH, whose presence does not imply that sweetpad/Swift Build
# is present (it exits 65 with "Swift Build is not installed" otherwise). The
# setup is idempotent and takes a few seconds when already installed.
leg swiftbuild-setup 1500 x86sim dev setup swiftbuild || true
x86sim tool --wrappers "$WORK_DIR/xcodebin" >"$LOGS/xcode-wrappers.log" 2>&1 || true
export PATH="$WORK_DIR/xcodebin:$PATH"
if command -v xcodebuild >/dev/null; then
  record xcodebuild-present passed 0 "$(command -v xcodebuild)"
  ( cd "$APP_CHECKOUT" && xcodebuild -version ) > "$EVIDENCE_DIR/xcodebuild-version.txt" 2>&1 || true
else
  say "WARN: xcodebuild still unavailable"
fi

# ---------------------------------------------------------------------------
# 3. Project inspection and package resolution
# ---------------------------------------------------------------------------
leg xcodebuild-list 300 xcodebuild -list -project HomeAssistant.xcodeproj || true
leg resolve-packages 1500 xcodebuild -resolvePackageDependencies \
  -project HomeAssistant.xcodeproj -scheme App-Debug || true

# ---------------------------------------------------------------------------
# 4. Build legs
# ---------------------------------------------------------------------------
DEBUG_APP=""
SDK_PLATFORMS="$SWIFT_SDK_BUNDLE/Developer/Platforms"

sdk_has_watchos() { [ -d "$SDK_PLATFORMS/WatchOS.platform" ]; }

ensure_full_sdk() {
  # The campaign runner installs xtool's *slim* SDK (iOS slices only). This
  # project's scheme also builds its watchOS app and widget extension, so the
  # missing WatchOS platform aborts the graph with "Unable to find sdk
  # 'watchos'". Installing the same decrypted Xcode.app without --slim keeps a
  # full Developer tree (hard links, same filesystem) — still the pinned store,
  # no application or platform modification.
  if sdk_has_watchos; then return 0; fi
  [ -n "${XCODE_APP_DIR:-}" ] && [ -d "${XCODE_APP_DIR:-}" ] || return 1
  # What the pinned store itself contains decides whether a full install can help.
  ls "$XCODE_APP_DIR/Contents/Developer/Platforms" > "$EVIDENCE_DIR/xcode-store-platforms.txt" 2>&1 || true
  say "full Darwin SDK requested: installing $XCODE_APP_DIR (WatchOS platform absent from slim bundle)"
  xtool sdk install "$XCODE_APP_DIR" >"$LOGS/sdk-install-full.log" 2>&1 || true
  ls "$SDK_PLATFORMS" > "$EVIDENCE_DIR/sdk-platforms-after.txt" 2>&1 || true
  sdk_has_watchos
}

build_debug() {
  ls "$SDK_PLATFORMS" > "$EVIDENCE_DIR/sdk-platforms-before.txt" 2>&1 || true

  # As configured: signing and entitlements untouched.
  leg build-debug-configured 420 xcodebuild \
    -project HomeAssistant.xcodeproj -scheme App-Debug -configuration Debug \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$WORK_DIR/dd-debug-configured" build || true

  # Compile-only: the standard CI override, stated as such in the report.
  leg build-debug-override "$(( $(remaining) - 600 ))" xcodebuild \
    -project HomeAssistant.xcodeproj -scheme App-Debug -configuration Debug \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$WORK_DIR/dd-debug" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build || true

  # The scheme builds the watchOS app too. Two read-only attempts to get past
  # that without touching the project: build only the App target, and install
  # the same decrypted Xcode.app without --slim (full Developer tree).
  if [ -z "$(find "$WORK_DIR/dd-debug/Build/Products/Debug-iphonesimulator" -maxdepth 1 -name '*.app' 2>/dev/null | head -n1)" ] \
     && grep -q "Unable to find sdk 'watchos'" "$LOGS/build-debug-override.log" 2>/dev/null; then
    # 1. Target-based build: no scheme, so only App and its dependencies are asked for.
    leg build-debug-target "$(( $(remaining) - 900 ))" xcodebuild \
      -project HomeAssistant.xcodeproj -target App -configuration Debug \
      -sdk iphonesimulator \
      -derivedDataPath "$WORK_DIR/dd-debug-target" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build || true

    # 2. Full SDK (needs the macOS platform slice in the store; see REPORT).
    if [ -z "$(find "$WORK_DIR/dd-debug-target/Build/Products/Debug-iphonesimulator" -maxdepth 1 -name '*.app' 2>/dev/null | head -n1)" ]; then
      if step sdk-install-full ensure_full_sdk; then
        ls "$SDK_PLATFORMS" > "$EVIDENCE_DIR/sdk-platforms-after.txt" 2>&1 || true
        leg build-debug-full-sdk "$(( $(remaining) - 600 ))" xcodebuild \
          -project HomeAssistant.xcodeproj -scheme App-Debug -configuration Debug \
          -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
          -derivedDataPath "$WORK_DIR/dd-debug-full" \
          CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build || true
      else
        record sdk-install-full failed 0 "the pinned store has no WatchOS platform"
        # Partial coverage: these schemes do not depend on the watchOS app, so
        # they show whether the toolchain builds this project's own code at all.
        leg build-shared-ios "$(( $(remaining) - 900 ))" xcodebuild \
          -project HomeAssistant.xcodeproj -scheme Shared-iOS -configuration Debug \
          -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
          -derivedDataPath "$WORK_DIR/dd-shared" \
          CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build || true
        leg build-widgets "$(( $(remaining) - 900 ))" xcodebuild \
          -project HomeAssistant.xcodeproj -scheme Extensions-Widgets -configuration Debug \
          -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
          -derivedDataPath "$WORK_DIR/dd-widgets" \
          CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build || true
      fi
    fi
  fi

  DEBUG_APP=$(find "$WORK_DIR/dd-debug/Build/Products/Debug-iphonesimulator" \
    "$WORK_DIR/dd-debug-target/Build/Products/Debug-iphonesimulator" \
    "$WORK_DIR/dd-debug-full/Build/Products/Debug-iphonesimulator" \
    -maxdepth 1 -name '*.app' 2>/dev/null | head -n1)
  if [ -n "$DEBUG_APP" ]; then
    {
      echo "app=$DEBUG_APP"
      du -sh "$DEBUG_APP" || true
      file "$DEBUG_APP/$(basename "$DEBUG_APP" .app)" || true
      /usr/lib/llvm-20/bin/llvm-objdump --macho --private-headers \
        "$DEBUG_APP/$(basename "$DEBUG_APP" .app)" 2>/dev/null | head -60 || true
      plutil -p "$DEBUG_APP/Info.plist" 2>/dev/null | head -60 || true
    } > "$EVIDENCE_DIR/build/debug-app.txt" 2>&1
    if [ "$KEEP_APP" = 1 ]; then
      cp -R "$DEBUG_APP" "$BUILD/" 2>/dev/null || true
    fi
  fi
}

build_release_sim() {
  leg build-release-sim "$(( $(remaining) - 300 ))" xcodebuild \
    -project HomeAssistant.xcodeproj -scheme App-Release -configuration Release \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$WORK_DIR/dd-release-sim" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build || true
}

build_device() {
  if ! have 900; then record build-device-release skipped 0 "no time budget left"; return 0; fi
  leg build-device-release "$(( $(remaining) - 120 ))" xcodebuild \
    -project HomeAssistant.xcodeproj -scheme App-Release -configuration Release \
    -sdk iphoneos -destination 'generic/platform=iOS' \
    -derivedDataPath "$WORK_DIR/dd-release-device" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build || true
  local app
  app=$(find "$WORK_DIR/dd-release-device/Build/Products/Release-iphoneos" -maxdepth 1 -name '*.app' 2>/dev/null | head -n1)
  if [ -n "$app" ]; then
    mkdir -p "$WORK_DIR/ipa/Payload" "$BUILD/dsyms"
    cp -R "$app" "$WORK_DIR/ipa/Payload/"
    ( cd "$WORK_DIR/ipa" && zip -qry "$BUILD/HomeAssistant-App-unsigned.ipa" Payload ) || true
    find "$WORK_DIR/dd-release-device" -maxdepth 8 -name '*.dSYM' -exec cp -R {} "$BUILD/dsyms/" \; 2>/dev/null || true
    file "$app/$(basename "$app" .app)" > "$BUILD/arch.txt" 2>&1 || true
  fi
}

# ---------------------------------------------------------------------------
# 5. Simulator runtime
# ---------------------------------------------------------------------------
SIM_BIN="${X86SIM_BIN:-$(command -v x86sim)}"
SIM_CI_DIR="${X86SIM_CI_DIR:-$(cd "$(dirname "$SIM_BIN")/.." && pwd)/simulator}"
DEVICE=""
sim_up() {
  export X86SIM_CI_DIR="$SIM_CI_DIR"
  export X86SIM_DATA="${X86SIM_DATA:-/mnt/x86sim/data}"
  export X86SIM_CACHE="${X86SIM_CACHE:-/mnt/x86sim/cache}"
  if [ ! -w /mnt ]; then X86SIM_DATA="$WORK_DIR/sim-data"; X86SIM_CACHE="$WORK_DIR/sim-cache"; fi
  mkdir -p "$X86SIM_DATA" "$X86SIM_CACHE"
  local ci="$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh"
  [ -f "$ci" ] || ci="$CAMPAIGN_DIR/../.deps/x86sim/ci/x86sim-ci.sh"
  X86SIM_CI_FIDELITY=fast bash "$ci" prepare >"$LOGS/sim-prepare.log" 2>&1
  touch "$GITHUB_OUTPUT"
  X86SIM_CI_FIDELITY=fast bash "$ci" boot 1 >"$LOGS/sim-boot.log" 2>&1
  DEVICE=$(sed -n 's/^device=//p' "$GITHUB_OUTPUT" | tail -n1)
  [ -n "$DEVICE" ] || DEVICE=$(sed -n 's/^device=//p' "$LOGS/sim-boot.log" | tail -n1)
  [ -n "$DEVICE" ] || DEVICE=$(awk '/^[A-Za-z0-9._-]+$/{print; exit}' "$LOGS/sim-boot.log")
  [ -n "$DEVICE" ]
}
sim_down() {
  local ci="$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh"
  [ -f "$ci" ] || return 0
  X86SIM_CI_DIR="$SIM_CI_DIR" bash "$ci" collect "$RUNTIME/x86sim" >/dev/null 2>&1 || true
  X86SIM_CI_DIR="$SIM_CI_DIR" bash "$ci" down >/dev/null 2>&1 || true
}
sim() { x86sim --phone "$DEVICE" "$@"; }

# ---------------------------------------------------------------------------
# 6. Isolated Home Assistant (Docker, localhost only)
# ---------------------------------------------------------------------------
HA_WORK="$WORK_DIR/ha"
HA_CONTAINER="qual-ha-13"
ha_start() {
  rm -rf "$HA_WORK"; mkdir -p "$HA_WORK/config"
  cp -R "$APP_CHECKOUT/.github/e2e/homeassistant/." "$HA_WORK/config/"
  if command -v docker >/dev/null && [ "${HA_ENGINE:-docker}" = docker ]; then
    docker rm -f "$HA_CONTAINER" >/dev/null 2>&1 || true
    docker run -d --name "$HA_CONTAINER" --network host \
      -v "$HA_WORK/config:/config" \
      ghcr.io/home-assistant/home-assistant:stable >"$LOGS/ha-docker-run.log" 2>&1
    for _ in $(seq 1 90); do
      curl -fsS -o /dev/null http://localhost:8123/manifest.json && break
      docker ps --filter "name=$HA_CONTAINER" --format '{{.Status}}' > "$LOGS/ha-status.txt" 2>&1 || true
      if ! docker ps --filter "name=$HA_CONTAINER" --format '{{.Names}}' | grep -q .; then
        docker logs "$HA_CONTAINER" > "$LOGS/ha-docker.log" 2>&1 || true
        return 1
      fi
      sleep 5
    done
    docker logs "$HA_CONTAINER" > "$LOGS/ha-docker.log" 2>&1 || true
  else
    bash "$APP_DIR/scripts/ha-isolated-instance.sh" start \
      --app "$APP_CHECKOUT" --work "$HA_WORK" --version latest >"$LOGS/ha-venv-start.log" 2>&1 || return 1
  fi
  curl -fsS -o /dev/null http://localhost:8123/manifest.json
}
ha_stop() {
  if command -v docker >/dev/null; then docker rm -f "$HA_CONTAINER" >/dev/null 2>&1 || true; fi
  bash "$APP_DIR/scripts/ha-isolated-instance.sh" stop --work "$HA_WORK" >/dev/null 2>&1 || true
  sudo rm -rf "$HA_WORK" 2>/dev/null || rm -rf "$HA_WORK" 2>/dev/null || true
}
ha_verify() {
  python3 "$APP_CHECKOUT/Tools/home_assistant_e2e_auth.py" \
    --url http://localhost:8123 --username citest --password 'h7jk99&U' \
    --timeout 300 --require-component mobile_app --require-component websocket_api \
    --output "$RUNTIME/homeassistant-config.json" \
    --summary "$EVIDENCE_DIR/SUMMARY.md" >"$LOGS/ha-verify.log" 2>&1
}

metric_launch() {
  local label=$1 out="$RUNTIME/$1"
  local began ended
  began=$(date +%s%N)
  sim launch "$BUNDLE_ID" >>"$LOGS/launch-$label.log" 2>&1
  local rc=$?
  ended=$(date +%s%N)
  printf 'launch_rc=%s\nlaunch_ms=%s\n' "$rc" "$(( (ended - began) / 1000000 ))" > "$out-launch.txt"
  sleep 12
  sim app-state "$BUNDLE_ID" > "$out-state.txt" 2>&1 || true
  sim screenshot "$out.png" >/dev/null 2>&1 || true
}

# Runtime steps are shell functions using globals, so they are timed with a
# started-at stamp rather than `timeout` (which cannot call a function).
step() { # name command...
  local name=$1; shift
  local log="$LOGS/$name.log" began
  began=$(date +%s)
  say "=== $name ==="
  "$@" </dev/null >"$log" 2>&1
  local rc=$?
  record "$name" "$([ $rc -eq 0 ] && echo passed || echo failed)" "$(( $(date +%s) - began ))" "exit $rc"
  tail -n 15 "$log" >&2 || true
  return $rc
}

runtime_legs() {
  if ! step sim-up sim_up; then
    record runtime skipped 0 "simulator could not boot"
    return 0
  fi
  record device-ready passed 0 "$DEVICE"

  sim env "$DEVICE" --appearance dark --location 48.8584,2.2945 \
    --grant location="$BUNDLE_ID" >"$LOGS/sim-env.log" 2>&1 || true

  step ha-start ha_start || true
  step ha-verify ha_verify || true

  step install-app bash -c "x86sim --phone '$DEVICE' install '$DEBUG_APP'" || true
  step launch-cold metric_launch cold || true
  sim terminate "$BUNDLE_ID" >/dev/null 2>&1 || true
  sleep 3
  step launch-warm metric_launch warm || true

  if [ -d "${UITA_DIR:-}" ]; then
    step uita-session uita_session || true
    if [ -f "$WORK_DIR/uita.env" ]; then
      set -a; . "$WORK_DIR/uita.env"; set +a
      step uita-journey uita_journey || true
    fi
  fi

  step sensors-initial ha_sensors_initial || true
  if have 420; then
    sim location set 51.5074,-0.1278 >"$LOGS/sim-location.log" 2>&1 || true
    sleep 30
    step sensors-after-location ha_sensors_after_location || true
  else
    record sensors-after-location skipped 0 "no time budget left"
  fi

  step notification-push push_notification || true
  step theme-light theme_light || true
  step theme-dark theme_dark || true

  if [ "$QUAL_MODE" = 2x ] || [ "$QUAL_MODE" = both ]; then
    if have 600; then
      x86sim --phone "$DEVICE" fidelity high >"$LOGS/fidelity-high.log" 2>&1 || true
      sleep 10
      step launch-2x metric_launch_2x || true
    else
      record launch-2x skipped 0 "no time budget left"
    fi
  fi
  sim logs "$BUNDLE_ID" > "$RUNTIME/app-logs.txt" 2>&1 || true
  sim screenshot "$RUNTIME/final.png" >/dev/null 2>&1 || true
}

uita_session() {
  export UI_TEST_ACTION_PATH="$UITA_DIR" UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim
  export UI_TEST_IOS_X86SIM="$SIM_BIN" UI_TEST_DEVICE="$DEVICE" UI_TEST_TRANSPORT=local
  export UI_TEST_DURATION=30 UI_TEST_STARTUP_TIMEOUT=120 UI_TEST_APP_IDS="$BUNDLE_ID"
  export UI_TEST_LAUNCH="" UI_TEST_READY=""
  local token
  token=$(openssl rand -hex 32)
  printf '%s\n' "$token" > "$WORK_DIR/uita-token"; chmod 600 "$WORK_DIR/uita-token"
  export UI_TEST_TOKEN_SHA256
  UI_TEST_TOKEN_SHA256=$(printf '%s' "$token" | sha256sum | cut -d' ' -f1)
  unset token
  touch "$GITHUB_OUTPUT"
  python3 "$UITA_DIR/lifecycle.py" start
  local con
  con=$(sed -n 's/^file=//p' "$GITHUB_OUTPUT" | tail -n1)
  [ -n "$con" ]
  printf 'UITA_CONNECTION=%s\nUITA_TOKEN_FILE=%s\n' "$con" "$WORK_DIR/uita-token" > "$WORK_DIR/uita.env"
}

uita_journey() {
  mkdir -p "$EVIDENCE_DIR/uitest"
  PYTHONPATH="$UITA_DIR" EVIDENCE_DIR="$EVIDENCE_DIR/uitest" UITA_APP_ID="$BUNDLE_ID" \
    HA_URL=http://localhost:8123 HA_USERNAME=citest HA_PASSWORD='h7jk99&U' \
    python3 "$APP_DIR/uitests/qualify_home_assistant.py"
}

ha_sensors_initial() {
  python3 "$APP_DIR/scripts/ha-assert.py" --app "$APP_CHECKOUT" --url http://localhost:8123 \
    --expect-sensor battery --out "$RUNTIME/ha-assert.json"
}

ha_sensors_after_location() {
  python3 "$APP_DIR/scripts/ha-assert.py" --app "$APP_CHECKOUT" --url http://localhost:8123 \
    --expect-sensor geocoded --out "$RUNTIME/ha-assert-location.json"
}

push_notification() {
  printf '%s\n' '{"aps":{"alert":{"title":"Qualification","body":"notification path"},"sound":"default"}}' \
    > "$WORK_DIR/push.json"
  sim push "$BUNDLE_ID" "$WORK_DIR/push.json"
  sleep 5
  sim screenshot "$RUNTIME/notification.png"
}

theme_light() { sim ui appearance light; sleep 5; sim screenshot "$RUNTIME/theme-light.png"; }
theme_dark()  { sim ui appearance dark;  sleep 5; sim screenshot "$RUNTIME/theme-dark.png"; }

metric_launch_2x() { metric_launch 2x-cold; sim screenshot "$RUNTIME/2x-home.png"; }

# ---------------------------------------------------------------------------
# 8. Drive the requested phase
# ---------------------------------------------------------------------------
case "$QUAL_PHASE" in
  build)
    build_debug
    if [ -n "$DEBUG_APP" ] && have 1200; then build_release_sim; else record build-release-sim skipped 0 "no time budget left"; fi
    build_device
    ;;
  runtime)
    build_debug
    if [ -n "$DEBUG_APP" ]; then runtime_legs; else record runtime skipped 0 "no Debug .app"; fi
    ;;
  all)
    build_debug
    if [ -n "$DEBUG_APP" ]; then runtime_legs; else record runtime skipped 0 "no Debug .app"; fi
    if have 1200; then build_release_sim; else record build-release-sim skipped 0 "no time budget left"; fi
    build_device
    ;;
  *) say "unknown QUAL_PHASE=$QUAL_PHASE"; exit 2 ;;
esac

# A failed build is a legitimate Phase B result; the exit code still reflects it
# only when nothing at all could be produced.
if [ "$QUAL_PHASE" != "build" ] && [ -z "$DEBUG_APP" ]; then exit 20; fi
exit 0
