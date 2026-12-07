#!/usr/bin/env bash
# `launch:` script handed to ui-test-actions (target: ios, ios-backend: x86sim).
# The action runs it inside the job before readiness; it must install and launch the app and return.
#
# Inputs (environment):  APP_BUNDLE — path to the built "Ice Cubes.app"
#                        APP_ID     — bundle identifier
#                        RUNNER_TEMP — device-name file written by ci/setup-baseline.sh
set -euo pipefail
: "${APP_BUNDLE:?}" "${APP_ID:?}" "${RUNNER_TEMP:?}"

device=$(cat "$RUNNER_TEMP/x86sim-device.txt")
bin=${X86SIM_BIN:-$RUNNER_TEMP/x86sim-ci/bin/x86sim}

"$bin" --phone "$device" install "$APP_BUNDLE"
"$bin" --phone "$device" app "$APP_ID"
