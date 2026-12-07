#!/usr/bin/env bash
# Firefox for iOS — real Phase B empirical build qualification.
#
# Executed by ios-linux/ios-linux-qualification/.github/workflows/campaign-14app-runner.yml
# after the runner has provisioned pinned xtool (4af76c88), x86sim (0b82626e6),
# actool, ui-test-actions (eb4aa111) and the decrypted Xcode 27.2 (27B52) slim
# Swift SDK — with PACKAGE_AGE_IDENTITY and GH_TOKEN already unset.
#
# Contract (see BASELINE.md §3):
#   $CAMPAIGN_DIR  checkout of p2pKit/fb3cbgcbnf at $AGENT_BRANCH
#   $APP_DIR       $CAMPAIGN_DIR/apps/08-firefox-ios
#   $EVIDENCE_DIR  collected and uploaded as campaign-08-firefox-ios-evidence
#   $WORK_DIR      private scratch (wiped by the runner)
#   $XTOOL_BIN $X86SIM_BIN $ACTOOL_BIN $UITA_DIR $SWIFT_SDK_BUNDLE
#   $SDKROOT_SIM $SDKROOT_IOS $LLVM_HOME $XCODE_APP_DIR
#   QUAL_PHASE=build|runtime|all   QUAL_MODE=1x|2x|both
#
# Strictly read-only with respect to the application: the app is cloned into
# $WORK_DIR and nothing is patched, stubbed or excluded to make a build pass.

set -uo pipefail

FF_REPO="mozilla-mobile/firefox-ios"
FF_REV="8b3f186d830e52ffa9f2582f00f427d9dff06450"
BUNDLE_ID="org.mozilla.ios.Fennec"

EVIDENCE_DIR="${EVIDENCE_DIR:?EVIDENCE_DIR must be set by the campaign runner}"
WORK_DIR="${WORK_DIR:?WORK_DIR must be set by the campaign runner}"
APP_DIR="${APP_DIR:?APP_DIR must be set by the campaign runner}"
QUAL_PHASE="${QUAL_PHASE:-build}"
QUAL_MODE="${QUAL_MODE:-both}"
SDK_TRIPLE="arm64-apple-ios-simulator"

FF="$WORK_DIR/firefox-ios"
SCHEMA_DIR="$WORK_DIR/ff-schema"
START_EPOCH=$(date +%s)
DEADLINE_EPOCH=$(( START_EPOCH + 100 * 60 ))

mkdir -p "$EVIDENCE_DIR"
exec > >(tee -a "$EVIDENCE_DIR/run-qualification.console.log") 2>&1

section() { printf '\n===== %s =====\n' "$*"; }
note()    { printf -- '-- %s\n' "$*"; }
elapsed() { echo $(( $(date +%s) - START_EPOCH )); }
out_of_time() { (( $(date +%s) > DEADLINE_EPOCH )); }

# --------------------------------------------------------------------------- #
# environment
# --------------------------------------------------------------------------- #
section "environment ($(date -u +%FT%TZ))"
{
  echo "agent_branch=${AGENT_BRANCH:-unknown}"
  echo "app_slug=${APP_SLUG:-unknown}"
  echo "phase=${QUAL_PHASE} mode=${QUAL_MODE}"
  echo "firefox_revision=${FF_REV}"
  echo "runner=$(uname -srm)"
  echo "cpus=$(nproc)"
  echo "memory_mib=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo)"
  echo "swift=$(swift --version 2>&1 | head -2 | tr '\n' ' ')"
  echo "clang=$("${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang" --version 2>&1 | head -1)"
  echo "xtool_bin=${XTOOL_BIN:-unset}"
  echo "x86sim_bin=${X86SIM_BIN:-unset}"
  echo "actool_bin=${ACTOOL_BIN:-unset}"
  echo "uita_dir=${UITA_DIR:-unset}"
  echo "swift_sdk_bundle=${SWIFT_SDK_BUNDLE:-unset}"
  echo "sdkroot_sim=${SDKROOT_SIM:-unset}"
  echo "sdkroot_ios=${SDKROOT_IOS:-unset}"
  echo "xcode_app_dir_present=$([ -d "${XCODE_APP_DIR:-/nonexistent}" ] && echo yes || echo no)"
  echo "disk_root=$(df -h / | awk 'NR==2{print $4" free of "$2}')"
  echo "disk_work=$(df -h "$WORK_DIR" | awk 'NR==2{print $4" free of "$2}')"
} | tee "$EVIDENCE_DIR/00-environment.txt"

section "pinned tool identity"
{
  echo "--- xtool --help (head) ---"
  xtool --help 2>&1 | head -20
  echo "--- xtool sdk status ---"
  xtool sdk status 2>&1 || true
  echo "--- swift sdk list ---"
  swift sdk list 2>&1 || true
  echo "--- sdk bundle targets ---"
  if [ -f "${SWIFT_SDK_BUNDLE:-/nonexistent}/swift-sdk.json" ]; then
    python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps({k:d.get(k) for k in ("schemaVersion","swiftCompilerVersion","targetTriples")},indent=2)[:2000])' \
      "$SWIFT_SDK_BUNDLE/swift-sdk.json"
  fi
} | tee "$EVIDENCE_DIR/00-toolchain.txt"

# --------------------------------------------------------------------------- #
# helper: run one attempt with wall time, peak RSS, hard timeout, log capture
# --------------------------------------------------------------------------- #
TIMEBIN=""
[ -x /usr/bin/time ] && TIMEBIN=/usr/bin/time
note "GNU time available: ${TIMEBIN:-no (wall-clock fallback)}"

record_attempt() {  # record_attempt <id> <timeout_seconds> <workdir> <command...>
  local id=$1 limit=$2 wd=$3; shift 3
  local log="$EVIDENCE_DIR/$id.log" tlog="$EVIDENCE_DIR/$id.time"
  local t0 t1 wall rc rss=""
  section "$id (timeout ${limit}s)"
  note "workdir=$wd"
  note "command=$*"
  : > "$log"; : > "$tlog"
  t0=$(date +%s%N)
  if [ -n "$TIMEBIN" ]; then
    (
      cd "$wd" || exit 111
      "$TIMEBIN" -v -o "$tlog.gnu" timeout --signal=TERM --kill-after=30 "$limit" "$@" >> "$log" 2>&1
      echo "exit_code=$?" >> "$log"
    )
  else
    (
      cd "$wd" || exit 111
      timeout --signal=TERM --kill-after=30 "$limit" "$@" >> "$log" 2>&1
      echo "exit_code=$?" >> "$log"
    )
  fi
  t1=$(date +%s%N)
  wall=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f", (b-a)/1000000000}')
  rc=$(tail -1 "$log" 2>/dev/null | sed -n 's/^exit_code=//p')
  if [ -f "$tlog.gnu" ]; then
    grep -E 'Maximum resident set size' "$tlog.gnu" | sed 's/.*: *//' | awk '{printf "peak_rss_mib=%.1f\n", $1/1024}' >> "$tlog"
    cp "$tlog.gnu" "$tlog.full" 2>/dev/null || true
    rm -f "$tlog.gnu"
  fi
  { echo "wall_seconds=$wall"; echo "exit_code=$rc"; } >> "$tlog"
  note "$id finished rc=${rc:-unknown} in ${wall}s"
  grep 'peak_rss_mib=' "$tlog" | sed 's/^/  /'
  if [ "${rc:-1}" != "0" ]; then
    {
      echo "# $id — first failure"
      echo
      echo "command: $* (cwd $wd), exit ${rc:-unknown}, wall ${wall}s"
      echo
      echo "## first error line"
      echo '```'
      grep -m1 -E '(error|fatal error):|Error:|Could not find|no such module|undefined symbol' "$log" || echo "(no error-looking line)"
      echo '```'
      echo
      echo "## 16 lines of context around it"
      echo '```'
      line=$(grep -n -m1 -E 'error|Error:|fatal error|Could not find|no such module|undefined symbol' "$log" | cut -d: -f1)
      if [ -n "${line:-}" ]; then
        sed -n "$(( line > 4 ? line - 4 : 1 )),$(( line + 12 ))p" "$log"
      fi
      echo '```'
      echo
      echo "## last 25 lines"
      echo '```'
      tail -25 "$log"
      echo '```'
    } > "$EVIDENCE_DIR/$id.first-failure.md"
  fi
  return 0
}

# --------------------------------------------------------------------------- #
# 1. clone the application at the pinned revision
# --------------------------------------------------------------------------- #
section "clone ${FF_REPO}@${FF_REV}"
if [ ! -d "$FF/.git" ]; then
  mkdir -p "$WORK_DIR"
  git clone --depth 1 --single-branch --branch main \
    "https://github.com/${FF_REPO}.git" "$FF" 2>&1 | tail -3
  if [ "$(git -C "$FF" rev-parse HEAD)" != "$FF_REV" ]; then
    git -C "$FF" fetch --depth 1 origin "$FF_REV" 2>&1 | tail -2
  fi
  git -C "$FF" -c advice.detachedHead=false checkout -q "$FF_REV"
fi
actual=$(git -C "$FF" rev-parse HEAD)
note "checked_out=$actual"
[ "$actual" = "$FF_REV" ] || { echo "PIN MISMATCH: $actual != $FF_REV" >&2; }
note "size=$(du -sh "$FF" | cut -f1) files=$(git -C "$FF" ls-files | wc -l)"
{
  echo "checked_out=$actual"
  echo "expected=$FF_REV"
  echo "match=$([ "$actual" = "$FF_REV" ] && echo yes || echo no)"
} > "$EVIDENCE_DIR/01-checkout.txt"

# --------------------------------------------------------------------------- #
# 2. Attempt A — build with the application's existing configuration
# --------------------------------------------------------------------------- #
record_attempt "02-attempt-a-existing-config" 240 "$FF" xtool build -c debug

# --------------------------------------------------------------------------- #
# 3. static import census (explains the failures we are about to observe)
# --------------------------------------------------------------------------- #
section "import census"
{
  echo "# Imported modules and where they come from"
  echo
  echo "## Xcode-target modules imported by the Client sources"
  for m in Shared Storage Account Sync Client BrowserKit Common WebEngine TabDataStore \
           SiteImageView ComponentLibrary ToolbarKit MenuKit Redux OnboardingKit UnifiedSearchKit \
           RustMozillaAppServices Localizations; do
    n=$(grep -rl "^import ${m}\$" "$FF/firefox-ios/Client" 2>/dev/null | wc -l)
    printf '%-24s %5s files\n' "$m" "$n"
  done
  echo
  echo "## Third-party / binary modules imported anywhere in the app tree"
  for m in MozillaAppServices Glean GCDWebServers GCDWebServer Kingfisher Sentry Fuzi Dip SwiftyBeaver \
           SwiftDraw Down KIF MappaMundi X509 Certificates; do
    n=$(grep -rl "^import ${m}\$" "$FF/firefox-ios" 2>/dev/null | wc -l)
    printf '%-24s %5s files\n' "$m" "$n"
  done
  echo
  echo "## Generated-code references that must exist before compiling"
  grep -rhoE "GleanMetrics\.[A-Za-z0-9_.]+" "$FF/firefox-ios/Client" 2>/dev/null | head -5
  echo "NimbusFeatureManifest references: $(grep -rl 'NimbusFeatureManifest' "$FF/firefox-ios/Client" 2>/dev/null | wc -l) files"
  echo "Generated dirs present:"
  for d in Client/Generated Storage/Generated Sync/Generated; do
    printf '  %-22s %s\n' "$d" "$([ -d "$FF/firefox-ios/$d" ] && echo present || echo absent)"
  done
  echo "Webpack user-script bundles present: $(ls "$FF/firefox-ios/Client/Assets"/*.js 2>/dev/null | wc -l) of 11"
} > "$EVIDENCE_DIR/02-import-census.md"
sed -n '1,40p' "$EVIDENCE_DIR/02-import-census.md"

# --------------------------------------------------------------------------- #
# 4. Attempt B — external Option A manifest over the app's own sources
# --------------------------------------------------------------------------- #
section "prepare external manifest"
mkdir -p "$SCHEMA_DIR"
cp "$APP_DIR/xtool.yml" "$SCHEMA_DIR/xtool.yml"
note "manifest: $SCHEMA_DIR/xtool.yml (copied from apps/08-firefox-ios/xtool.yml)"
note "relative source root resolves to $WORK_DIR/firefox-ios"

record_attempt "03-attempt-b-external-manifest" 600 "$SCHEMA_DIR" xtool build -c debug

# --------------------------------------------------------------------------- #
# 5. Attempt C — BrowserKit / WebEngine SwiftPM cross-compile
# --------------------------------------------------------------------------- #
if out_of_time; then
  note "SKIPPING Attempt C: time budget exhausted"
else
  section "resolve BrowserKit package graph"
  (
    cd "$FF/BrowserKit" || exit 1
    /usr/bin/time -v -o "$EVIDENCE_DIR/04-attempt-c-resolve.time" \
      timeout --kill-after=20 600 swift package resolve
  ) > "$EVIDENCE_DIR/04-attempt-c-resolve.log" 2>&1
  echo "resolve_exit=$?" >> "$EVIDENCE_DIR/04-attempt-c-resolve.log"
  tail -15 "$EVIDENCE_DIR/04-attempt-c-resolve.log"

  record_attempt "05-attempt-c-webengine-debug" 1200 "$FF/BrowserKit" \
    swift build --swift-sdk "$SDK_TRIPLE" -c debug --target WebEngine
  if grep -q 'error:.*[Uu]nknown Swift SDK\|unable to find a Swift SDK' "$EVIDENCE_DIR/05-attempt-c-webengine-debug.log" 2>/dev/null; then
    record_attempt "05b-attempt-c-webengine-debug-sdkdarwin" 1200 "$FF/BrowserKit" \
      swift build --swift-sdk darwin -c debug --target WebEngine
  fi
  record_attempt "06-attempt-c-webengine-release" 900 "$FF/BrowserKit" \
    swift build --swift-sdk "$SDK_TRIPLE" -c release --target WebEngine
  # Test bundles are compiled, not executed: running XCTest for an iOS triple on
  # Linux needs a simulator test runner, which the build phase does not provide.
  record_attempt "07-attempt-c-tests-compile" 900 "$FF/BrowserKit" \
    swift build --swift-sdk "$SDK_TRIPLE" -c debug --build-tests --target WebEngineTests
fi

# --------------------------------------------------------------------------- #
# 6. Attempt D — Rust XCFramework consumption (resolve + link)
# --------------------------------------------------------------------------- #
if out_of_time; then
  note "SKIPPING Attempt D: time budget exhausted"
else
  section "Rust artifacts"
  {
    echo "# MozillaRustComponents"
    echo '```'
    grep -nE 'let (focus)?[Cc]hecksum|let version|let (focus)?[Uu]rl' "$FF/MozillaRustComponents/Package.swift"
    echo '```'
    url=$(grep -oE 'https://firefox-ci-tc[^"]+MozillaRustComponents\.xcframework\.zip' "$FF/MozillaRustComponents/Package.swift" | head -1)
    echo "url=$url"
    echo "--- HEAD ---"
    curl -sSIL --max-time 90 "$url" | grep -iE '^HTTP/|^content-length|^content-type'
  } > "$EVIDENCE_DIR/08-attempt-d-artifacts.md" 2>&1
  cat "$EVIDENCE_DIR/08-attempt-d-artifacts.md"

  record_attempt "09-attempt-d-resolve" 900 "$FF/MozillaRustComponents" swift package resolve
  if [ -d "$FF/MozillaRustComponents/.build" ]; then
    du -sh "$FF/MozillaRustComponents/.build" 2>/dev/null | sed 's/^/resolved build dir: /'
    find "$FF/MozillaRustComponents/.build" -maxdepth 4 -name '*.xcframework' -print 2>/dev/null | head -5
  fi
  record_attempt "10-attempt-d2-link-mozillaappservices" 1200 "$FF/MozillaRustComponents" \
    swift build --swift-sdk "$SDK_TRIPLE" -c debug --target MozillaAppServices
  record_attempt "10b-attempt-d2-link-mozillaappservices-release" 900 "$FF/MozillaRustComponents" \
    swift build --swift-sdk "$SDK_TRIPLE" -c release --target MozillaAppServices
fi

# --------------------------------------------------------------------------- #
# 7. Attempt F — Node/webpack user-script pipeline (Linux feasibility)
# --------------------------------------------------------------------------- #
if out_of_time; then
  note "SKIPPING Attempt F: time budget exhausted"
else
  section "Node resource pipeline"
  record_attempt "11-attempt-f-npm-ci" 600 "$FF" npm ci --no-audit --no-fund
  record_attempt "12-attempt-f-npm-build" 600 "$FF" npm run build
  {
    echo "# Webpack outputs after 'npm run build'"
    ls -la "$FF/firefox-ios/Client/Assets"/*.js 2>/dev/null || echo "none produced"
    echo
    echo "expected entry points: 11"
    echo "produced: $(ls "$FF/firefox-ios/Client/Assets"/*.js 2>/dev/null | wc -l)"
    echo
    echo "## translations-engine.worker.js"
    ls -la "$FF/firefox-ios/Client/Assets/translations-engine.worker.js" 2>/dev/null || echo "absent"
  } > "$EVIDENCE_DIR/12-attempt-f-outputs.md"
  cat "$EVIDENCE_DIR/12-attempt-f-outputs.md"
fi

# --------------------------------------------------------------------------- #
# 8. Attempt G — Glean generated-code pipeline (is it Xcode-only?)
# --------------------------------------------------------------------------- #
if out_of_time; then
  note "SKIPPING Attempt G: time budget exhausted"
else
  section "Glean code generation"
  mapfile -t YAMLS < <(
    { find "$FF/firefox-ios/Client/Glean" -name '*.yaml' -print 2>/dev/null
      find "$FF/firefox-ios/Storage" -maxdepth 1 -name 'metrics.yaml' -print 2>/dev/null
    } | sort
  )
  printf 'client yaml inputs: %s\n' "${YAMLS[*]:-none}"
  if (( ${#YAMLS[@]} )); then
    mkdir -p "$WORK_DIR/glean-out"
    record_attempt "13-attempt-g-glean-generate" 600 "$FF/firefox-ios" \
      env PROJECT=Client SOURCE_ROOT="$FF/firefox-ios" CONFIGURATION=Debug ACTION=build \
      bash bin/sdk_generator.sh -g Glean -o "$WORK_DIR/glean-out" "${YAMLS[@]}"
    {
      echo "# Glean generation output"
      echo '```'
      ls -la "$WORK_DIR/glean-out" 2>/dev/null | head -20
      echo '```'
      echo
      echo "generated swift files: $(find "$WORK_DIR/glean-out" -name '*.swift' 2>/dev/null | wc -l)"
      find "$WORK_DIR/glean-out" -name '*.swift' 2>/dev/null | head -10
    } > "$EVIDENCE_DIR/13-attempt-g-outputs.md"
    cat "$EVIDENCE_DIR/13-attempt-g-outputs.md"
  fi
fi

# --------------------------------------------------------------------------- #
# 9. verdict
# --------------------------------------------------------------------------- #
section "verdict"
python3 - "$EVIDENCE_DIR" "$FF" <<'PY'
import json, os, re, sys
from pathlib import Path

evidence = Path(sys.argv[1])
ff = Path(sys.argv[2])

def rc_of(name):
    log = evidence / f"{name}.log"
    if not log.exists():
        return None
    tail = log.read_text(errors="replace").strip().splitlines()
    for line in reversed(tail):
        m = re.match(r"exit_code=(\d+)$", line.strip())
        if m:
            return int(m.group(1))
    return None

def wall_of(name):
    t = evidence / f"{name}.time"
    if not t.exists():
        return None
    text = t.read_text(errors="replace")
    m = re.search(r"^wall_seconds=([0-9.]+)$", text, re.M)
    if m:
        return float(m.group(1))
    m = re.search(r"Elapsed \(wall clock\) time.*?:\s*(\d+):(\d+\.\d+)", text)
    if m:
        return int(m.group(1)) * 60 + float(m.group(2))
    m = re.search(r"Elapsed \(wall clock\) time.*?:\s*(\d+\.\d+)", text)
    return float(m.group(1)) if m else None

def rss_of(name):
    t = evidence / f"{name}.time"
    if not t.exists():
        return None
    text = t.read_text(errors="replace")
    m = re.search(r"^peak_rss_mib=([0-9.]+)$", text, re.M)
    if m:
        return float(m.group(1))
    m = re.search(r"Maximum resident set size \(kbytes\):\s*(\d+)", text)
    return round(int(m.group(1)) / 1024, 1) if m else None

attempts = {}
for name in sorted(p.stem for p in evidence.glob("*.log")):
    attempts[name] = {"exit_code": rc_of(name), "wall_seconds": wall_of(name), "peak_rss_mib": rss_of(name)}

apps = [str(p) for p in ff.rglob("*.app") if p.is_dir() and "iphonesimulator" in str(p)]
bundles = [str(p) for p in ff.rglob("*.js") if p.parent.name == "Assets"]

def status(name):
    a = attempts.get(name)
    if not a or a["exit_code"] is None:
        return "not run"
    return "pass" if a["exit_code"] == 0 else f"fail (exit {a['exit_code']})"

verdict = {
    "application": "Firefox for iOS",
    "revision": "8b3f186d830e52ffa9f2582f00f427d9dff06450",
    "attempts": attempts,
    "attempt_a_existing_config": status("02-attempt-a-existing-config"),
    "attempt_b_external_manifest": status("03-attempt-b-external-manifest"),
    "attempt_c_webengine_debug": status("05-attempt-c-webengine-debug"),
    "attempt_c_webengine_release": status("06-attempt-c-webengine-release"),
    "attempt_c_tests_compile": status("07-attempt-c-tests-compile"),
    "attempt_d_resolve": status("09-attempt-d-resolve"),
    "attempt_d2_link": status("10-attempt-d2-link-mozillaappservices"),
    "attempt_f_npm_build": status("12-attempt-f-npm-build"),
    "attempt_g_glean_generate": status("13-attempt-g-glean-generate"),
    "simulator_apps_produced": apps,
    "webpack_bundles_produced": len(bundles),
    "app_ready": bool(apps),
}
(evidence / "verdict.json").write_text(json.dumps(verdict, indent=2))
print(json.dumps(verdict, indent=2))
PY

{
  echo "# Firefox for iOS — Phase B empirical build qualification"
  echo
  echo "Revision: \`8b3f186d830e52ffa9f2582f00f427d9d06450\`"
  echo
  echo "| Attempt | Exit | Wall (s) | Peak RSS (MiB) |"
  echo "| --- | --- | --- | --- |"
  python3 - "$EVIDENCE_DIR" <<'PY'
import json, sys
from pathlib import Path
v = json.loads((Path(sys.argv[1]) / "verdict.json").read_text())
for name, a in v["attempts"].items():
    print(f"| {name} | {a['exit_code']} | {a['wall_seconds']} | {a['peak_rss_mib']} |")
print()
print(f"Simulator .app produced: **{v['app_ready']}**")
print(f"Webpack bundles produced: **{v['webpack_bundles_produced']}**")
PY
} > "$EVIDENCE_DIR/summary.md"
cat "$EVIDENCE_DIR/summary.md"

# --------------------------------------------------------------------------- #
# 10. Phases C–E — only when a runnable .app exists and the phase allows it
# --------------------------------------------------------------------------- #
APP=$(find "$FF" -maxdepth 6 -type d -name '*.app' -path '*iphonesimulator*' -print -quit 2>/dev/null)
if [ "$QUAL_PHASE" = "build" ] || [ -z "$APP" ]; then
  section "runtime phases not executed"
  {
    echo "# Runtime phases: NOT EXECUTED"
    echo
    if [ "$QUAL_PHASE" = "build" ]; then
      echo "QUAL_PHASE=build: this dispatch requested build qualification only."
    fi
    if [ -z "$APP" ]; then
      echo "No simulator .app was produced by the build attempts, so x86sim install/launch,"
      echo "ui-test-actions feature qualification and 1x/2x performance runs have no input."
    fi
    echo
    echo "Evidence for the build block: see 02-attempt-a*, 03-attempt-b* and verdict.json."
  } > "$EVIDENCE_DIR/90-runtime-status.md"
  cat "$EVIDENCE_DIR/90-runtime-status.md"
else
  section "runtime: $APP"
  X86SIM="${X86SIM_BIN:-$(command -v x86sim || true)}"
  if [ -z "$X86SIM" ] || [ ! -x "$X86SIM" ]; then
    note "x86sim not provisioned in this dispatch; runtime phase skipped"
    echo "# Runtime skipped: x86sim was not provisioned" > "$EVIDENCE_DIR/90-runtime-status.md"
  else
    mkdir -p "$EVIDENCE_DIR/runtime"
    export X86SIM_DATA="${X86SIM_DATA:-/mnt/x86sim/data}"
    export X86SIM_CACHE="${X86SIM_CACHE:-/mnt/x86sim/cache}"
    export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$(dirname "$(dirname "$X86SIM")")}"

    if [ "$QUAL_MODE" = "2x" ]; then fidelity=high; else fidelity=fast; fi
    X86SIM_CI_FIDELITY="$fidelity" bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" prepare \
      > "$EVIDENCE_DIR/runtime/prepare.log" 2>&1 || true
    X86SIM_CI_FIDELITY="$fidelity" bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" boot 1 \
      > "$EVIDENCE_DIR/runtime/devices.txt" 2>&1 || true
    dev=$(head -1 "$EVIDENCE_DIR/runtime/devices.txt" | tr ',' '\n' | head -1)
    if [ -n "$dev" ]; then
      {
        echo "device=$dev fidelity=$fidelity"
        "$X86SIM" --phone "$dev" install "$APP" 2>&1; echo "install_exit=$?"
        "$X86SIM" --phone "$dev" launch "$BUNDLE_ID" 2>&1; echo "launch_exit=$?"
        sleep 10
        "$X86SIM" --phone "$dev" app-state "$BUNDLE_ID" --json 2>&1
        "$X86SIM" --phone "$dev" screenshot "$EVIDENCE_DIR/runtime/launched.png" 2>&1 || true
        "$X86SIM" --phone "$dev" terminate "$BUNDLE_ID" 2>&1
        sleep 3
        "$X86SIM" --phone "$dev" launch "$BUNDLE_ID" 2>&1; echo "relaunch_exit=$?"
        sleep 8
        "$X86SIM" --phone "$dev" app-state "$BUNDLE_ID" --json 2>&1
        "$X86SIM" --phone "$dev" screenshot "$EVIDENCE_DIR/runtime/relaunched.png" 2>&1 || true
      } > "$EVIDENCE_DIR/runtime/lifecycle.txt" 2>&1
      cat "$EVIDENCE_DIR/runtime/lifecycle.txt"

      # Fixtures are served from the campaign checkout on the runner loopback.
      python3 "$APP_DIR/fixtures/serve_fixtures.py" --host 0.0.0.0 --port 8765 \
        > "$EVIDENCE_DIR/runtime/fixture-server.log" 2>&1 &
      FX=$!
      sleep 2
      export UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$X86SIM"
      export UI_TEST_DEVICE="$dev" UI_TEST_APP_IDS="$BUNDLE_ID"
      export UI_TEST_APP_INSTALLS="{\"$BUNDLE_ID\":\"$APP\"}"
      export UI_TEST_DEEPLINK_SCHEMES="firefox,fennec" UI_TEST_BASH=/bin/bash
      export UI_TEST_DURATION=45 UI_TEST_MAX_DURATION=60 UI_TEST_STARTUP_TIMEOUT=240
      export UI_TEST_TRANSPORT=local
      export UI_TEST_LAUNCH="x86sim --phone \"$dev\" launch $BUNDLE_ID"
      export UI_TEST_READY="x86sim --phone \"$dev\" app-state $BUNDLE_ID --json"
      tok=$(openssl rand -hex 32)
      printf '%s\n' "$tok" > "$EVIDENCE_DIR/runtime/token"
      export UI_TEST_TOKEN_SHA256="$(printf '%s' "$tok" | sha256sum | cut -d' ' -f1)"
      python3 "$UITA_DIR/lifecycle.py" start > "$EVIDENCE_DIR/runtime/session.log" 2>&1 || true
      conn=$(find "$RUNNER_TEMP" -maxdepth 2 -name connection.json -print -quit 2>/dev/null)
      if [ -n "$conn" ]; then
        export UITA_CONNECTION_FILE="$conn" UITA_TOKEN_FILE="$EVIDENCE_DIR/runtime/token"
        export UITA_SDK_DIR="$UITA_DIR" FIXTURE_BASE_URL="http://127.0.0.1:8765"
        python3 "$APP_DIR/tests/uita_suite.py" --out-dir "$EVIDENCE_DIR/runtime/uita" \
          > "$EVIDENCE_DIR/runtime/uita.log" 2>&1 || true
        tail -40 "$EVIDENCE_DIR/runtime/uita.log"
      fi
      kill "$FX" 2>/dev/null || true
    fi
    X86SIM_CI_FIDELITY="$fidelity" bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" collect \
      "$EVIDENCE_DIR/runtime/device" >/dev/null 2>&1 || true
    X86SIM_CI_FIDELITY="$fidelity" bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" down --delete \
      >/dev/null 2>&1 || true
  fi
fi

{
  echo
  echo "## disk after"
  df -h / "$WORK_DIR" | sed -n '1,4p'
  echo
  echo "## elapsed"
  echo "$(elapsed) s total"
} | tee "$EVIDENCE_DIR/99-disk-and-elapsed.txt"

section "done: $(elapsed)s, evidence in $EVIDENCE_DIR"
ls -la "$EVIDENCE_DIR" | head -40
exit 0
