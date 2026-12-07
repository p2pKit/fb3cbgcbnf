#!/usr/bin/env bash
# Firefox for iOS — full Phase B–E attempt on the refreshed platform
# (xtool 01c30fb464 / x86sim ab4f736754, Xcode 27.2 store sha256:92ee2304…).
#
# Strategy: build the REAL Client.xcodeproj with the native xcodebuild from
# `x86sim dev setup swiftbuild`. The app's "Nimbus Feature Manifest Generator"
# phase needs Mozilla's macOS `nimbus-fml`; instead of substituting it, this
# script downloads the genuine binary through Mozilla's own bootstrap and puts a
# thin execution adapter in front of it that calls `x86sim tool darwin-exec`.
# No file inside the Firefox repo is modified (the adapter lives in the
# gitignored build cache directory the script itself uses).
#
# Read-only: Firefox is cloned into $WORK_DIR; evidence only in $EVIDENCE_DIR.

set -uo pipefail

FF_REPO="mozilla-mobile/firefox-ios"
FF_REV="8b3f186d830e52ffa9f2582f00f427d9dff06450"
BUNDLE_ID="org.mozilla.ios.Fennec"

: "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${APP_DIR:?}"
FF="$WORK_DIR/firefox-ios"
START=$(date +%s)
DEADLINE=$(( START + 104 * 60 ))
mkdir -p "$EVIDENCE_DIR"
exec > >(tee -a "$EVIDENCE_DIR/full.console.log") 2>&1

section() { printf '\n===== %s =====\n' "$*"; }
note()    { printf -- '-- %s\n' "$*"; }
elapsed() { echo $(( $(date +%s) - START )); }
left()    { echo $(( DEADLINE - $(date +%s) )); }
rc_of()   { tail -3 "$EVIDENCE_DIR/$1.log" 2>/dev/null | sed -n 's/^exit_code=//p' | tail -1; }

attempt() {
  local id=$1 limit=$2 wd=$3; shift 3
  local log="$EVIDENCE_DIR/$id.log" t0 t1 wall rc
  section "$id (timeout ${limit}s, left $(left)s)"
  note "workdir=$wd"; note "command=$*"
  : > "$log"
  t0=$(date +%s%N)
  ( cd "$wd" || exit 111
    timeout --signal=TERM --kill-after=30 "$limit" "$@" >> "$log" 2>&1
    echo "exit_code=$?" >> "$log" )
  t1=$(date +%s%N)
  wall=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f",(b-a)/1000000000}')
  rc=$(rc_of "$id")
  printf 'wall_seconds=%s\nexit_code=%s\n' "$wall" "$rc" > "$EVIDENCE_DIR/$id.time"
  note "$id rc=${rc:-unknown} wall=${wall}s"
}

# --------------------------------------------------------------------------- #
section "environment / refreshed platform"
{
  echo "xtool_rev=${XTOOL_REV:-unset}"
  echo "x86sim_rev=${SIM_REV:-unset}"
  echo "swift=$(swift --version 2>&1 | head -1)"
  echo "sdk_bundle=${SWIFT_SDK_BUNDLE:-unset}"
  xtool sdk status 2>&1 || true
  B="${SWIFT_SDK_BUNDLE:-/nonexistent}"
  echo "--- #27: Library/Application Support ---"
  ls "$B/Developer/Platforms/iPhoneSimulator.platform/Library/Application Support" 2>&1 | head -5
  echo "MessagesApplicationExtensionStub: $([ -f "$B/Developer/Platforms/iPhoneSimulator.platform/Library/Application Support/MessagesApplicationExtensionStub/MessagesApplicationExtensionStub" ] && echo present || echo ABSENT)"
  echo "version.plist: $([ -f "$B/version.plist" ] && echo present || echo ABSENT)"
  echo "--- #46: XCTest harness ---"
  ls "$B/Developer/Platforms/iPhoneSimulator.platform/Developer/Library/Xcode/Agents" 2>&1 | head -5
  echo "XCTRunner.app: $([ -d "$B/Developer/Platforms/iPhoneSimulator.platform/Developer/Library/Xcode/Agents/XCTRunner.app" ] && echo present || echo ABSENT)"
  echo "XCTest.framework: $([ -d "$B/Developer/Platforms/iPhoneSimulator.platform/Developer/Library/Frameworks/XCTest.framework" ] && echo present || echo ABSENT)"
  echo "--- darwin-exec ---"
  x86sim tool darwin-exec --help 2>&1 | head -6 || true
  echo "disk=$(df -h / | awk 'NR==2{print $4" free"}')"
} | tee "$EVIDENCE_DIR/00-platform.txt"

# --------------------------------------------------------------------------- #
section "clone + user scripts"
if [ ! -d "$FF/.git" ]; then
  git clone --depth 1 --single-branch --branch main "https://github.com/${FF_REPO}.git" "$FF" 2>&1 | tail -2
  git -C "$FF" fetch --depth 1 origin "$FF_REV" 2>/dev/null | tail -1
  git -C "$FF" -c advice.detachedHead=false checkout -q "$FF_REV"
fi
note "checked_out=$(git -C "$FF" rev-parse HEAD)"
attempt "01-npm-ci" 600 "$FF" npm ci --no-audit --no-fund
attempt "02-npm-build" 600 "$FF" npm run build
note "user-script bundles: $(ls "$FF/firefox-ios/Client/Assets"/*.js 2>/dev/null | wc -l)"

# --------------------------------------------------------------------------- #
section "nimbus-fml: genuine Mozilla binary + darwin-exec adapter"
NIMBUS_LOG="$EVIDENCE_DIR/03-nimbus.log"
: > "$NIMBUS_LOG"
{
  echo "## 0. sanctioned local override (gitignored file the script sources)"
  cat > "$FF/firefox-ios/bin/nimbus-fml-configuration.local.sh" <<'NIMBUSCFG'
# Local developer configuration (gitignored by the app; documented override point).
export AS_VERSION=164.0.20261206050325
NIMBUSCFG
  echo "## 1. Mozilla's own bootstrap (downloads bin/nimbus-fml.sh + config)"
  curl -sSfL --max-time 120 \
    https://raw.githubusercontent.com/mozilla/application-services/main/components/nimbus/ios/scripts/bootstrap.sh \
    | bash -s -- --directory "$FF/firefox-ios/bin" "$FF/firefox-ios/nimbus.fml.yaml" 2>&1 | tail -12
  echo "bootstrap_exit=$?"
  ls -la "$FF/firefox-ios/bin" | head -10
} >> "$NIMBUS_LOG" 2>&1
tail -14 "$NIMBUS_LOG"

# Trigger the script once so it downloads nimbus-fml.zip (it will fail to exec the Mach-O).
(
  cd "$FF/firefox-ios" || exit 1
  env -i HOME="$HOME" PATH="$PATH" PROJECT=Client CONFIGURATION=Debug SOURCE_ROOT="$FF/firefox-ios" \
    timeout 420 bash bin/nimbus-fml.sh --verbose
) >> "$NIMBUS_LOG" 2>&1
echo "first_invocation_exit=$?" >> "$NIMBUS_LOG"

FMLDIR=$(find "$FF/firefox-ios/build/nimbus" -maxdepth 3 -type d -name bin -print -quit 2>/dev/null)
note "FML_DIR=${FMLDIR:-none}"
{
  echo "## 2. downloaded artefacts"
  ls -la "$FMLDIR" 2>&1 | head -10
  if [ -f "$FMLDIR/nimbus-fml.zip" ]; then
    unzip -l "$FMLDIR/nimbus-fml.zip" 2>&1 | head -8
  fi
  if [ -f "$FMLDIR/nimbus-fml" ]; then
    echo "--- Mach-O probe ---"
    file "$FMLDIR/nimbus-fml" 2>&1
    llvm-objdump --macho --universal-headers "$FMLDIR/nimbus-fml" 2>&1 | head -12
  fi
} >> "$NIMBUS_LOG" 2>&1

NIMBUS_OK=no
if [ -n "$FMLDIR" ] && [ -f "$FMLDIR/nimbus-fml" ]; then
  if file "$FMLDIR/nimbus-fml" 2>/dev/null | grep -q "Mach-O"; then
    mv "$FMLDIR/nimbus-fml" "$FMLDIR/nimbus-fml.macho"
    cat > "$FMLDIR/nimbus-fml" <<'WRAP'
#!/usr/bin/env bash
# Execution adapter: run Mozilla's genuine macOS nimbus-fml under x86sim's
# darwin-exec (warm Darling). No logic is reimplemented here.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec x86sim tool darwin-exec "$here/nimbus-fml.macho" "$@"
WRAP
    chmod 755 "$FMLDIR/nimbus-fml"
    {
      echo "## 3. adapter"
      echo "adapter=$FMLDIR/nimbus-fml"
      echo "--- adapters' first call (--version) ---"
      timeout 180 "$FMLDIR/nimbus-fml" --version 2>&1 | tail -8
      echo "version_exit=$?"
    } >> "$NIMBUS_LOG" 2>&1
    if timeout 180 "$FMLDIR/nimbus-fml" --version >/dev/null 2>&1; then NIMBUS_OK=yes; fi
  fi
fi
note "nimbus adapter functional: $NIMBUS_OK"
tail -16 "$NIMBUS_LOG"

# Prove the real build phase now generates Swift sources.
NIMBUS_PHASE_EXIT=""
if [ "$NIMBUS_OK" = "yes" ]; then
  (
    cd "$FF/firefox-ios" || exit 1
    env -i HOME="$HOME" PATH="$PATH" PROJECT=Client CONFIGURATION=Debug SOURCE_ROOT="$FF/firefox-ios" \
      timeout 600 bash bin/nimbus-fml.sh --verbose
  ) >> "$EVIDENCE_DIR/04-nimbus-phase.log" 2>&1
  NIMBUS_PHASE_EXIT=$?
  note "nimbus phase exit=$NIMBUS_PHASE_EXIT"
  ls -la "$FF/firefox-ios/Client/Generated" 2>&1 | head -8 | tee -a "$EVIDENCE_DIR/04-nimbus-phase.log"
fi

# --------------------------------------------------------------------------- #
section "diagnostic: actool --print-asset-tag-combinations shim (#64)"
REAL_ACTOOL="$(command -v actool || true)"
SHIM="$WORK_DIR/actool-shim"
mkdir -p "$SHIM"
if [ -n "$REAL_ACTOOL" ]; then
  cat > "$SHIM/actool" <<SHIMEOF
#!/usr/bin/env bash
# DIAGNOSTIC ONLY: the pinned host actool requires --compile for every mode and
# cannot answer --print-asset-tag-combinations (ios-linux/xtool#64). For this
# diagnostic build we answer that one query with an empty tag dictionary and
# delegate every other invocation to the real tool unchanged.
for a in "\$@"; do
  if [ "\$a" = "--print-asset-tag-combinations" ]; then
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
      '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
      '<plist version="1.0"><dict/></plist>'
    exit 0
  fi
done
exec "$REAL_ACTOOL" "\$@"
SHIMEOF
  chmod 755 "$SHIM/actool"
  export PATH="$SHIM:$PATH"
  note "actool shim installed in front of $REAL_ACTOOL"
fi

section "native xcodebuild (x86sim dev swiftbuild)"
if command -v x86sim >/dev/null 2>&1; then
  timeout 600 x86sim dev setup swiftbuild 2>&1 | tail -10
  export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
fi
xcodebuild -version 2>&1 | head -3 | tee "$EVIDENCE_DIR/05-xcodebuild-version.txt"

attempt "06-xcodebuild-debug" 3300 "$FF" \
  xcodebuild -project firefox-ios/Client.xcodeproj -scheme Fennec \
    -configuration Debug -sdk iphonesimulator \
    -destination "generic/platform=iOS Simulator" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= \
    ENABLE_DEBUG_DYLIB=NO COMPILER_INDEX_STORE_ENABLE=NO \
    build

APP=$(find "$FF" -maxdepth 9 -type d -name 'Client.app' -path '*Debug-iphonesimulator*' -print -quit 2>/dev/null)
note "debug app: ${APP:-none}"
{
  echo "# build outcome"
  echo "debug_rc=$(rc_of 06-xcodebuild-debug)"
  echo "debug_app=${APP:-none}"
  [ -n "$APP" ] && du -sh "$APP" && ls "$APP" | head -20
  echo
  echo "## first errors"
  grep -nE "error:" "$EVIDENCE_DIR/06-xcodebuild-debug.log" | head -12
} > "$EVIDENCE_DIR/06-build-summary.md"
cat "$EVIDENCE_DIR/06-build-summary.md"

# --------------------------------------------------------------------------- #
section "Phase C–E: install / launch / journeys"
if [ -z "$APP" ]; then
  {
    echo "# Runtime: NOT EXECUTED"
    echo "no simulator .app (see 06-build-summary.md)"
  } > "$EVIDENCE_DIR/90-runtime.md"
  cat "$EVIDENCE_DIR/90-runtime.md"
else
  mkdir -p "$EVIDENCE_DIR/runtime"
  X86SIM="${X86SIM_BIN:-$(command -v x86sim || true)}"
  export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$(dirname "$(dirname "$X86SIM")")}"
  export X86SIM_CI_FIDELITY="${QUAL_MODE_HINT:-fast}"
  [ "$X86SIM_CI_FIDELITY" = "2x" ] && X86SIM_CI_FIDELITY=high
  {
    echo "## boot ($(date -u +%T))"
    timeout 2400 bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" prepare 2>&1 | tail -5
    timeout 1800 bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" boot 1 2>&1 | tail -5
  } > "$EVIDENCE_DIR/runtime/boot.log" 2>&1
  DEV=$(grep -oE 'ci-[0-9]+' "$EVIDENCE_DIR/runtime/boot.log" | tail -1)
  note "device=${DEV:-none}"
  if [ -n "$DEV" ]; then
    {
      echo "device=$DEV"
      "$X86SIM" --phone "$DEV" install "$APP" 2>&1; echo "install_exit=$?"
      "$X86SIM" --phone "$DEV" launch "$BUNDLE_ID" 2>&1; echo "launch_exit=$?"
      sleep 12
      "$X86SIM" --phone "$DEV" app-state "$BUNDLE_ID" --json 2>&1
      "$X86SIM" --phone "$DEV" screenshot "$EVIDENCE_DIR/runtime/launched.png" 2>&1 || true
    } > "$EVIDENCE_DIR/runtime/install-launch.txt" 2>&1
    tail -20 "$EVIDENCE_DIR/runtime/install-launch.txt"

    # ui-test-actions session + Firefox feature suite
    python3 "$APP_DIR/fixtures/serve_fixtures.py" --host 0.0.0.0 --port 8765 \
      > "$EVIDENCE_DIR/runtime/fixtures.log" 2>&1 &
    FX=$!
    sleep 2
    export UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$X86SIM"
    export UI_TEST_DEVICE="$DEV" UI_TEST_APP_IDS="$BUNDLE_ID"
    export UI_TEST_APP_INSTALLS="{\"$BUNDLE_ID\":\"$APP\"}"
    export UI_TEST_DEEPLINK_SCHEMES="firefox,fennec" UI_TEST_BASH=/bin/bash
    export UI_TEST_DURATION=60 UI_TEST_MAX_DURATION=90 UI_TEST_STARTUP_TIMEOUT=300
    export UI_TEST_TRANSPORT=local
    export UI_TEST_LAUNCH="x86sim --phone \"$DEV\" launch $BUNDLE_ID"
    export UI_TEST_READY="x86sim --phone \"$DEV\" app-state $BUNDLE_ID --json"
    tok=$(openssl rand -hex 32)
    printf '%s\n' "$tok" > "$EVIDENCE_DIR/runtime/token"
    export UI_TEST_TOKEN_SHA256="$(printf '%s' "$tok" | sha256sum | cut -d' ' -f1)"
    timeout 420 python3 "$UITA_DIR/lifecycle.py" start > "$EVIDENCE_DIR/runtime/session.log" 2>&1
    conn=$(find "$RUNNER_TEMP" -maxdepth 2 -name connection.json -print -quit 2>/dev/null)
    note "connection=${conn:-none}"
    if [ -n "$conn" ]; then
      export UITA_CONNECTION_FILE="$conn" UITA_TOKEN_FILE="$EVIDENCE_DIR/runtime/token"
      export UITA_SDK_DIR="$UITA_DIR" FIXTURE_BASE_URL="http://127.0.0.1:8765"
      timeout 1800 python3 "$APP_DIR/tests/uita_suite.py" --out-dir "$EVIDENCE_DIR/runtime/uita" \
        > "$EVIDENCE_DIR/runtime/uita.log" 2>&1
      tail -60 "$EVIDENCE_DIR/runtime/uita.log"
    fi
    kill "$FX" 2>/dev/null || true
    bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" collect "$EVIDENCE_DIR/runtime/device" \
      >/dev/null 2>&1 || true
    bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" down --delete >/dev/null 2>&1 || true
  fi
fi

# --------------------------------------------------------------------------- #
section "verdict"
{
  echo "# Firefox for iOS — full qualification attempt"
  echo
  echo "| Stage | Result |"
  echo "| --- | --- |"
  echo "| npm ci | $(rc_of 01-npm-ci) |"
  echo "| npm run build | $(rc_of 02-npm-build) |"
  echo "| nimbus adapter | ${NIMBUS_OK} |"
  echo "| nimbus phase | ${NIMBUS_PHASE_EXIT:-not-run} |"
  echo "| xcodebuild Debug | $(rc_of 06-xcodebuild-debug) |"
  echo "| Client.app | ${APP:-none} |"
  echo "| device | ${DEV:-none} |"
  echo "| UITA | $([ -f "$EVIDENCE_DIR/runtime/uita/results.json" ] && echo ran || echo not-run) |"
  echo
  echo "elapsed=$(elapsed)s"
} > "$EVIDENCE_DIR/summary.md"
cat "$EVIDENCE_DIR/summary.md"
exit 0
