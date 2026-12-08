#!/usr/bin/env bash
# Boot one x86Sim guest, open a local ui-test-actions session, and run the
# NetNewsWire functional journey. Called by the qualification workflow.
#
# Required environment:
#   NNW_APP        staged simulator .app
#   NNW_EVIDENCE   output directory
#   GITHUB_WORKSPACE / RUNNER_TEMP
# Optional: NNW_BUNDLE, NNW_MODE (1x|2x), NNW_DURATION, NNW_DEVICE
set -euo pipefail

root=${CAMPAIGN_DIR:-${GITHUB_WORKSPACE:?}}
runner_temp=${RUNNER_TEMP:?}
app=${NNW_APP:?}
evidence=${NNW_EVIDENCE:?}
bundle=${NNW_BUNDLE:-com.ranchero.NetNewsWire.iOS-DEBUG}
mode=${NNW_MODE:-1x}
duration=${NNW_DURATION:-150}
(( duration > 180 )) && duration=180
(( duration < 1 )) && duration=150
device=${NNW_DEVICE:-}
x86sim_ci_dir=${X86SIM_CI_DIR:-$runner_temp/x86sim-ci}
uita=${UITA_DIR:-$root/.deps/ui-test-actions}
x86sim_bin=${X86SIM_BIN:-${X86SIM:-$(command -v x86sim || true)}}
x86sim_ci=$root/.deps/x86sim/ci/x86sim-ci.sh
booted_here=0

mkdir -p "$evidence"
app=$(realpath -e -- "$app")

case "$mode" in
	1x) fidelity=fast ;;
	2x) fidelity=high ;;
	*) echo "NNW_MODE must be 1x or 2x" >&2; exit 2 ;;
esac

export X86SIM_DATA=${X86SIM_DATA:-/mnt/x86sim/data}
export X86SIM_CACHE=${X86SIM_CACHE:-/mnt/x86sim/cache}
export X86SIM_CI_DIR=$x86sim_ci_dir
export X86SIM_CI_FIDELITY=$fidelity
export X86SIM_CI_RUNTIME=${QUALIFICATION_IOS_BUILD:-24B8117}
export X86SIM_CI_BASE=${X86SIM_CI_BASE:-nnw-base-$mode}
export X86SIM_CI_POOL=${X86SIM_CI_POOL:-nnw-$mode}
mkdir -p "$X86SIM_DATA" "$X86SIM_CACHE" "$X86SIM_CI_DIR"

export PATH="$x86sim_ci_dir/bin:$PATH"

fixture_port_file=$runner_temp/nnw-fixture.port
rm -f -- "$fixture_port_file"
python3 -u "$root/apps/06-netnewswire/fixtures/rss-server.py" \
	>"$evidence/fixture-origin.txt" 2>"$evidence/fixture-server.log" &
fixture_pid=$!
for _ in $(seq 1 100); do
	[[ -s "$evidence/fixture-origin.txt" ]] && break
	kill -0 "$fixture_pid" 2>/dev/null || break
	sleep 0.1
done
[[ -s "$evidence/fixture-origin.txt" ]] || { echo "fixture server did not start" >&2; exit 3; }

host_ip=$(ip -json -4 route get 1.1.1.1 2>/dev/null | jq -er '.[0].prefsrc' 2>/dev/null || true)
if [[ -z "$host_ip" ]]; then
	host_ip=$(hostname -I | awk '{print $1}')
fi
port=$(sed -n 's/.*:\([0-9][0-9]*\)$/\1/p' "$evidence/fixture-origin.txt" | head -n1)
[[ -n "$port" ]] || { echo "could not parse fixture port" >&2; exit 3; }
fixture_url="http://$host_ip:$port/feed.xml"
printf 'fixture_host=%s\nfixture_url=%s\n' "$host_ip" "$fixture_url" > "$evidence/fixture.txt"

control=$runner_temp/nnw-session
rm -rf -- "$control"
mkdir -m 700 -p "$control"
session_pid=
swift_evidence="$evidence/swift"

cleanup() {
	if [[ -n "$session_pid" ]]; then
		touch "$control/stop" 2>/dev/null || true
		timeout 30 tail --pid="$session_pid" -f /dev/null 2>/dev/null || kill "$session_pid" 2>/dev/null || true
	fi
	kill "$fixture_pid" 2>/dev/null || true
	pkill -9 -f 'x86sim' 2>/dev/null || true
	pkill -9 -f 'session.py.*nnw-session' 2>/dev/null || true
	pkill -9 -f 'rss-server.py' 2>/dev/null || true
	if [[ "$booted_here" == 1 && -f "$x86sim_ci" ]]; then
		bash "$x86sim_ci" collect "$evidence/x86sim" >/dev/null 2>&1 || true
		bash "$x86sim_ci" down --delete >/dev/null 2>&1 || true
	elif [[ "$booted_here" == 1 && -n "$device" ]]; then
		"$x86sim_bin" stop "$device" >/dev/null 2>&1 || true
		"$x86sim_bin" device delete "$device" --stop >/dev/null 2>&1 || true
	fi
}
trap cleanup EXIT

[[ -n "$x86sim_bin" ]] || { echo "x86sim is not on PATH" >&2; exit 4; }
bash "$root/shared/setup/x86sim-userns.sh" >> "$evidence/provision.log" 2>&1 || true
if [[ -z "$device" ]]; then
	if [[ ! -f "$x86sim_ci" ]]; then
		echo "no device supplied and x86sim-ci.sh is unavailable" >&2
		exit 4
	fi
	bash "$x86sim_ci" prepare >> "$evidence/provision.log" 2>&1
	device=$(bash "$x86sim_ci" boot 1 | tail -n1)
	booted_here=1
fi
[[ -n "$device" ]] || { echo "x86Sim did not return a device" >&2; exit 4; }
printf 'device=%s\nfidelity=%s\n' "$device" "$fidelity" | tee -a "$evidence/fixture.txt"

# Install once and capture the real launch console. The UITA driver cannot
# surface a fatal Swift/ObjC exit reason, and the app is expected to be
# long-lived; a 20 s attached launch is enough to catch an early crash.
"$x86sim_bin" --phone "$device" install "$app" > "$evidence/x86sim-install.log" 2>&1 || true
set +e
timeout 20 "$x86sim_bin" --phone "$device" launch --console "$bundle" > "$evidence/x86sim-console.log" 2>&1
console_status=$?
set -e
printf 'console_launch_status=%s\n' "$console_status" > "$evidence/x86sim-console-status.txt"
timeout 20 "$x86sim_bin" --phone "$device" logs "$bundle" > "$evidence/x86sim-logs.txt" 2>&1 || true
timeout 20 "$x86sim_bin" --phone "$device" app-state "$bundle" > "$evidence/x86sim-app-state.txt" 2>&1 || true

# Start process sampling for CPU/RSS evidence.
bash "$root/apps/06-netnewswire/scripts/sample-processes.sh" "$evidence/process-samples.csv" &
sampler_pid=$!

token_file="$control/token"
token_hash=$(python3 - "$token_file" <<'PY'
from hashlib import sha256
from pathlib import Path
from secrets import token_hex
import sys
token = token_hex(32)
Path(sys.argv[1]).write_text(token + "\n")
print(sha256(token.encode()).hexdigest())
PY
)

UI_TEST_TARGET=ios \
UI_TEST_TRANSPORT=local \
UI_TEST_STARTUP_TIMEOUT=180 \
UI_TEST_DURATION="$duration" \
UI_TEST_DEVICE="$device" \
UI_TEST_TOKEN_SHA256="$token_hash" \
UI_TEST_IOS_BACKEND=x86sim \
UI_TEST_IOS_X86SIM="$x86sim_bin" \
UI_TEST_IOS_X86SIM_LONG_INSTALL=1 \
UI_TEST_IOS_X86SIM_TEXT_MODE=software-targeted \
UI_TEST_APP_IDS="$bundle" \
UI_TEST_APP_INSTALLS="$(jq -cn --arg id "$bundle" --arg path "$app" '{($id):$path}')" \
setsid python3 -u "$uita/session.py" "$control" </dev/null >"$control/server.log" 2>&1 &
session_pid=$!

for _ in $(seq 1 240); do
	[[ -s "$control/connection.json" ]] && break
	kill -0 "$session_pid" 2>/dev/null || break
	sleep 1
done
if [[ ! -s "$control/connection.json" ]]; then
	echo "the ui-test-actions session did not publish a connection" >&2
	tail -n 60 "$control/server.log" >&2 || true
	exit 5
fi

video_pid=
if [[ "${NNW_RECORD_VIDEO:-0}" == 1 ]]; then
	"$x86sim_bin" --phone "$device" io recordVideo --secs "${NNW_VIDEO_SECS:-15}" \
		"$evidence/display-$mode.mp4" >"$evidence/record-video.log" 2>&1 &
	video_pid=$!
fi

set +e
UITA_DIR="$uita" python3 -u "$root/apps/06-netnewswire/uitests/run_uitests.py" \
	--control "$control" --app "$app" --bundle "$bundle" \
	--feed-url "$fixture_url" --evidence "$evidence" --mode "$mode" --duration "$duration" \
	--stability-cycles "${NNW_STABILITY_CYCLES:-0}"
suite_status=$?
set -e
timeout 30 "$x86sim_bin" --phone "$device" logs "$bundle" > "$evidence/app-logs.txt" 2>&1 || true
timeout 20 "$x86sim_bin" --phone "$device" snapshot > "$evidence/screen.txt" 2>&1 || true
if [[ -n "$video_pid" ]]; then
	wait "$video_pid" 2>/dev/null || true
	if [[ -s "$evidence/display-$mode.mp4" ]] && command -v ffprobe >/dev/null 2>&1; then
		ffprobe -v error -count_frames -select_streams v:0 \
			-show_entries stream=nb_read_frames,avg_frame_rate,width,height \
			-of json "$evidence/display-$mode.mp4" > "$evidence/display-$mode.json" 2>/dev/null || true
	fi
fi
set -e
set -e

touch "$control/stop" 2>/dev/null || true
for _ in $(seq 1 60); do
	kill -0 "$session_pid" 2>/dev/null || break
	sleep 1
done
kill "$sampler_pid" 2>/dev/null || true
wait "$sampler_pid" 2>/dev/null || true

python3 - "$evidence/process-samples.csv" "$evidence/process-summary.json" <<'PY'
import csv, json, statistics, sys
from pathlib import Path
src, out = Path(sys.argv[1]), Path(sys.argv[2])
rows = []
if src.is_file():
    with src.open() as handle:
        rows = [r for r in csv.DictReader(handle) if r.get("rss_kb")]
def summarize(key):
    values = [int(r[key]) for r in rows if (r.get(key) or "").isdigit()]
    return {"samples": len(values), "median": statistics.median(values) if values else None,
            "max": max(values) if values else None}
summary = {"rss_kb": summarize("rss_kb"), "cpu_percent": summarize("cpu_percent"),
           "matched_processes": sorted({r["comm"] for r in rows})}
out.write_text(json.dumps(summary, indent=2) + "\n")
print(json.dumps(summary, indent=2))
PY

exit "$suite_status"
