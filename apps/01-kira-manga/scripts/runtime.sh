#!/usr/bin/env bash
# Kira Manga — Phase C/D/E runtime lane on ubuntu-24.04 with the pinned x86sim guest.
#
# Required environment:
#   X86SIM            absolute path to the pinned x86sim CLI (shared/provision-baseline.sh)
#   QUALIFICATION_REPO, PLATFORM_REPO, UITA_CLIENT, HANDOFF_DIR, RUNNER_TEMP, GITHUB_ACTIONS=true
# Optional:
#   FIDELITY=1x|2x (default 1x), KIRA_ACTIVATION_LINK, DEVICE_MODEL (default "iPhone 17 Pro")
set -euo pipefail
umask 077

[[ ${GITHUB_ACTIONS:-} == true ]] || { echo "::error::runtime.sh runs only in GitHub Actions" >&2; exit 2; }
qual=${QUALIFICATION_REPO:?}
platform=${PLATFORM_REPO:?}
uita=${UITA_CLIENT:?}          # checkout of ui-test-actions/ui-test-actions at the pinned SHA
handoff=${HANDOFF_DIR:?}       # directory holding Kira.app + app-receipt.json
sim=${X86SIM:?}
man="$qual/apps/01-kira-manga"
# shellcheck disable=SC1091
source "$man/manifest/pin.env"

fidelity=${FIDELITY:-1x}
case "$fidelity" in
  1x) sim_fidelity=fast ;;
  2x) sim_fidelity=high ;;
  *) echo "::error::FIDELITY must be 1x or 2x" >&2; exit 2 ;;
esac
[[ -d $handoff/Kira.app ]] || { echo "::error::handoff has no Kira.app: $handoff" >&2; exit 1; }
app_sha=$(sha256sum "$handoff/Kira.app/Kira" | cut -d' ' -f1)

step() { printf '\n== %s ==\n' "$*"; }
export QUALIFICATION_IOS_BUILD=24B8117
export X86SIM_OS_LOG=none LP_NUM_THREADS=2 X86SIM_OCR=0
# x86sim bundles and auto-detects its own lavapipe ICD; overriding VK_ICD_FILENAMES or
# MESA_LOADER_DRIVER_OVERRIDE makes mltvk's vkCreateInstance fail and leaves MTLDevice nil.
unset VK_ICD_FILENAMES MESA_LOADER_DRIVER_OVERRIDE X86SIM_GPU 2>/dev/null || true

evidence="$RUNNER_TEMP/kira-runtime-$fidelity"
mkdir -p "$evidence"/{logs,screens}
work=$(mktemp -d "$RUNNER_TEMP/kira-work.XXXXXX")
step "simulator capability precheck"
"$sim" check > "$evidence/logs/sim-check.txt" 2>&1 || true
if grep -q "vkCreateInstance failed" "$evidence/logs/sim-check.txt"; then
  grep -E "mtlvk|Vulkan" "$evidence/logs/sim-check.txt" >&2 || true
  die "mltvk cannot create a Vulkan instance (vkCreateInstance failed); Metal will be off"
fi
if ! grep -q "CPU (llvmpipe)" "$evidence/logs/sim-check.txt"; then
  die "no llvmpipe GPU for phones; Metal will be off"
fi
if grep -q "SimulatorHID" "$evidence/logs/sim-check.txt" \
   && grep -qi "not set up" "$evidence/logs/sim-check.txt"; then
  printf '::error::Apple simulator parts (SimulatorHID, CoreSimulatorBridge) are not set up on this runner.\n' >&2
  grep -A2 "Apple's simulator parts" "$evidence/logs/sim-check.txt" >&2 || true
  printf 'The campaign Xcode 27.2 store provides SDKs only; a guest needs `x86sim dev setup sdk --xip <Xcode.xip>`.\n' >&2
  die "cannot boot a usable guest: SimulatorHID/CoreSimulatorBridge missing"
fi

step "guest provision"
bash "$qual/shared/setup/x86sim-userns.sh" >> "$evidence/logs/userns.log" 2>&1

# Use x86Sim's own CI entry point: it installs the runtime, builds the pre-translated (AOT) image,
# boots a base device once and saves it, then boots pool devices from that state. A bare
# `device create` + `start` without a prepared image leaves the guest without a
# CoreSimulatorBridge for many minutes on 4 vCPU (observed: install 1102 for 6 attempts).
ci_script="$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh"
[[ -f $ci_script ]] || die "x86sim CI helper missing at $ci_script"
export X86SIM_CI_DIR="$work/x86sim-ci"
export X86SIM_CI_FIDELITY="$sim_fidelity"
export X86SIM_CI_RUNTIME="$QUALIFICATION_IOS_BUILD"
export X86SIM_CI_MODEL="${DEVICE_MODEL:-iPhone 17 Pro}"
export X86SIM_CI_BOOT_SECS="${BOOT_SECS:-1500}"

step "device create/boot ($fidelity)"
# Apple's simulator parts (SimulatorHID/CoreSimulatorBridge) are provisioned by the workflow into
# $X86SIM_APPLESIM; the runtime is pre-fetched into $X86SIM_DATA. Boot directly and wait generously:
# a cold guest on 4 vCPU is slow, and the input service appears only once SpringBoard is up.
device="kira-$fidelity"
timeout 240 "$sim" device delete "$device" --stop >/dev/null 2>&1 || true
"$sim" device create --model "${DEVICE_MODEL:-iPhone 17 Pro}" --ios "$QUALIFICATION_IOS_BUILD" "$device" \
  | tee "$evidence/logs/device-create.txt"
"$sim" fidelity "$device" "$sim_fidelity"
started=$SECONDS
timeout 900 "$sim" start "$device" --wait 600 | tee "$evidence/logs/start.txt"
printf 'boot_seconds=%s\n' "$((SECONDS - started))" | tee "$evidence/logs/boot.json"
timeout 1500 "$sim" --phone "$device" wait home 1500 || die "guest never reached Home"

step "install + launch"
started=$SECONDS
install_ok=0
for attempt in 1 2 3 4 5 6; do
  log="$evidence/logs/install-attempt-$attempt.txt"
  if timeout 600 "$sim" --phone "$device" install "$handoff/Kira.app" > "$log" 2>&1; then
    install_ok=1
  fi
  # A cold guest's CoreSimulator bridge can lag SpringBoard by a minute or two.
  if (( install_ok == 1 )) || ! grep -Eq 'no CoreSimulatorBridge|look up: 1[0-9]+|not booted|not running' "$log"; then
    cp "$log" "$evidence/logs/install.txt"
    break
  fi
  echo "install attempt $attempt: bridge not ready; retrying in 30 s" | tee -a "$evidence/logs/install.txt"
  sleep 30
done
[[ $install_ok == 1 ]] || { cat "$evidence/logs/install.txt" >&2; die "x86sim install never succeeded"; }
echo "install_seconds=$((SECONDS - started))" | tee -a "$evidence/logs/install.txt"
"$sim" --phone "$device" listapps --json > "$evidence/logs/listapps.json"
python3 - "$evidence/logs/listapps.json" "$BUNDLE_ID_DEBUG" <<'PY'
import json, sys
apps = json.load(open(sys.argv[1]))
bundle = sys.argv[2]
def walk(value):
    if isinstance(value, dict):
        if value.get("CFBundleIdentifier") == bundle or value.get("bundleIdentifier") == bundle:
            return True
        return any(walk(v) for v in value.values())
    if isinstance(value, list):
        return any(walk(v) for v in value)
    return False
if not walk(apps):
    raise SystemExit(f"installed app list does not contain {bundle}")
print(f"installed: {bundle}")
PY
started=$SECONDS
timeout 180 "$sim" --phone "$device" launch --oslog --console "$BUNDLE_ID_DEBUG" > "$evidence/logs/launch.txt" 2>&1 || true
echo "launch_seconds=$((SECONDS - started))" | tee -a "$evidence/logs/launch.txt"
sleep 10
"$sim" --phone "$device" app-state "$BUNDLE_ID_DEBUG" --json > "$evidence/logs/app-state.json" || true
"$sim" --phone "$device" screenshot "$evidence/screens/01-first-frame.png" || true
"$sim" --phone "$device" snapshot --json > "$evidence/logs/snapshot.json" || true
# The app's own os_log plus the symbolicated crash report of its last run.
timeout 120 "$sim" --phone "$device" logs "$BUNDLE_ID_DEBUG" > "$evidence/logs/app.log" 2>&1 || true
if ! grep -q '"running": true' "$evidence/logs/app-state.json" 2>/dev/null; then
  printf '::warning::the app was not running 10 s after launch; see logs/app.log\n'
fi

step "frame production (ring capture, not an FPS measurement)"
timeout 60 "$sim" --phone "$device" capture qa ring start --secs 6 --fps 30 > "$evidence/logs/ring-start.txt" || true
sleep 8
timeout 60 "$sim" --phone "$device" capture qa ring stop > "$evidence/logs/ring-stop.txt" || true

step "UI Test Actions session"
cleanup_runtime() {
  local status=$?
  touch "$work/stop" 2>/dev/null || true
  [[ -n ${session_pid:-} ]] && kill "$session_pid" 2>/dev/null || true
  [[ -n ${heartbeat_pid:-} ]] && kill "$heartbeat_pid" 2>/dev/null || true
  # Never leave simulator daemons behind: they would hold the step open.
  if [[ -n ${ci_script:-} && -x ${ci_script:-} ]]; then
    timeout 120 bash "$ci_script" down --delete >/dev/null 2>&1 || true
  fi
  [[ -n ${device:-} ]] && timeout 60 "$sim" stop "$device" >/dev/null 2>&1 || true
  rm -rf "$work"
  return "$status"
}
trap cleanup_runtime EXIT
upstream="$work/ui-test-actions"
cp -a "$uita" "$upstream"
git -C "$upstream" apply "$platform/integrations/ui-test-actions/x86sim-session.patch"
cp "$platform/integrations/ui-test-actions/ios_x86sim.py" "$upstream/"
python3 -m venv "$work/venv"
python="$work/venv/bin/python"
export PATH="$work/venv/bin:$PATH"
export UI_TEST_TARGET=ios UI_TEST_TRANSPORT=local UI_TEST_DURATION=180
export UI_TEST_STARTUP_TIMEOUT=180 UI_TEST_DEVICE_ISOLATION=1
export UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$sim" UI_TEST_DEVICE="$device"
export UI_TEST_APP_IDS="$BUNDLE_ID_DEBUG"
export UI_TEST_IOS_X86SIM_TEXT_MODE=software-targeted
export UI_TEST_IOS_X86SIM_LONG_INSTALL=1
export UI_TEST_APP_INSTALLS
UI_TEST_APP_INSTALLS=$(printf '{"%s":"%s"}' "$BUNDLE_ID_DEBUG" "$handoff/Kira.app")
export UI_TEST_TOKEN_SHA256
UI_TEST_TOKEN_SHA256=$("$python" - "$work/token" <<'PY'
import hashlib, secrets, sys
token = secrets.token_hex(32)
open(sys.argv[1], "w").write(token + "\n")
print(hashlib.sha256(token.encode()).hexdigest())
PY
)
"$python" -u "$upstream/session.py" "$work" > "$work/server.log" 2>&1 &
session_pid=$!
# The session renews its lease from this heartbeat file; without it the lease expires
# ("The GitHub hold step stopped renewing its lease.").
(
  while kill -0 "$session_pid" 2>/dev/null && [[ ! -e $work/stop ]]; do
    touch "$work/hold-heartbeat"
    sleep 5
  done
) &
heartbeat_pid=$!
for _ in $(seq 1 180); do
  [[ -s $work/connection.json ]] && break
  kill -0 "$session_pid" 2>/dev/null || { cat "$work/server.log"; exit 1; }
  sleep 1
done
[[ -s $work/connection.json ]] || { echo "::error::UITA session did not publish connection.json" >&2; exit 1; }

set +e
PYTHONPATH="$upstream:$man/uitest" "$python" -B "$man/uitest/kira_suite.py" \
  --connection "$work/connection.json" --token-file "$work/token" \
  --output "$evidence/uitest/kira-report.json" \
  --bundle-id "$BUNDLE_ID_DEBUG" --app-sha256 "$app_sha" \
  --activation-link "${KIRA_ACTIVATION_LINK:-}" \
  ${STRICT_ALL_GATES:+--strict-all-gates}
suite_status=$?
set -e
cp "$work/server.log" "$evidence/logs/uita-server.log" || true
cp "$work/connection.json" "$evidence/logs/uita-connection-shape.json" 2>/dev/null || true

step "post-run state + logs"
"$sim" --phone "$device" app-state "$BUNDLE_ID_DEBUG" --json > "$evidence/logs/app-state-final.json" || true
timeout 60 "$sim" --phone "$device" logs "$BUNDLE_ID_DEBUG" > "$evidence/logs/device.log" 2>&1 || true
if grep -Eq 'SIG(SEGV|ABRT|BUS)|unimplemented symbol|symbol not found' "$evidence/logs/device.log"; then
  echo "::warning::crash or missing-symbol signature found in the device log; see runtime evidence"
fi
# Sanitize: the activation link is never uploaded.
sed -i -e "s|${KIRA_ACTIVATION_LINK:-__none__}|<redacted>|g" "$evidence/uitest/kira-report.json" 2>/dev/null || true

step "summary"
python3 - "$evidence" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
report = json.loads((root / "uitest/kira-report.json").read_text())
print(json.dumps(report.get("summary", {}), indent=2, sort_keys=True))
PY
exit "$suite_status"
