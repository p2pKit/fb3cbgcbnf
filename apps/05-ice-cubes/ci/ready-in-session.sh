#!/usr/bin/env bash
# `ready:` script handed to ui-test-actions: succeeds once Ice Cubes is installed and running.
set -euo pipefail
: "${APP_ID:?}" "${RUNNER_TEMP:?}"

device=$(cat "$RUNNER_TEMP/x86sim-device.txt")
bin=${X86SIM_BIN:-$RUNNER_TEMP/x86sim-ci/bin/x86sim}

for _ in $(seq 1 60); do
  if "$bin" --phone "$device" app-state "$APP_ID" --json 2>/dev/null \
      | python3 -c 'import json,sys;d=json.load(sys.stdin);a=d["apps"][0];sys.exit(0 if a["installed"] and a["running"] else 1)'; then
    exit 0
  fi
  sleep 2
done
echo "Ice Cubes did not reach a running state within 120 s" >&2
exit 1
