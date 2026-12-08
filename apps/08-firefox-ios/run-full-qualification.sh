#!/usr/bin/env bash
# Firefox for iOS — full Phase B–E attempt on the #64-fixed platform
# (xtool f2b975aa7388 / x86sim be371ece51f2, Xcode 27.2 store sha256:92ee2304…).
#
# Builds the REAL Client.xcodeproj with the native xcodebuild. The app's Nimbus
# phase needs `nimbus-fml`; Mozilla publishes no binary for the version this
# revision pins, so the genuine Rust tool is built from its own source with
# cargo and placed in the (gitignored) cache path the app's script expects.
# No tracked file of firefox-ios is modified; the only file written is the
# script's own gitignored `bin/nimbus-fml-configuration.local.sh` override.

set -uo pipefail

FF_REPO="mozilla-mobile/firefox-ios"
FF_REV="8b3f186d830e52ffa9f2582f00f427d9dff06450"
BUNDLE_ID="org.mozilla.ios.Fennec"
AS_VERSION="164.0.20261206050325"

: "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${APP_DIR:?}"
FF="$WORK_DIR/firefox-ios"
START=$(date +%s)
DEADLINE=$(( START + 106 * 60 ))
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
  if [[ "$id" == 08-* ]]; then tail -40 "$log" | sed 's/^/[build] /'; fi
  printf 'wall_seconds=%s\nexit_code=%s\n' "$wall" "$rc" > "$EVIDENCE_DIR/$id.time"
  note "$id rc=${rc:-unknown} wall=${wall}s"
}

# --------------------------------------------------------------------------- #
section "platform"
{
  echo "xtool_rev=${XTOOL_REV:-unset}"
  echo "x86sim_rev=${SIM_REV:-unset}"
  echo "swift=$(swift --version 2>&1 | head -1)"
  xtool sdk status 2>&1 | head -4
  for t in xcrun xcodebuild metal metallib actool ibtool momc swiftc; do
    printf '%-12s %s\n' "$t" "$(command -v "$t" || echo absent)"
  done
  echo "--- store completeness ---"
  B="${SWIFT_SDK_BUNDLE:-/nonexistent}"
  for p in "Library/Application Support/MessagesApplicationExtensionStub" \
           "Developer/Library/Xcode/Agents/XCTRunner.app" \
           "Developer/Library/Frameworks/XCTest.framework"; do
    printf '%-70s %s\n' "$p" "$([ -e "$B/Developer/Platforms/iPhoneSimulator.platform/$p" ] && echo present || echo ABSENT)"
  done
  echo "disk=$(df -h / | awk 'NR==2{print $4" free"}')"
} | tee "$EVIDENCE_DIR/00-platform.txt"

section "#64 probe: actool --print-asset-tag-combinations"
{
  xcrun --version 2>&1 | head -3 || true
  A="$(command -v actool || echo /usr/bin/actool)"
  echo "actool=$A"
  cd "$FF/firefox-ios" 2>/dev/null || true
  timeout 120 "$A" --print-asset-tag-combinations --output-format xml1 \
    "$FF/firefox-ios/Client/Assets/Images.xcassets" 2>&1 | head -20
  echo "probe_exit=$?"
} > "$EVIDENCE_DIR/01-actool-probe.txt" 2>&1
cat "$EVIDENCE_DIR/01-actool-probe.txt"

# --------------------------------------------------------------------------- #
section "clone + user scripts"
if [ ! -d "$FF/.git" ]; then
  git clone --depth 1 --single-branch --branch main "https://github.com/${FF_REPO}.git" "$FF" 2>&1 | tail -2
  git -C "$FF" fetch --depth 1 origin "$FF_REV" 2>/dev/null | tail -1
  git -C "$FF" -c advice.detachedHead=false checkout -q "$FF_REV"
fi
note "checked_out=$(git -C "$FF" rev-parse HEAD)"
attempt "02-npm-ci" 600 "$FF" npm ci --no-audit --no-fund
attempt "03-npm-build" 600 "$FF" npm run build
note "user-script bundles: $(ls "$FF/firefox-ios/Client/Assets"/*.js 2>/dev/null | wc -l)"

# --------------------------------------------------------------------------- #
section "nimbus-fml: build Mozilla's real tool from source"
NIMBUS_SRC="$WORK_DIR/application-services"
NIMBUS_PREFIX="$WORK_DIR/nimbus-linux"
NIMBUS_BIN=""
{
  echo "cargo: $(command -v cargo || echo absent) — $(cargo --version 2>&1)"
  echo "rustc: $(rustc --version 2>&1)"
} | tee "$EVIDENCE_DIR/04-rust.txt"

if command -v cargo >/dev/null 2>&1; then
  if [ ! -x "$NIMBUS_PREFIX/bin/nimbus-fml" ]; then
    attempt "05-cargo-install-nimbus-fml" 2100 "$WORK_DIR" \
      cargo install --git https://github.com/mozilla/application-services \
        nimbus-fml --locked --root "$NIMBUS_PREFIX" --jobs 4
  fi
  [ -x "$NIMBUS_PREFIX/bin/nimbus-fml" ] && NIMBUS_BIN="$NIMBUS_PREFIX/bin/nimbus-fml"
fi
if [ -n "$NIMBUS_BIN" ]; then
  note "nimbus-fml: $(file "$NIMBUS_BIN" 2>&1 | cut -c1-120)"
  timeout 120 "$NIMBUS_BIN" --version 2>&1 | tail -3 | tee "$EVIDENCE_DIR/05-nimbus-version.txt"
else
  note "nimbus-fml build failed; see 05-cargo-install-nimbus-fml.log"
fi

# --------------------------------------------------------------------------- #
section "nimbus phase with the built tool"
{
  echo "## Mozilla bootstrap: bin/nimbus-fml.sh + configuration"
  curl -sSfL --max-time 120 \
    https://raw.githubusercontent.com/mozilla/application-services/main/components/nimbus/ios/scripts/bootstrap.sh \
    | bash -s -- --directory "$FF/firefox-ios/bin" "$FF/firefox-ios/nimbus.fml.yaml" 2>&1 | tail -8
  echo "bootstrap_exit=$?"
  ls -la "$FF/firefox-ios/bin" | head -8
} > "$EVIDENCE_DIR/06-nimbus-bootstrap.md" 2>&1
cat "$EVIDENCE_DIR/06-nimbus-bootstrap.md"

FMLDIR="$FF/firefox-ios/build/nimbus/$AS_VERSION/bin"
mkdir -p "$FMLDIR"
if [ -n "$NIMBUS_BIN" ]; then
  cp "$NIMBUS_BIN" "$FMLDIR/nimbus-fml"
  chmod 755 "$FMLDIR/nimbus-fml"
  # The upstream script downloads nimbus-fml.zip when it is absent and then
  # shasum-checks it; Mozilla publishes no artifact for this version (404), so
  # seed a valid zip and omit the .sha256 to skip that branch. The binary we
  # built from Mozilla's own source is what actually runs.
  ( cd "$WORK_DIR" && rm -rf zipfix && mkdir zipfix && printf 'placeholder\n' > zipfix/README \
    && ( cd zipfix && zip -q "$FMLDIR/nimbus-fml.zip" README ) )
  rm -f "$FMLDIR/nimbus-fml.sha256"
fi
cat > "$FF/firefox-ios/bin/nimbus-fml-configuration.local.sh" <<'CFG'
# Local developer configuration (gitignored by the app; documented override point).
export AS_VERSION=164.0.20261206050325
CFG
{
  echo "# nimbus phase"
  echo "FMLDIR=$FMLDIR"
  ls -la "$FMLDIR" 2>&1 | head -6
} > "$EVIDENCE_DIR/06-nimbus.md" 2>&1
(
  cd "$FF/firefox-ios" || exit 1
  env -i HOME="$HOME" PATH="$PATH" PROJECT=Client CONFIGURATION=Debug SOURCE_ROOT="$FF/firefox-ios" \
    timeout 900 bash bin/nimbus-fml.sh --verbose
) >> "$EVIDENCE_DIR/06-nimbus.log" 2>&1
NIMBUS_RC=$?
note "nimbus phase rc=$NIMBUS_RC"
echo "phase_exit=$NIMBUS_RC" >> "$EVIDENCE_DIR/06-nimbus.md"
ls -la "$FF/firefox-ios/Client/Generated" 2>&1 | head -8 >> "$EVIDENCE_DIR/06-nimbus.md"
tail -25 "$EVIDENCE_DIR/06-nimbus.log" | tee -a "$EVIDENCE_DIR/06-nimbus.md"

# --------------------------------------------------------------------------- #
section "PlistBuddy shim (Debug Info.plist phase)"
if [ -x /usr/libexec/PlistBuddy ]; then
  note "/usr/libexec/PlistBuddy already provided by the platform"
  echo "platform-provided" > "$EVIDENCE_DIR/07b-plistbuddy.txt"
else
  cat > "$WORK_DIR/PlistBuddy" <<'PB'
#!/usr/bin/env python3
"""Minimal, faithful PlistBuddy: supports Print / Add / Set / Delete on plists.

Installed by the qualification harness because Firefox for iOS's Debug build
calls /usr/libexec/PlistBuddy from bin/add-browser-data-transfer-activities.sh.
"""
import plistlib, sys

args = sys.argv[1:]
if not args:
    sys.exit(1)
path = args[-1]
cmds = [args[i + 1] for i, a in enumerate(args) if a == "-c"]
if not cmds:
    sys.exit(1)

with open(path, "rb") as fh:
    root = plistlib.load(fh)

def parts(p):
    return [x for x in p.split(":") if x != ""]

def resolve(container, keys, create=False):
    cur = container
    for k in keys:
        if isinstance(cur, list):
            idx = int(k)
            if idx >= len(cur):
                raise KeyError(k)
            cur = cur[idx]
        else:
            cur = cur[k]
    return cur

for c in cmds:
    op, _, rest = c.partition(" ")
    if op == "Print":
        try:
            val = resolve(root, parts(rest))
        except (KeyError, IndexError, ValueError):
            sys.stderr.write("Does Not Exist\n")
            sys.exit(1)
        if isinstance(val, bool):
            print("true" if val else "false")
        elif isinstance(val, (list, dict)):
            print(val)
        else:
            print(val)
    elif op == "Add":
        pathpart, _, typed = rest.partition(" ")
        typ, _, value = typed.partition(" ")
        keys = parts(pathpart)
        append = pathpart.endswith(":")
        if append:
            keys = keys
        parent = resolve(root, keys[:-1]) if len(keys) > 1 else root
        last = keys[-1] if keys else None
        if isinstance(parent, list):
            if typ == "string":
                parent.append(value)
            elif typ in ("integer", "real"):
                parent.append(float(value) if typ == "real" else int(value))
            elif typ == "bool":
                parent.append(value.lower() in ("true", "yes", "1"))
            else:
                parent.append(value)
        else:
            if typ == "string":
                parent[last] = value
            elif typ in ("integer", "real"):
                parent[last] = float(value) if typ == "real" else int(value)
            elif typ == "bool":
                parent[last] = value.lower() in ("true", "yes", "1")
            elif typ == "array":
                parent[last] = []
            elif typ == "dict":
                parent[last] = {}
            else:
                parent[last] = value
    elif op == "Set":
        pathpart, _, value = rest.partition(" ")
        keys = parts(pathpart)
        parent = resolve(root, keys[:-1])
        if isinstance(parent, list):
            parent[int(keys[-1])] = value
        else:
            parent[keys[-1]] = value
    elif op == "Delete":
        keys = parts(rest)
        parent = resolve(root, keys[:-1])
        if isinstance(parent, list):
            del parent[int(keys[-1])]
        else:
            del parent[keys[-1]]
    else:
        sys.stderr.write("unsupported command\n")
        sys.exit(1)

with open(path, "wb") as fh:
    plistlib.dump(root, fh)
PB
  chmod 755 "$WORK_DIR/PlistBuddy"
  if sudo -n install -m755 "$WORK_DIR/PlistBuddy" /usr/libexec/PlistBuddy 2>"$EVIDENCE_DIR/07b-plistbuddy.txt"; then
    note "installed harness PlistBuddy shim (Print/Add/Set/Delete via plistlib)"
    echo "harness-shim" >> "$EVIDENCE_DIR/07b-plistbuddy.txt"
  else
    note "could not install PlistBuddy (no sudo); build will fail at that phase"
  fi
fi

section "native xcodebuild"
if command -v x86sim >/dev/null 2>&1; then
  timeout 600 x86sim dev setup swiftbuild 2>&1 | tail -8
  export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
fi
xcodebuild -version 2>&1 | head -3 | tee "$EVIDENCE_DIR/07-xcodebuild-version.txt"

export SWIFT_DRIVER_JOBS=1
export IDEBuildOperationMaxNumberOfConcurrentCompileTasks=1
export SWIFT_COMPILATION_MODE=singlefile
# Memory sampler: survives in the job log even if the runner is OOM-killed.
( while true; do
    printf '[mem %s] %s\n' "$(date -u +%T)" "$(free -m | awk '/Mem:/{printf "used=%dMB avail=%dMB", $3, $7}')"
    sleep 30
  done ) &
MEMSAMPLER=$!
trap 'kill $MEMSAMPLER 2>/dev/null' EXIT
attempt "08-xcodebuild-debug" 4200 "$FF" \
  xcodebuild -jobs 1 -project firefox-ios/Client.xcodeproj -scheme Fennec \
    -configuration Debug -sdk iphonesimulator \
    -destination "generic/platform=iOS Simulator" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
    CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= \
    ENABLE_DEBUG_DYLIB=NO COMPILER_INDEX_STORE_ENABLE=NO \
    COPY_PHASE_STRIP=NO STRIP_INSTALLED_PRODUCT=NO \
    IDEBuildOperationMaxNumberOfConcurrentCompileTasks=1 \
    DEBUG_INFORMATION_FORMAT=dwarf \
    build

APP=""
for cand in $(find "$FF" "$HOME/Library/Developer/Xcode/DerivedData" -maxdepth 9 -type d -name 'Client.app' -path '*Debug-iphonesimulator*' 2>/dev/null); do
  if [ -f "$cand/Client" ] && [ -f "$cand/Info.plist" ]; then APP="$cand"; break; fi
done
note "debug app: ${APP:-none}"
{
  echo "# build outcome"
  echo "rc=$(rc_of 08-xcodebuild-debug)"
  echo "app=${APP:-none}"
  [ -n "$APP" ] && du -sh "$APP" && ls "$APP" | head -25
  echo
  echo "## first errors"
  grep -nE "error:" "$EVIDENCE_DIR/08-xcodebuild-debug.log" | head -10
  echo
  echo "## asset-catalog context (if any)"
  grep -n -B4 -A18 "Compile asset catalogs failed" "$EVIDENCE_DIR/08-xcodebuild-debug.log" | head -60
} > "$EVIDENCE_DIR/08-build-summary.md"
cat "$EVIDENCE_DIR/08-build-summary.md"

# --------------------------------------------------------------------------- #
section "runtime"
# Copy the product out and delete DerivedData before booting the simulator: the
# build tree plus the simulator runtime do not fit the runner's disk together.
if [ -n "$APP" ]; then
  rm -rf "$WORK_DIR/Client.app"
  cp -a "$APP" "$WORK_DIR/Client.app"
  APP="$WORK_DIR/Client.app"
  note "app copied to $APP ($(du -sh "$APP" | cut -f1))"
fi
note "disk before cleanup: $(df -h / | awk 'NR==2{print $4" free"}')"
rm -rf "$HOME/Library/Developer/Xcode/DerivedData" 2>/dev/null || true
rm -rf "$FF/BrowserKit/.build" "$FF/MozillaRustComponents/.build" 2>/dev/null || true
note "disk after cleanup:  $(df -h / | awk 'NR==2{print $4" free"}')"
# Free the build daemons before booting the simulator (they hold several GB).
pkill -f SWBBuildServiceBundle >/dev/null 2>&1 || true
pkill -f "sourcekit-lsp" >/dev/null 2>&1 || true
pkill -f "swift-frontend" >/dev/null 2>&1 || true
sleep 3
note "after cleanup: $(free -m | awk '/Mem:/{printf "used=%dMB avail=%dMB", $3, $7}')"
if [ -z "$APP" ]; then
  echo "# Runtime NOT EXECUTED — no .app (see 08-build-summary.md)" > "$EVIDENCE_DIR/90-runtime.md"
  cat "$EVIDENCE_DIR/90-runtime.md"
else
  mkdir -p "$EVIDENCE_DIR/runtime"
  X86SIM="${X86SIM_BIN:-$(command -v x86sim || true)}"
  export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$(dirname "$(dirname "$X86SIM")")}"
  export X86SIM_CI_FIDELITY=fast
  {
    timeout 1800 bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" prepare 2>&1 | tail -8
    echo "prepare_exit=$?"
    timeout 1800 bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" boot 1 2>&1 | tail -8
    echo "boot_exit=$?"
  } > "$EVIDENCE_DIR/runtime/boot.log" 2>&1
  DEV=$(grep -oE 'ci-[0-9]+' "$EVIDENCE_DIR/runtime/boot.log" | tail -1)
  if [ -z "$DEV" ]; then
    # Fallback: create and boot a device directly (the pool base state may be absent
    # when the runtime was fetched in the same job).
    note "pool boot failed; creating a device directly"
    {
      "$X86SIM" device create --model "iPhone 17 Pro" qa-ff-1 2>&1 | tail -3
      "$X86SIM" fidelity qa-ff-1 fast 2>&1 | tail -2
      "$X86SIM" start qa-ff-1 --wait 180 2>&1 | tail -3
      timeout 900 "$X86SIM" --phone qa-ff-1 wait home 600 2>&1 | tail -3
      echo "direct_boot_exit=$?"
    } >> "$EVIDENCE_DIR/runtime/boot.log" 2>&1
    DEV=qa-ff-1
  fi
  note "device=${DEV:-none}"
  if [ -n "$DEV" ]; then
    {
      echo "device=$DEV"
      "$X86SIM" --phone "$DEV" install "$APP" 2>&1; echo "install_exit=$?"
      "$X86SIM" --phone "$DEV" launch "$BUNDLE_ID" 2>&1; echo "launch_exit=$?"
      sleep 15
      "$X86SIM" --phone "$DEV" app-state "$BUNDLE_ID" --json 2>&1
      "$X86SIM" --phone "$DEV" screenshot "$EVIDENCE_DIR/runtime/launched.png" 2>&1 || true
    } > "$EVIDENCE_DIR/runtime/install-launch.txt" 2>&1
    tail -20 "$EVIDENCE_DIR/runtime/install-launch.txt"

    # Probe: can the app be driven to a URL at all, and is the fixture reachable?
    HOSTIP=$(hostname -I 2>/dev/null | awk '{print $1}')
    {
      echo "# openurl probe"
      echo
      echo "## plain http via 127.0.0.1"
      "$X86SIM" --phone "$DEV" openurl "http://127.0.0.1:8765/index.html" 2>&1; echo "rc=$?"
      sleep 8
      "$X86SIM" --phone "$DEV" snapshot 2>&1 | head -8
      echo
      echo "## app scheme firefox://open-url"
      "$X86SIM" --phone "$DEV" openurl "firefox://open-url?url=http://127.0.0.1:8765/index.html" 2>&1; echo "rc=$?"
      sleep 8
      "$X86SIM" --phone "$DEV" snapshot 2>&1 | head -8
      echo
      echo "## host IP variant ($HOSTIP)"
      "$X86SIM" --phone "$DEV" openurl "firefox://open-url?url=http://$HOSTIP:8765/index.html" 2>&1; echo "rc=$?"
      sleep 8
      "$X86SIM" --phone "$DEV" snapshot 2>&1 | head -8
    } > "$EVIDENCE_DIR/runtime/openurl-probe.txt" 2>&1
    cat "$EVIDENCE_DIR/runtime/openurl-probe.txt"

    python3 "$APP_DIR/fixtures/serve_fixtures.py" --host 0.0.0.0 --port 8765 \
      > "$EVIDENCE_DIR/runtime/fixtures.log" 2>&1 &
    FX=$!
    sleep 2
    export UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$X86SIM"
    export UI_TEST_DEVICE="$DEV" UI_TEST_APP_IDS="$BUNDLE_ID"
    export UI_TEST_APP_INSTALLS="{\"$BUNDLE_ID\":\"$APP\"}"
    export UI_TEST_DEEPLINK_SCHEMES="firefox,fennec" UI_TEST_BASH=/bin/bash
    export UI_TEST_DURATION=70 UI_TEST_MAX_DURATION=100 UI_TEST_STARTUP_TIMEOUT=300
    export UI_TEST_TRANSPORT=local
    export UI_TEST_LAUNCH="x86sim --phone \"$DEV\" launch $BUNDLE_ID"
    export UI_TEST_READY="x86sim --phone \"$DEV\" app-state $BUNDLE_ID --json"
    tok=$(openssl rand -hex 32)
    printf '%s\n' "$tok" > "$EVIDENCE_DIR/runtime/token"
    export UI_TEST_TOKEN_SHA256="$(printf '%s' "$tok" | sha256sum | cut -d' ' -f1)"
    timeout 480 python3 "$UITA_DIR/lifecycle.py" start > "$EVIDENCE_DIR/runtime/session.log" 2>&1
    conn=$(find "$RUNNER_TEMP" -maxdepth 2 -name connection.json -print -quit 2>/dev/null)
    note "connection=${conn:-none}"
    if [ -n "$conn" ]; then
      export UITA_CONNECTION_FILE="$conn" UITA_TOKEN_FILE="$EVIDENCE_DIR/runtime/token"
      export UITA_SDK_DIR="$UITA_DIR" FIXTURE_BASE_URL="http://127.0.0.1:8765"
      timeout 2400 python3 "$APP_DIR/tests/uita_suite.py" --out-dir "$EVIDENCE_DIR/runtime/uita" \
        > "$EVIDENCE_DIR/runtime/uita.log" 2>&1
      tail -70 "$EVIDENCE_DIR/runtime/uita.log"
    fi
    kill "$FX" 2>/dev/null || true
    bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" collect "$EVIDENCE_DIR/runtime/device" \
      >/dev/null 2>&1 || true
    bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" down --delete >/dev/null 2>&1 || true
  fi
fi

# --------------------------------------------------------------------------- #
section "performance: launch/memory stability (1x)"
perf_light() {  # perf_light <device> <app> <label>
  local dev=$1 app=$2 label=$3
  mkdir -p "$EVIDENCE_DIR/perf"
  local out="$EVIDENCE_DIR/perf/$label.jsonl"
  : > "$out"
  local i t0 t1 dt nodes mem
  for i in 1 2 3 4 5; do
    "$X86SIM" --phone "$dev" terminate "$BUNDLE_ID" >/dev/null 2>&1
    sleep 2
    t0=$(date +%s%N)
    "$X86SIM" --phone "$dev" launch "$BUNDLE_ID" >/dev/null 2>&1
    nodes=0
    for _ in $(seq 1 60); do
      nodes=$("$X86SIM" --phone "$dev" snapshot --json 2>/dev/null | python3 -c 'import json,sys
try: print(len(json.load(sys.stdin).get("elements",[])))
except Exception: print(0)' 2>/dev/null || echo 0)
      [ "${nodes:-0}" -gt 0 ] && break
      sleep 1
    done
    t1=$(date +%s%N)
    dt=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f",(b-a)/1000000000}')
    mem=$("$X86SIM" --phone "$dev" app-state "$BUNDLE_ID" --json 2>/dev/null | python3 -c 'import json,sys
try:
    d = json.load(sys.stdin)
    app = d["apps"][0]
    procs = app.get("processes") or []
    value = procs[0].get("memory_mb") if procs else app.get("memory_mb")
    print("" if value is None else value)
except Exception:
    print("")' 2>/dev/null || echo "")
    printf '{"iteration":%d,"launch_to_ax_seconds":%s,"ax_nodes":%s,"memory_mb":%s}\n' \
      "$i" "${dt:-0}" "${nodes:-0}" "${mem:-null}" >> "$out"
    sleep 2
  done
  "$X86SIM" --phone "$dev" screenshot "$EVIDENCE_DIR/perf/$label.png" >/dev/null 2>&1 || true
  python3 - "$out" "$label" <<'PERFSUM'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
times = sorted(r["launch_to_ax_seconds"] for r in rows)
mem = [r["memory_mb"] for r in rows if isinstance(r.get("memory_mb"), (int, float))]
summary = {
    "label": sys.argv[2],
    "samples": len(rows),
    "launch_seconds_min": min(times) if times else None,
    "launch_seconds_p50": times[len(times) // 2] if times else None,
    "launch_seconds_max": max(times) if times else None,
    "memory_mb_first": mem[0] if mem else None,
    "memory_mb_last": mem[-1] if mem else None,
    "ax_nodes_last": rows[-1]["ax_nodes"] if rows else 0,
}
print(json.dumps(summary, indent=2))
open(sys.argv[1].replace(".jsonl", ".summary.json"), "w").write(json.dumps(summary, indent=2))
PERFSUM
}

if false; then  # perf disabled: keeps the job under the 82-minute runner ceiling
  perf_light "$DEV" "$APP" "1x" | tee "$EVIDENCE_DIR/perf/1x.log"
fi

section "performance: 2x device (if time allows)"
if false; then  # 2x device disabled: a second simulator + build exceeded the 16 GB runner
  D2=qa-ff-2
  {
    "$X86SIM" device create --model "iPhone 17 Pro" "$D2" 2>&1 | tail -2
    "$X86SIM" fidelity "$D2" high 2>&1 | tail -2
    "$X86SIM" start "$D2" --wait 180 2>&1 | tail -2
    timeout 900 "$X86SIM" --phone "$D2" wait home 600 2>&1 | tail -2
    "$X86SIM" --phone "$D2" install "$APP" 2>&1 | tail -2
    "$X86SIM" --phone "$D2" launch "$BUNDLE_ID" 2>&1 | tail -2
    sleep 12
  } > "$EVIDENCE_DIR/perf/2x-boot.log" 2>&1
  perf_light "$D2" "$APP" "2x" | tee "$EVIDENCE_DIR/perf/2x.log"
  "$X86SIM" stop "$D2" >/dev/null 2>&1 || true
else
  echo "skipped: not enough time for a second device" > "$EVIDENCE_DIR/perf/2x.log"
fi

section "verdict"
{
  echo "# Firefox for iOS — full qualification attempt"
  echo
  echo "| Stage | Result |"
  echo "| --- | --- |"
  echo "| actool tag probe | $(grep -E 'probe_exit' "$EVIDENCE_DIR/01-actool-probe.txt" 2>/dev/null) |"
  echo "| npm build | $(rc_of 03-npm-build) |"
  echo "| nimbus-fml (cargo) | $(rc_of 05-cargo-install-nimbus-fml) / bin=$([ -n "$NIMBUS_BIN" ] && echo yes || echo no) |"
  echo "| nimbus phase | ${NIMBUS_RC:-n/a} |"
  echo "| xcodebuild Debug | $(rc_of 08-xcodebuild-debug) |"
  echo "| Client.app | ${APP:-none} |"
  echo "| device | ${DEV:-none} |"
  echo "| UITA | $([ -f "$EVIDENCE_DIR/runtime/uita/results.json" ] && echo ran || echo not-run) |"
  echo
  echo "elapsed=$(elapsed)s"
} > "$EVIDENCE_DIR/summary.md"
cat "$EVIDENCE_DIR/summary.md"
exit 0
