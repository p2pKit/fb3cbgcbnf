#!/usr/bin/env bash
# Firefox for iOS — Phase C/D probe: execute BrowserKit's XCTest bundles on the
# pinned x86sim simulator (the app itself is blocked by the archive-gated SDK stub
# in ios-linux/xtool#27, so its own test bundles cannot be produced yet).
#
# Read-only: Firefox is cloned into $WORK_DIR, nothing is patched. Evidence only
# in $EVIDENCE_DIR.

set -uo pipefail

FF_REPO="mozilla-mobile/firefox-ios"
FF_REV="8b3f186d830e52ffa9f2582f00f427d9dff06450"

: "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${APP_DIR:?}"
FF="$WORK_DIR/firefox-ios"
START=$(date +%s)
mkdir -p "$EVIDENCE_DIR"
exec > >(tee -a "$EVIDENCE_DIR/run-tests.console.log") 2>&1

section() { printf '\n===== %s =====\n' "$*"; }
note()    { printf -- '-- %s\n' "$*"; }
elapsed() { echo $(( $(date +%s) - START )); }
rc_of()   { tail -3 "$EVIDENCE_DIR/$1.log" 2>/dev/null | sed -n 's/^exit_code=//p' | tail -1; }

attempt() {
  local id=$1 limit=$2 wd=$3; shift 3
  local log="$EVIDENCE_DIR/$id.log" t0 t1 wall rc
  section "$id (timeout ${limit}s)"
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

section "environment"
{
  echo "xtool_rev=${XTOOL_REV:-unset} x86sim_rev=${SIM_REV:-unset}"
  echo "runner=$(uname -srm) cpus=$(nproc)"
  echo "sdk=${SWIFT_SDK_BUNDLE:-unset}"
  echo "disk=$(df -h / | awk 'NR==2{print $4" free"}')"
} | tee "$EVIDENCE_DIR/00-environment.txt"

section "clone"
if [ ! -d "$FF/.git" ]; then
  git clone --depth 1 --single-branch --branch main "https://github.com/${FF_REPO}.git" "$FF" 2>&1 | tail -2
  git -C "$FF" fetch --depth 1 origin "$FF_REV" 2>/dev/null | tail -1
  git -C "$FF" -c advice.detachedHead=false checkout -q "$FF_REV"
fi
note "checked_out=$(git -C "$FF" rev-parse HEAD)"

export XCODE_EXTRA_PLATFORM_FOLDERS="${SWIFT_SDK_BUNDLE}/Developer/Platforms"
export PATH="${SWIFT_SDK_BUNDLE}/toolset/bin:${PATH}"

# --------------------------------------------------------------------------- #
section "native xcodebuild (x86sim dev toolchain)"
if command -v x86sim >/dev/null 2>&1; then
  timeout 600 x86sim dev setup swiftbuild 2>&1 | tail -12
  export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
fi
note "xcodebuild: $(command -v xcodebuild || echo absent)"
xcodebuild -version 2>&1 | head -3 > "$EVIDENCE_DIR/01-xcodebuild.txt" || true
cat "$EVIDENCE_DIR/01-xcodebuild.txt"

# --------------------------------------------------------------------------- #
section "SwiftPM test bundles (BrowserKit)"
attempt "02-browserkit-build-tests" 2400 "$FF/BrowserKit" \
  swift build --triple arm64-apple-ios-simulator \
    --toolset "$SWIFT_SDK_BUNDLE/toolset-swb.json" -c debug --build-tests
{
  echo "# BrowserKit test bundles"
  echo "rc=$(rc_of 02-browserkit-build-tests)"
  find "$FF/BrowserKit/.build/out/Products" -maxdepth 2 -name '*.xctest' -type d 2>/dev/null | sed 's|.*/||' | sort
  echo "count=$(find "$FF/BrowserKit/.build/out/Products" -maxdepth 2 -name '*.xctest' -type d 2>/dev/null | wc -l)"
} > "$EVIDENCE_DIR/02-bundles.md"
cat "$EVIDENCE_DIR/02-bundles.md"

# --------------------------------------------------------------------------- #
section "boot one x86sim device (runtime must be pre-fetched)"
export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$(dirname "$(dirname "${X86SIM_BIN:-/usr/bin/x86sim}")")}"
export X86SIM_DATA="${X86SIM_DATA:-/mnt/x86sim/data}"
export X86SIM_CACHE="${X86SIM_CACHE:-/mnt/x86sim/cache}"
export X86SIM_CI_FIDELITY=fast
if command -v x86sim >/dev/null 2>&1; then
  timeout 600 x86sim runtime fetch 24B8117 > "$EVIDENCE_DIR/03-runtime-fetch.log" 2>&1
  echo "runtime_fetch_exit=$?" >> "$EVIDENCE_DIR/03-runtime-fetch.log"
  tail -3 "$EVIDENCE_DIR/03-runtime-fetch.log"
  timeout 1800 bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" prepare > "$EVIDENCE_DIR/03-prepare.log" 2>&1
  echo "prepare_exit=$?" >> "$EVIDENCE_DIR/03-prepare.log"
  timeout 1800 bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" boot 1 > "$EVIDENCE_DIR/03-devices.txt" 2>&1
  echo "boot_exit=$?" >> "$EVIDENCE_DIR/03-devices.txt"
  cat "$EVIDENCE_DIR/03-devices.txt" | tail -5
else
  echo "x86sim absent" > "$EVIDENCE_DIR/03-devices.txt"
fi
DEVICE=$(head -1 "$EVIDENCE_DIR/03-devices.txt" | tr ',' '\n' | head -1)
note "device=${DEVICE:-none}"

# --------------------------------------------------------------------------- #
section "xcodebuild destinations for the BrowserKit package"
WS="$FF/BrowserKit/.swiftpm/xcode/package.xcworkspace"
if [ -d "$WS" ] && command -v xcodebuild >/dev/null 2>&1; then
  attempt "04-xcodebuild-list" 300 "$FF/BrowserKit" \
    xcodebuild -list -workspace "$WS"
  {
    echo "# package workspace schemes"
    grep -A30 -iE "schemes:" "$EVIDENCE_DIR/04-xcodebuild-list.log" | head -30 || true
  } > "$EVIDENCE_DIR/04-schemes.md"
  cat "$EVIDENCE_DIR/04-schemes.md"

  attempt "05-xcodebuild-showdestinations" 300 "$FF/BrowserKit" \
    xcodebuild -showdestinations -workspace "$WS" -scheme WebEngine
  grep -iE "platform:iOS Simulator|available" "$EVIDENCE_DIR/05-xcodebuild-showdestinations.log" | head -10 \
    > "$EVIDENCE_DIR/05-destinations.txt" || true
  cat "$EVIDENCE_DIR/05-destinations.txt"
else
  note "no package workspace or no xcodebuild"
fi

# --------------------------------------------------------------------------- #
section "build-for-testing (Swift Build) + attempt to run on the simulator"
if [ -d "$WS" ] && command -v xcodebuild >/dev/null 2>&1; then
  attempt "06-build-for-testing" 1800 "$FF/BrowserKit" \
    xcodebuild build-for-testing -workspace "$WS" -scheme WebEngine \
      -destination "generic/platform=iOS Simulator" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= \
      COMPILER_INDEX_STORE_ENABLE=NO
  XCTESTRUN=$(find "$HOME/Library/Developer/Xcode/DerivedData" -name '*.xctestrun' -print -quit 2>/dev/null)
  note "xctestrun=${XCTESTRUN:-none}"
  echo "xctestrun=${XCTESTRUN:-none}" > "$EVIDENCE_DIR/06-xctestrun.txt"

  if [ -n "${XCTESTRUN:-}" ] && [ -n "${DEVICE:-}" ]; then
    attempt "07-test-without-building" 1500 "$FF/BrowserKit" \
      xcodebuild test-without-building -xctestrun "$XCTESTRUN" \
        -destination "platform=iOS Simulator,name=$DEVICE" \
        CODE_SIGNING_ALLOWED=NO
    grep -nE "Test Suite|Test Case|passed|failed|error:" "$EVIDENCE_DIR/07-test-without-building.log" | tail -25 \
      > "$EVIDENCE_DIR/07-tests.txt" || true
    cat "$EVIDENCE_DIR/07-tests.txt"
  else
    note "no xctestrun or no device; skipping execution"
    echo "skipped: xctestrun=${XCTESTRUN:-none} device=${DEVICE:-none}" > "$EVIDENCE_DIR/07-tests.txt"
  fi
fi

# --------------------------------------------------------------------------- #
section "verdict"
python3 - "$EVIDENCE_DIR" <<'PY'
import json, re, sys
from pathlib import Path
ev = Path(sys.argv[1])

def rd(name, key):
    f = ev / f"{name}.time"
    if not f.exists():
        return None
    m = re.search(rf"^{key}=([0-9.]+)$", f.read_text(errors="replace"), re.M)
    return float(m.group(1)) if m else None

ids = ["02-browserkit-build-tests", "04-xcodebuild-list", "05-xcodebuild-showdestinations",
       "06-build-for-testing", "07-test-without-building"]
v = {"attempts": {i: {"exit_code": None if rd(i, "exit_code") is None else int(rd(i, "exit_code")),
                      "wall_seconds": rd(i, "wall_seconds")} for i in ids}}
v["xctest_bundles"] = len(list((ev.parent).glob("*")) )  # placeholder overwritten below
bundles = (ev / "02-bundles.md")
v["xctest_bundles"] = 0
if bundles.exists():
    m = re.search(r"^count=(\d+)$", bundles.read_text(errors="replace"), re.M)
    if m:
        v["xctest_bundles"] = int(m.group(1))
v["tests_executed"] = (ev / "07-tests.txt").exists() and "Test Suite" in (ev / "07-tests.txt").read_text(errors="replace")
(ev / "verdict.json").write_text(json.dumps(v, indent=2))
print(json.dumps(v, indent=2))
PY

{
  echo "# Phase C/D probe — BrowserKit XCTest on x86sim"
  echo
  echo "- xctest bundles built: $(grep -oE '^count=[0-9]+' "$EVIDENCE_DIR/02-bundles.md" | cut -d= -f2)"
  echo "- build-for-testing rc: $(rc_of 06-build-for-testing)"
  echo "- test execution rc: $(rc_of 07-test-without-building)"
  echo "- device: ${DEVICE:-none}"
} > "$EVIDENCE_DIR/summary.md"
cat "$EVIDENCE_DIR/summary.md"

echo "elapsed=$(elapsed)s"
exit 0
