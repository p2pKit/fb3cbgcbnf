#!/usr/bin/env bash
# Thin wrapper around the PINNED ui-test-actions session lifecycle so a single
# Actions job can open a session, drive it, and close it.
#
# It calls the pinned upstream entry point (`lifecycle.py start`) exactly as the
# composite action does; the only difference is that the session server is left
# running in the background so the following workflow steps can act as the client.
# No upstream file is modified.
#
# Usage:
#   uita-session.sh start <ui-test-actions checkout> <connection-file>
#   uita-session.sh stop  <connection-file>
set -euo pipefail

action=${1:?usage: uita-session.sh start|stop ...}
case "$action" in
  start)
    source_dir=${2:?ui-test-actions checkout}
    connection=${3:?connection file path}
    : "${UI_TEST_TOKEN_SHA256:?}" "${RUNNER_TEMP:?}"

    [[ -f "$source_dir/lifecycle.py" ]] || { echo "missing $source_dir/lifecycle.py" >&2; exit 2; }
    installed=$(cd "$source_dir" && git rev-parse HEAD)
    [[ "$installed" == "${UITA_EXPECTED_SHA:?}" ]] || {
      echo "ui-test-actions checkout $installed != pinned $UITA_EXPECTED_SHA" >&2; exit 2; }

    mkdir -p "$(dirname "$connection")"
    output=$(mktemp "$RUNNER_TEMP/uita-output.XXXXXX")
    set +e
    GITHUB_OUTPUT=$output python3 "$source_dir/lifecycle.py" start
    status=$?
    set -e
    if (( status != 0 )); then
      echo "the pinned UI session failed to start (exit $status)" >&2
      exit "$status"
    fi
    published=$(sed -n 's/^file=//p' "$output")
    rm -f "$output"
    [[ -n "$published" && -f "$published" ]] || { echo "session did not publish a connection file" >&2; exit 3; }
    cp -- "$published" "$connection"
    chmod 600 "$connection"
    echo "session_connection=$connection"
    ;;
  stop)
    connection=${2:?connection file path}
    work=$(dirname "$(readlink -f "$connection")")
    [[ -f "$connection" ]] && touch "$work/stop" || true
    for _ in $(seq 1 40); do
      pgrep -f "session.py $work" > /dev/null 2>&1 || { echo "session_closed=1"; exit 0; }
      sleep 0.5
    done
    pkill -f "session.py $work" 2>/dev/null || true
    echo "session_closed=forced"
    ;;
  *)
    echo "unknown action: $action" >&2
    exit 2
    ;;
esac
