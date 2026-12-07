#!/usr/bin/env bash
# Started by the ui-test-actions `launch:` input on the x86sim Linux backend.
#
# The composite action starts the app, waits for `ready`, then holds the job open
# until the session reports completion. This driver detaches, waits for the
# session's connection.json to appear, runs each requested qualification phase,
# then closes the session so the action step can finish.
#
# Environment (all supplied by the workflow job):
#   UI_TEST_ACTIONS_DIR, QUALIFICATION_OUT, QUALIFICATION_PHASE (comma list),
#   QUALIFICATION_BUNDLE_ID, QUALIFICATION_THEME, RUNNER_TEMP, GITHUB_WORKSPACE
set -euo pipefail

: "${UI_TEST_ACTIONS_DIR:?}"
: "${QUALIFICATION_OUT:?}"
: "${RUNNER_TEMP:?}"
: "${GITHUB_WORKSPACE:?}"

bundle_id=${QUALIFICATION_BUNDLE_ID:-org.wikimedia.qualification.wikipedia14}
theme=${QUALIFICATION_THEME:-default}
phases_csv=${QUALIFICATION_PHASE:-harness}
token_file="$RUNNER_TEMP/uit-session-token"

if [[ "${1:-}" == "--run-phases" ]]; then
  mkdir -p "$QUALIFICATION_OUT"
  IFS=',' read -r -a phases <<< "$phases_csv"
  total=${#phases[@]}
  index=0
  status=0

  for raw_phase in "${phases[@]}"; do
    phase=$(printf '%s' "$raw_phase" | tr -d '[:space:]')
    [[ -n "$phase" ]] || continue
    index=$((index + 1))
    release=()
    if (( index == total )); then
      release=(--release)
    fi

    echo "=== phase $phase ($index/$total) ==="
    set +e
    python3 "$GITHUB_WORKSPACE/apps/14-wikipedia-ios/uitest/qualify_wikipedia.py" \
      --agent "$UI_TEST_ACTIONS_DIR/agent.py" \
      --connection-glob "$RUNNER_TEMP/ui-session-*/connection.json" \
      --wait-seconds 900 \
      --token-file "$token_file" \
      --bundle-id "$bundle_id" \
      --phase "$phase" \
      --theme "$theme" \
      "${release[@]}" \
      --out "$QUALIFICATION_OUT" 2>&1 | tee -a "$QUALIFICATION_OUT/driver.log"
    rc=${PIPESTATUS[0]}
    set -e
    echo "phase $phase exit=$rc"
    (( rc == 0 )) || status=$rc
    sleep 1
  done

  echo "driver finished status=$status"
  exit "$status"
fi

mkdir -p "$QUALIFICATION_OUT"
chmod 700 "$QUALIFICATION_OUT"
setsid "$0" --run-phases > "$QUALIFICATION_OUT/driver.log" 2>&1 &
echo "qualification driver started: phases=$phases_csv bundle=$bundle_id pid=$!"
