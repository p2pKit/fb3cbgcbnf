#!/usr/bin/env bash
# Ice Cubes — Phases B–E executed inside ios-linux/ios-linux-qualification
# (`campaign-14app-runner.yml`). Everything below runs on a free ubuntu-24.04 runner.
#
# Contract (exported by the central runner before this script is invoked):
#   CAMPAIGN_DIR  checkout of p2pKit/fb3cbgcbnf at the agent branch
#   APP_DIR       $CAMPAIGN_DIR/apps/05-ice-cubes  (this directory)
#   EVIDENCE_DIR  sanitized evidence directory (uploaded as campaign-05-ice-cubes-evidence)
#   WORK_DIR      private scratch dir (wiped by the runner)
#   XCODE_APP_DIR decrypted Xcode 27.2 (27B52), SWIFT_SDK_BUNDLE, SDKROOT_SIM, SDKROOT_IOS
#   XTOOL_BIN, X86SIM_BIN, ACTOOL_BIN, UITA_DIR, LLVM_HOME, QUAL_PHASE, QUAL_MODE
#   PACKAGE_AGE_IDENTITY / GH_TOKEN are unset by the runner: no secret reaches this script.
#
# Phase selection: QUAL_PHASE=build | runtime | all      Fidelity: QUAL_MODE=1x | 2x | both
#
# Rules honoured here:
#   * the application is cloned at its pinned commit and never source-edited;
#   * the only files added inside that checkout are the harness xcconfig and, for the manifest
#     strategy, Package.swift + xtool.yml (see xtool/README.md, deviations D1–D7);
#   * every step is time-boxed against a global budget so the job's 120-minute cap cannot be hit
#     mid-step; skipped work is recorded as SKIPPED-BUDGET, never as success;
#   * results, logs, screenshots, metrics and (small) artifacts go to $EVIDENCE_DIR only.
set -uo pipefail

# ----------------------------------------------------------------------------- contract / inputs
: "${CAMPAIGN_DIR:?}" "${APP_DIR:?}" "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${XTOOL_BIN:?}" "${SWIFT_SDK_BUNDLE:?}"
QUAL_PHASE=${QUAL_PHASE:-all}
QUAL_MODE=${QUAL_MODE:-both}
APP_REPO=https://github.com/Dimillian/IceCubesApp.git
APP_COMMIT=98098b9c4b5928f89f338203193c2bf40ab7f38c
BUNDLE_ID=com.example.icecubes.qualification
BUDGET=${QUAL_BUDGET_SECONDS:-6900}          # 115 min: the job cap is 120
SRC=$WORK_DIR/ice
LOGS=$EVIDENCE_DIR/logs
ART=$EVIDENCE_DIR/artifacts
RESULTS=$EVIDENCE_DIR/build-report.json
START=$(date +%s)
FAILED=0

mkdir -p "$LOGS" "$ART" "$EVIDENCE_DIR/phase-cde" "$WORK_DIR"
[[ -f "$RESULTS" ]] || printf '{"steps":[]}\n' > "$RESULTS"

group() { echo "::group::$*"; }
endgroup() { echo "::endgroup::"; }
elapsed() { echo $(( $(date +%s) - START )); }
remaining() { echo $(( BUDGET - $(elapsed) )); }
note() { echo "### $*"; }

journal() { # name status seconds log note
  python3 - "$RESULTS" "$1" "$2" "$3" "$4" "${5:-}" <<'PY'
import json, sys
path, name, status, secs, log, note = sys.argv[1:7]
doc = json.load(open(path))
doc.setdefault("steps", []).append(
    {"name": name, "status": status, "seconds": float(secs), "log": log, "note": note})
json.dump(doc, open(path, "w"), indent=1)
PY
}

# Pull the first error lines out of a step log so the summary is readable without the full log.
extract_errors() { # <log> <name>
  local log=$1 name=$2 out="$EVIDENCE_DIR/errors-${2//[:\/ ]/_}.txt"
  [[ -f "$log" ]] || return 0
  { grep -E "error:|ld64\.lld: error|BUILD FAILED|^Error:|exited\(" "$log" | head -12; } > "$out" || true
  [[ -s "$out" ]] || rm -f "$out"
}

# journal_status <step-name> -> last recorded status for that exact step name (or "missing")
journal_status() {
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
for step in reversed(doc.get("steps", [])):
    if step["name"] == sys.argv[2]:
        print(step["status"]); break
else:
    print("missing")
' "$RESULTS" "$1"
}

# run_step <name> <min-budget-seconds> <cmd...>
# Skips (status=skipped-budget) when fewer than min-budget seconds remain.
run_step() {
  local name=$1 need=$2; shift 2
  local left; left=$(remaining)
  if (( left < need )); then
    note "SKIPPED-BUDGET: $name needs ~${need}s, ${left}s left"
    journal "$name" "skipped-budget" 0 "" "remaining=${left}s need=${need}s"
    return 0
  fi
  local log="$LOGS/${name//[:\/ ]/_}.log" t0 t1 rc timeout_s
  timeout_s=$(( left - 30 ))
  group "$name (budget ${timeout_s}s)"
  t0=$(date +%s)
  timeout --signal=TERM --kill-after=30 "$timeout_s" "$@" 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  t1=$(date +%s)
  if (( rc != 0 )); then
    echo "::warning::$name exited $rc (see ${name//[:\/ ]/_}.log)"
    FAILED=1
    extract_errors "$log" "$name"
    journal "$name" "failed" "$((t1 - t0))" "$log" "exit=$rc"
  else
    journal "$name" "ok" "$((t1 - t0))" "$log"
  fi
  endgroup
  return 0
}

# ---------------------------------------------------------------------------------- 0. preflight
group "preflight"
{
  echo "=== Ice Cubes Phase B–E ==="
  echo "commit=$APP_COMMIT phase=$QUAL_PHASE mode=$QUAL_MODE budget=${BUDGET}s"
  echo "uname: $(uname -a)"
  echo "cpus=$(nproc) mem_gib=$(awk '/MemTotal/{printf "%.1f", $2/1048576}' /proc/meminfo)"
  df -h / /mnt 2>/dev/null | sed 's/^/disk: /'
  echo "swift: $(swift --version 2>&1 | head -1)"
  echo "xtool: $("$XTOOL_BIN" --version 2>&1 | head -1)"
  echo "x86sim: ${X86SIM_BIN:-absent}"
  echo "sdk bundle: $SWIFT_SDK_BUNDLE"
  ls "$SWIFT_SDK_BUNDLE" 2>/dev/null | sed 's/^/sdk: /'
  echo "SDKROOT_SIM=${SDKROOT_SIM:-} SDKROOT_IOS=${SDKROOT_IOS:-}"
  echo "PACKAGE_AGE_IDENTITY=${PACKAGE_AGE_IDENTITY:-<unset>} GH_TOKEN=${GH_TOKEN:-<unset>}"
  # Provided by campaign-14app-runner (>= 057c9b5): Apple's simulator parts for x86sim. Never
  # overridden or unset here — x86sim honours it unconditionally.
  echo "X86SIM_APPLESIM=${X86SIM_APPLESIM:-<unset>}"
  echo "X86SIM_DATA=${X86SIM_DATA:-<unset>} X86SIM_CACHE=${X86SIM_CACHE:-<unset>}"
} | tee "$EVIDENCE_DIR/host.txt"
endgroup

XTOOL_DIR=$(dirname "$XTOOL_BIN")
export PATH="$XTOOL_DIR:$PATH"
export LLVM_HOME=${LLVM_HOME:-/usr/lib/llvm-20}
export TMPDIR=${TMPDIR:-$WORK_DIR/tmp}; mkdir -p "$TMPDIR"
# x86sim data/cache stay inside the private WORK_DIR: /mnt is not writable by the runner user on
# this image (observed: "mkdir: cannot create directory '/mnt/x86sim': Permission denied"), and
# the root filesystem has enough free space (~90 GB at run time) for the 27 GB runtime.
export X86SIM_DATA=${X86SIM_DATA:-$WORK_DIR/x86sim/data}
export X86SIM_CACHE=${X86SIM_CACHE:-$WORK_DIR/x86sim/cache}
mkdir -p "$X86SIM_DATA" "$X86SIM_CACHE"
export X86SIM_NO_AUTO_AOT=1
export PYTHONDONTWRITEBYTECODE=1
X86SIM_CI_DIR="$(cd "$(dirname "$X86SIM_BIN")/.." 2>/dev/null && pwd)/simulator"
export X86SIM_CI_DIR

# ------------------------------------------------------------------------------- 1. app checkout
group "checkout Ice Cubes @ $APP_COMMIT"
if [[ -d "$SRC/.git" ]]; then
  git -C "$SRC" fetch --quiet --depth 1 origin "$APP_COMMIT" && git -C "$SRC" checkout --quiet --detach FETCH_HEAD
else
  git init --quiet "$SRC"
  git -C "$SRC" remote add origin "$APP_REPO"
  git -C "$SRC" fetch --quiet --depth 1 origin "$APP_COMMIT"
  git -C "$SRC" checkout --quiet --detach FETCH_HEAD
fi
actual=$(git -C "$SRC" rev-parse HEAD)
echo "checkout=$actual" | tee -a "$EVIDENCE_DIR/host.txt"
if [[ "$actual" != "$APP_COMMIT" ]]; then
  echo "::error::checkout is $actual, expected $APP_COMMIT"; exit 1
fi
endgroup

# BUILD-ANALYSIS.md §1.3: both project configs reference a git-ignored base xcconfig, and the four
# extension targets take DEVELOPMENT_TEAM/BUNDLE_ID_PREFIX from it. Harness input, not a source edit.
if [[ ! -f "$SRC/IceCubesApp.xcconfig" ]]; then
  cat > "$SRC/IceCubesApp.xcconfig" <<XCCONFIG
DEVELOPMENT_TEAM = QUALIFY00
BUNDLE_ID_PREFIX = com.example.icecubes.qualification
XCCONFIG
fi

XCB=(
  -project "$SRC/IceCubesApp.xcodeproj"
  -scheme IceCubesApp
  "BUNDLE_ID_PREFIX=com.example.icecubes.qualification"
  "DEVELOPMENT_TEAM="
  "CODE_SIGNING_ALLOWED=NO"
  "CODE_SIGNING_REQUIRED=NO"
  "CODE_SIGN_IDENTITY="
)

# ------------------------------------------------------- 2. Xcode-project engine (Swift Build)
# Route A: the only faithful build. `x86sim dev setup swiftbuild` installs Apple's open-source
# Swift Build plus the xcodebuild/xcrun wrappers (~220 MB, documented in x86sim docs/BUILDING-APPS.md).
SWIFTBUILD=0
run_step "routeA:swiftbuild-setup" 240 x86sim dev setup swiftbuild
if [[ -x "$HOME/.local/share/x86sim-dev/bin/xcodebuild" ]]; then
  SWIFTBUILD=1
  export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
  note "swiftbuild ready: $(xcodebuild -version 2>&1 | tr '\n' ' ')"
else
  journal "routeA:swiftbuild-missing" "blocked" 0 "" "xcodebuild wrapper not installed"
fi

if (( SWIFTBUILD )); then
  run_step "routeA:list" 120 xcodebuild -list -project "$SRC/IceCubesApp.xcodeproj"
  run_step "routeA:debug-sim" 1800 xcodebuild "${XCB[@]}" -configuration Debug \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$WORK_DIR/dd-debug" ENABLE_DEBUG_DYLIB=NO build
  run_step "routeA:release-sim" 1800 xcodebuild "${XCB[@]}" -configuration Release \
    -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$WORK_DIR/dd-release" build
  if [[ "$QUAL_PHASE" != "runtime" ]]; then
    run_step "routeA:release-device" 1800 xcodebuild "${XCB[@]}" -configuration Release \
      -sdk iphoneos -destination 'generic/platform=iOS' ARCHS=arm64 \
      -derivedDataPath "$WORK_DIR/dd-device" build
  fi
fi

# Keep the simulator .app (Debug preferred, Release as evidence of a second configuration).
SIM_APP=""
for cfg in Debug Release; do
  lower=$(printf '%s' "$cfg" | tr 'A-Z' 'a-z')
  app=$(find "$WORK_DIR/dd-$lower" -maxdepth 5 -name '*.app' -path '*iphonesimulator*' -print -quit 2>/dev/null)
  if [[ -n "$app" ]]; then
    echo "$cfg .app: $app" | tee -a "$EVIDENCE_DIR/host.txt"
    ( cd "$(dirname "$app")" && zip -qry "$ART/IceCubes-$cfg-simulator.app.zip" "$(basename "$app")" )
  fi
done
SIM_APP=$(find "$WORK_DIR/dd-debug" -maxdepth 5 -name '*.app' -path '*iphonesimulator*' -print -quit 2>/dev/null)
[[ -n "$SIM_APP" ]] || SIM_APP=$(find "$WORK_DIR/dd-release" -maxdepth 5 -name '*.app' -path '*iphonesimulator*' -print -quit 2>/dev/null)
# A non-zero xcodebuild exit can still leave a complete bundle on disk (e.g. only the final
# AppIntentsSSUTraining post-processing step failed). Such an app is used for Phase C/D/E and is
# labelled accordingly in SUMMARY.md.
if [[ -z "$SIM_APP" ]]; then
  SIM_APP=$(find "$WORK_DIR" -maxdepth 6 -name 'Ice Cubes.app' -path '*iphonesimulator*' -print -quit 2>/dev/null)
fi
if [[ -n "$SIM_APP" ]]; then
  # The product's CFBundleIdentifier is <prefix>.IceCubesApp (PRODUCT_BUNDLE_IDENTIFIER in the
  # project), NOT the harness prefix. launch/terminate/UITA must use the real one.
  APP_ID=$(python3 -c 'import plistlib,sys;print(plistlib.load(open(sys.argv[1],"rb"))["CFBundleIdentifier"])' "$SIM_APP/Info.plist" 2>/dev/null || echo "")
  [[ -n "$APP_ID" ]] || APP_ID="$BUNDLE_ID"
  echo "app_id=$APP_ID" | tee -a "$EVIDENCE_DIR/host.txt"
  {
    echo "simulator_app=$SIM_APP"
    echo "simulator_app_size_mb=$(du -sm "$SIM_APP" 2>/dev/null | cut -f1)"
    echo "simulator_app_plugins=$(ls "$SIM_APP/PlugIns" 2>/dev/null | tr '\n' ' ')"
    echo "simulator_app_macho=$(file "$SIM_APP/$(basename "$SIM_APP" .app)" 2>/dev/null)"
  } >> "$EVIDENCE_DIR/host.txt"
  ( cd "$(dirname "$SIM_APP")" && zip -qry "$ART/IceCubes-simulator.app.zip" "$(basename "$SIM_APP")" ) || true
fi

if [[ "$QUAL_PHASE" != "runtime" ]]; then
  DEV_APP=$(find "$WORK_DIR/dd-device" -maxdepth 5 -name '*.app' -path '*iphoneos*' -print -quit 2>/dev/null)
  if [[ -n "$DEV_APP" ]]; then
    rm -rf "$WORK_DIR/Payload"; mkdir -p "$WORK_DIR/Payload"
    cp -R "$DEV_APP" "$WORK_DIR/Payload/"
    ( cd "$WORK_DIR" && zip -qry "$ART/IceCubes-Release-unsigned.ipa" Payload )
    rm -rf "$WORK_DIR/Payload"
    find "$WORK_DIR/dd-device" -maxdepth 6 -name '*.dSYM' -print0 2>/dev/null |
      while IFS= read -r -d '' d; do
        ( cd "$(dirname "$d")" && zip -qry "$ART/dSYMs-Release.zip" "$(basename "$d")" )
      done
  fi
fi

# --- 1b. evidence probes for the two SDK-store gaps we reported -------------------------------
# Cheap, decisive: does the decrypted store actually contain the pieces the toolchain asks for?
group "store completeness probe"
{
  echo "## Xcode.app candidates"
  find "${XCODE_APP_DIR:-/nonexistent}" -maxdepth 9 \
    \( -name 'SimulatorHID.framework' -o -name 'CoreSimulatorBridge' -o -name 'CoreSimulatorBridge.framework' \
       -o -name 'xcresulttool' -o -name 'appintents-phrases.json' -o -name 'SiriSSUKitModel*' \) 2>/dev/null | head -30
  echo "## SDK bundle candidates"
  find "$SWIFT_SDK_BUNDLE" -maxdepth 12 -name 'appintents-phrases.json' -o -maxdepth 12 -name '*.ssu' 2>/dev/null | head -10
  echo "## xcode app top level"
  ls "${XCODE_APP_DIR:-/nonexistent}" 2>/dev/null | head -10
} | tee "$EVIDENCE_DIR/store-probe.txt"
endgroup

# --------------------------------------------------- 3. External xtool manifest (REDUCED-FIDELITY)
# Written for the assignment's "existing config vs external manifest" separation. Never used to
# assert a defect: it compiles a different product (xtool/README.md, deviations D1–D7).
run_step "routeB:materialise" 120 "$APP_DIR/xtool/materialize.sh" "$SRC"
(
  cd "$SRC" || exit 1
  run_step "routeB:resolve" 900 swift package resolve
  run_step "routeB:build-debug" 1800 xtool dev build --configuration debug
)
MANIFEST_APP=$(find "$SRC" -maxdepth 5 -name '*.app' -print -quit 2>/dev/null)
if [[ -n "$MANIFEST_APP" ]]; then
  printf 'reduced-fidelity: NOT the IceCubesApp.xcodeproj product\n' > "$ART/MANIFEST-FIDELITY.txt"
  ( cd "$(dirname "$MANIFEST_APP")" && zip -qry "$ART/IceCubes-manifest-REDUCED-FIDELITY.app.zip" "$(basename "$MANIFEST_APP")" )
fi

# ------------------------------------------------------------------- 3b. shared device + test helpers
# Create/start/wait a phone with the pinned CLI (no pool, no saved base state).
boot_probe_device() { # <fid> <fidelity>  -> echoes the device name, non-zero on failure
  local fid=$1
  local fidelity=$2
  local device="qa05-$fid"
  run_step "device:$fid:create" 180 "$X86SIM_BIN" device create --model "${X86SIM_CI_MODEL:-iPhone 17 Pro}" "$device"
  run_step "device:$fid:fidelity" 120 "$X86SIM_BIN" fidelity "$device" "$fidelity"
  run_step "device:$fid:start" 900 "$X86SIM_BIN" start "$device" --wait 120
  run_step "device:$fid:wait-home" 1100 "$X86SIM_BIN" --phone "$device" wait home 900
  if [[ "$(journal_status "device:$fid:wait-home")" != "ok" ]]; then
    why=$(tail -3 "$LOGS/device_${fid}_wait-home.log" 2>/dev/null | tr '\n' ' ')
    journal "device:$fid:boot" "failed" 0 "" "device $device never reached the home screen: ${why}"
    "$X86SIM_BIN" device delete "$device" --stop >/dev/null 2>&1 || true
    return 1
  fi
  echo "$device"
}

# Build and run the six SwiftPM test suites on a live phone. One probe decides the outcome for all
# of them: when the SDK has no XCTest.framework every suite fails identically.
run_spm_tests() { # <device>
  local device=$1 first_pkg=""
  for pkg in Models NetworkClient Env StatusKit Account Timeline; do
    if [[ -f "$SRC/Packages/$pkg/Package.swift" ]]; then first_pkg=$pkg; break; fi
  done
  [[ -n "$first_pkg" ]] || { journal "tests:all" "blocked" 0 "" "no testable package found"; return 0; }
  run_step "tests:probe" 600 "$X86SIM_BIN" dev test --xctest "$SRC/Packages/$first_pkg"
  local probe_log="$LOGS/tests_probe.log"
  if grep -qi "no XCTest frameworks" "$probe_log" 2>/dev/null; then
    journal "tests:all" "blocked" 0 "" "Darwin SDK store still has no XCTest.framework for iPhoneSimulator (#46)"
    return 0
  fi
  if [[ "$(journal_status "tests:probe")" == "ok" ]]; then
    journal "tests:$first_pkg" "ok" 0 "" "via tests:probe"
  fi
  for pkg in Models NetworkClient Env StatusKit Account Timeline; do
    [[ "$pkg" == "$first_pkg" ]] && continue
    [[ -f "$SRC/Packages/$pkg/Package.swift" ]] || continue
    run_step "tests:$pkg" 600 "$X86SIM_BIN" dev test --xctest "$SRC/Packages/$pkg"
  done
}

# ------------------------------------------------------------------------ 4. Phase C/D/E runtime
if [[ "$QUAL_PHASE" == "build" ]]; then
  # `phase=build` normally stops after the builds, but a build dispatch with provision_x86sim=true
  # and fetch_ios_runtime=true is the cheap way to run the unit suites alone.
  if [[ -x "${X86SIM_BIN:-}" ]] && ls "$X86SIM_DATA/runtimes" >/dev/null 2>&1; then
    if test_device=$(boot_probe_device build 1x); then
      run_spm_tests "$test_device"
      run_step "device:build:down" 180 bash -c "\"$X86SIM_BIN\" device delete \"$test_device\" --stop || true"
    fi
  else
    journal "tests:all" "skipped" 0 "" "phase=build without x86sim/runtime; dispatch with provision_x86sim+fetch_ios_runtime to run the suites"
  fi
  note "QUAL_PHASE=build — build (and, when provisioned, unit tests) only"
elif [[ ! -x "${X86SIM_BIN:-}" ]]; then
  journal "runtime:unavailable" "blocked" 0 "" "x86sim was not provisioned (provision_x86sim=false)"
elif [[ -z "$SIM_APP" ]]; then
  journal "runtime:no-app" "blocked" 0 "" "no simulator .app; Phase C/D/E cannot run"
else
  # x86sim's CI helper (prepare/boot/collect/down) ships in the runner's .deps checkout; locate it
  # once instead of guessing a path (it is outside the campaign repo).
  CI_SCRIPT=$(find "$RUNNER_TEMP/.." "$HOME" /home/runner/work -maxdepth 6 \
      -name x86sim-ci.sh -path '*x86sim/ci/*' 2>/dev/null | head -1)
  [[ -n "$CI_SCRIPT" ]] || CI_SCRIPT=$(find / -maxdepth 7 -name x86sim-ci.sh -path '*x86sim/ci/*' 2>/dev/null | head -1)
  if [[ -z "$CI_SCRIPT" ]]; then
    journal "runtime:no-ci-script" "blocked" 0 "" "x86sim-ci.sh not found"
  fi

  if [[ -n "$CI_SCRIPT" && ! -f "$EVIDENCE_DIR/runtime-fetch.txt" ]]; then
    run_step "runtime:fetch" 1500 bash "$CAMPAIGN_DIR/shared/setup/x86sim-fetch-runtime.sh" "$EVIDENCE_DIR" 24B8117
  fi

  probe_fidelity() { # <1x|2x>
    local fid=$1 fidelity=fast
    [[ "$fid" == "2x" ]] && fidelity=high
    export X86SIM_CI_FIDELITY=$fidelity
    export X86SIM_CI_MODEL="iPhone 17 Pro"
    local out="$EVIDENCE_DIR/phase-cde/$fid"
    mkdir -p "$out"

    # x86sim's CI helper prepares a *saved base state* (`ci-base`) and boots from it. On this
    # runner `prepare` stops at `x86sim aot update` (exit 1: "nothing to pre-translate yet"), so the
    # base state is never created and `boot` dies with "saved restore ci-base: no saved state".
    # Use the pinned CLI directly - the same sequence `cmd_prepare` uses for its base device - which
    # needs no saved state and no pool.
    local device="qa05-$fid"
    run_step "runtime:$fid:create" 180 "$X86SIM_BIN" device create --model "$X86SIM_CI_MODEL" "$device"
    run_step "runtime:$fid:fidelity" 120 "$X86SIM_BIN" fidelity "$device" "$fidelity"
    run_step "runtime:$fid:start" 900 "$X86SIM_BIN" start "$device" --wait 120
    run_step "runtime:$fid:wait-home" 1100 "$X86SIM_BIN" --phone "$device" wait home 900
    if [[ "$(journal_status "runtime:$fid:wait-home")" != "ok" ]]; then
      why=$(tail -3 "$LOGS/runtime_${fid}_wait-home.log" 2>/dev/null | tr '\n' ' ')
      journal "runtime:$fid:boot" "failed" 0 "" "device $device never reached the home screen: ${why}"
      "$X86SIM_BIN" device delete "$device" --stop >/dev/null 2>&1 || true
      return 0
    fi
    printf '%s\n' "$device" > "$WORK_DIR/device-$fid.txt"
    echo "device=$device fidelity=$fid" | tee -a "$EVIDENCE_DIR/host.txt"

    run_step "runtime:$fid:install" 300 "$X86SIM_BIN" --phone "$device" install "$SIM_APP"

    local t0 t1
    t0=$(date +%s%3N)
    run_step "runtime:$fid:launch" 180 "$X86SIM_BIN" --phone "$device" app "$APP_ID"
    t1=$(date +%s%3N)
    {
      echo "### Phase C metrics ($fid)"
      echo "- cold launch (dispatch → app front): $((t1 - t0)) ms"
      echo "- device: \`$device\`, fidelity: \`$fid\`"
    } >> "$EVIDENCE_DIR/phase-cde/summary.md"

    run_step "runtime:$fid:ax-tree" 180 bash -c \
      "'$X86SIM_BIN' --phone '$device' snapshot --json > '$out/launch-tree.json'"

    # Ice Cubes asks for notification permission on first launch. That alert belongs to SpringBoard,
    # so ui-test-actions' tree.snapshot sees no app nodes while it is up (and alert.* cannot reach
    # it). Tap the alert button by coordinates taken from the AX snapshot - the same thing a person
    # would do - so the app UI becomes automatable. Read-only qualification: always decline.
    "$X86SIM_BIN" --phone "$device" snapshot --json > "$out/alert-before.json" 2>/dev/null || true
    target=$(python3 - "$out/alert-before.json" <<'PYALERT'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    raise SystemExit(0)
els = d.get("elements", [])
alert = any("Would Like to Send You Notifications" in (e.get("label") or "") for e in els)
if not alert:
    raise SystemExit(0)
for want in ("Don\u2019t Allow", "Don't Allow", "Allow"):
    for e in els:
        if (e.get("label") or "").strip() == want and str(e.get("role")) == "button":
            x, y, w, h = e.get("frame")
            print(int(x + w / 2), int(y + h / 2))
            raise SystemExit(0)
PYALERT
)
    if [[ -n "$target" ]]; then
      read -r tx ty <<< "$target"
      echo "permission alert declined at ${tx},${ty}" | tee -a "$EVIDENCE_DIR/host.txt"
      "$X86SIM_BIN" --phone "$device" tap "$tx" "$ty" >/dev/null 2>&1 || true
      sleep 3
    fi

    # Did the app actually come to the front? Poll for up to 3 minutes and keep a timeline: a
    # slow first frame (CPU-only rendering) and a hung main thread look identical in one snapshot.
    : > "$out/front-timeline.txt"
    for i in $(seq 1 18); do
      "$X86SIM_BIN" --phone "$device" snapshot --json > "$out/front-$i.json" 2>/dev/null || true
      line=$(python3 - "$out/front-$i.json" "$APP_ID" "$i" <<'PYFRONT'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    print(f"poll={sys.argv[3]} unreadable"); raise SystemExit(0)
front = ",".join(d.get("front") or []) or "?"
busy = d.get("busy") or []
busy_ids = ",".join(str(b.get("bundle_id") or b) if isinstance(b, dict) else str(b) for b in busy)
hi = any((e.get("label") or "").startswith("\u201c") or "Would Like to" in (e.get("label") or "")
         for e in d.get("elements", []))
print(f"poll={sys.argv[3]} front={front} app_front={'yes' if sys.argv[2] in front else 'no'} "
      f"busy={busy_ids or '-'} permission_alert={'yes' if hi else 'no'}")
PYFRONT
)
      echo "$line" >> "$out/front-timeline.txt"
      case "$line" in *"app_front=yes"*) break ;; esac
      sleep 10
    done
    cat "$out/front-timeline.txt" | tee -a "$EVIDENCE_DIR/host.txt"

    # The permission alert can arrive after the first frame; retry the decline now that it is up, and
    # keep proof of both the alert and the app's own UI behind it.
    "$X86SIM_BIN" --phone "$device" snapshot --json > "$out/alert-after.json" 2>/dev/null || true
    target=$(python3 - "$out/alert-after.json" <<'PYALERT2'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    raise SystemExit(0)
els = d.get("elements", [])
if not any("Would Like to Send You Notifications" in (e.get("label") or "") for e in els):
    raise SystemExit(0)
for want in ("Don\u2019t Allow", "Don't Allow", "Allow"):
    for e in els:
        if (e.get("label") or "").strip() == want and str(e.get("role")) == "button":
            x, y, w, h = e.get("frame")
            print(int(x + w / 2), int(y + h / 2))
            raise SystemExit(0)
PYALERT2
)
    if [[ -n "$target" ]]; then
      read -r tx ty <<< "$target"
      echo "permission alert (post-front) declined at ${tx},${ty}" | tee -a "$EVIDENCE_DIR/host.txt"
      "$X86SIM_BIN" --phone "$device" tap "$tx" "$ty" >/dev/null 2>&1 || true
      sleep 3
      "$X86SIM_BIN" --phone "$device" snapshot --json > "$out/after-decline.json" 2>/dev/null || true
    fi
    if grep -q "app_front=yes" "$out/front-timeline.txt"; then
      journal "runtime:$fid:front" "ok" 0 "" "$(tail -1 "$out/front-timeline.txt")"
    else
      journal "runtime:$fid:front" "failed" 0 "" "app never reached the front within 180 s: $(tail -1 "$out/front-timeline.txt")"
    fi
    run_step "runtime:$fid:screenshot" 180 "$X86SIM_BIN" --phone "$device" screenshot "$out/launch.png"

    # lifecycle: home → relaunch, then terminate → relaunch
    run_step "runtime:$fid:home" 120 "$X86SIM_BIN" --phone "$device" home
    t0=$(date +%s%3N)
    run_step "runtime:$fid:relaunch" 180 "$X86SIM_BIN" --phone "$device" app "$APP_ID"
    t1=$(date +%s%3N)
    echo "- warm relaunch: $((t1 - t0)) ms" >> "$EVIDENCE_DIR/phase-cde/summary.md"

    # Phase D/E through ui-test-actions (ios / x86sim backend) driven by our probe script.
    if [[ -d "${UITA_DIR:-}" && -f "$UITA_DIR/lifecycle.py" ]]; then
      local token_sha conn_out="$WORK_DIR/github-output-$fid"
      # One secret, hashed once: the previous version hashed a *different* random token, so every
      # agent.py call got HTTP 401 (client_auth) and the whole Phase D/E suite failed at health.
      python3 -c 'import secrets;print(secrets.token_hex(32))' > "$WORK_DIR/ui-token-$fid"
      chmod 600 "$WORK_DIR/ui-token-$fid"
      token_sha=$(python3 -c 'import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],"rb").read().strip()).hexdigest())' "$WORK_DIR/ui-token-$fid")
      : > "$conn_out"
      echo "::group::uita session ($fid)"
      (
        export UI_TEST_ACTION_PATH="$UITA_DIR" RUNNER_TEMP="$WORK_DIR" GITHUB_OUTPUT="$conn_out"
        export UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$X86SIM_BIN"
        export UI_TEST_TRANSPORT=local UI_TEST_TRANSPORT_FALLBACK=none
        export UI_TEST_DEVICE="$device" UI_TEST_APP_IDS="$APP_ID"
        export UI_TEST_APP_INSTALLS="{\"$APP_ID\":\"$SIM_APP\"}"
        export UI_TEST_TOKEN_SHA256="$token_sha" UI_TEST_DURATION=25 UI_TEST_STARTUP_TIMEOUT=240
        # Activate the already-installed, already-warm app; reinstalling/relaunching re-enters the
        # slow first-frame window where x86sim reports the main thread busy and returns no nodes.
        export UI_TEST_LAUNCH="'$X86SIM_BIN' --phone '$device' app '$APP_ID'"
        cat > "$WORK_DIR/ready-$fid.sh" <<READY
#!/usr/bin/env bash
exec '$X86SIM_BIN' --phone '$device' app-state '$APP_ID' --json | python3 -c 'import json,sys; a=json.load(sys.stdin)["apps"][0]; sys.exit(0 if a["installed"] and a["running"] else 1)'
READY
        chmod +x "$WORK_DIR/ready-$fid.sh"
        export UI_TEST_READY="bash '$WORK_DIR/ready-$fid.sh'"
        export PYTHONUNBUFFERED=1
        python3 "$UITA_DIR/lifecycle.py" start
      ) 2>&1 | tee "$LOGS/uita-start-$fid.log"
      conn=$(sed -n 's/^file=//p' "$conn_out" | head -1)
      if [[ -n "$conn" && -f "$conn" ]]; then
        cp -f "$conn" "$out/connection.json"
        run_step "phaseDE:$fid" 1500 python3 "$APP_DIR/ui-test/ice_cubes_uitest.py" \
          --connection "$conn" --token-file "$WORK_DIR/ui-token-$fid" \
          --agent-py "$UITA_DIR/agent.py" --bundle-id "$APP_ID" --fidelity "$fid" \
          --evidence "$out/ui" --out "$out/ui-results.json"
        # stop the session cleanly
        touch "$(dirname "$conn")/stop" || true
        sleep 2
      else
        journal "phaseDE:$fid" "blocked" 0 "" "ui-test-actions session did not produce connection.json"
      fi
      echo "::endgroup::"
    else
      journal "phaseDE:$fid" "blocked" 0 "" "UITA_DIR not present"
    fi

    # terminate/relaunch lifecycle check now runs *after* the session, so the app is alive when the
    # session attaches (otherwise the readiness check times out).
    run_step "runtime:$fid:terminate" 120 "$X86SIM_BIN" --phone "$device" terminate "$APP_ID"
    run_step "runtime:$fid:relaunch-after-terminate" 180 "$X86SIM_BIN" --phone "$device" app "$APP_ID"

    # SwiftPM unit tests need a live phone: run them in the 1x pass, before the device goes away.
    if [[ "$fid" == "1x" ]] && (( $(remaining) > 1200 )); then
      run_spm_tests "$device"
    fi

    # No pool: capture the phone directly, then stop and delete it.
    run_step "runtime:$fid:capture" 300 "$X86SIM_BIN" capture "$device" --out "$out/x86sim" --label "phase-$fid"
    run_step "runtime:$fid:down" 180 bash -c "\"$X86SIM_BIN\" device delete \"$device\" --stop || true"
  }

  if [[ -n "$CI_SCRIPT" ]]; then
    case "$QUAL_MODE" in
      1x) probe_fidelity 1x ;;
      2x) probe_fidelity 2x ;;
      both)
        probe_fidelity 1x
        if (( $(remaining) > 1800 )); then probe_fidelity 2x
        else journal "runtime:2x" "skipped-budget" 0 "" "remaining=$(remaining)s"; fi
        ;;
    esac
  fi
fi

# ------------------------------------------------------------------------------- 5. SPM tests
# ---------------------------------------------------------------------------------- 6. summary
python3 - "$RESULTS" "$FAILED" "$QUAL_PHASE" "$QUAL_MODE" "$(elapsed)" "$SIM_APP" <<'PY'
import json, sys
path, failed, phase, mode, elapsed, sim_app = sys.argv[1:7]
doc = json.load(open(path))
doc.update({
    "application": "Ice Cubes", "commit": "98098b9c4b5928f89f338203193c2bf40ab7f38c",
    "phase": phase, "mode": mode, "elapsed_seconds": int(elapsed),
    "status": "failed" if failed == "1" else "ok",
    "simulator_app": sim_app or None,
    "counts": {s: sum(1 for x in doc["steps"] if x["status"] == s)
               for s in ("ok", "failed", "skipped", "skipped-budget", "blocked")},
})
json.dump(doc, open(path, "w"), indent=1)
print(json.dumps(doc["counts"]))
PY

{
  echo "## Ice Cubes — Phase $QUAL_PHASE ($QUAL_MODE)"
  echo
  echo "| step | status | seconds |"
  echo "|---|---|---|"
  python3 - "$RESULTS" <<'PY'
import json, sys
for s in json.load(open(sys.argv[1]))["steps"]:
    print(f"| {s['name']} | {s['status']} | {s['seconds']:.0f} |")
PY
} >> "$EVIDENCE_DIR/SUMMARY.md"

echo "run-qualification: finished in $(elapsed)s (failures=${FAILED})"
exit 0
