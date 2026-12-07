#!/usr/bin/env bash
# An isolated, temporary Home Assistant instance for qualification runs.
#
# The instance is seeded from the application's own E2E fixture
# (`.github/e2e/homeassistant`: a pre-created owner, `citest`, and the
# `mobile_app` / `websocket_api` integrations), installed from PyPI into a
# throwaway virtualenv, and never touches the checkout or any real system.
#
# This mirrors `.github/workflows/e2e.yml` upstream, which does the same on a
# macOS runner because GitHub's macOS runners have no Docker daemon. The Linux
# runner does have Docker, but PyPI keeps the seeded `.storage` authoritative
# and avoids a registry pull on every qualification run.
#
# Usage:
#   ha-isolated-instance.sh start  --app DIR --work DIR [--version latest|dev|X.Y.Z]
#   ha-isolated-instance.sh verify --app DIR --work DIR --url URL [--summary FILE]
#   ha-isolated-instance.sh stop   --work DIR
#
# Exit codes: 0 ok, 2 usage, 3 already running, 4 did not become reachable.
set -euo pipefail

APP=
WORK=
VERSION=latest
URL=http://localhost:8123
SUMMARY=

usage() { sed -n '2,22p' "$0"; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    start|verify|stop) ACTION=$1; shift ;;
    --app) APP=$2; shift 2 ;;
    --work) WORK=$2; shift 2 ;;
    --version) VERSION=$2; shift 2 ;;
    --url) URL=$2; shift 2 ;;
    --summary) SUMMARY=$2; shift 2 ;;
    -h|--help) usage ;;
    *) echo "unknown argument: $1" >&2; usage ;;
  esac
done

: "${ACTION:?action required}"
: "${WORK:?--work required}"
mkdir -p "$WORK"

case "$ACTION" in
  start)
    : "${APP:?--app required}"
    if [[ -f "$WORK/hass.pid" ]] && kill -0 "$(cat "$WORK/hass.pid")" 2>/dev/null; then
      echo "Home Assistant already running (pid $(cat "$WORK/hass.pid"))" >&2
      exit 3
    fi

    # A copy, because Home Assistant rewrites .storage, drops a database and a
    # lock file, and would otherwise leave the checkout dirty.
    rm -rf "$WORK/config"
    cp -R "$APP/.github/e2e/homeassistant" "$WORK/config"
    mkdir -p "$WORK/config"

    python3 -m venv "$WORK/venv"
    "$WORK/venv/bin/pip" --disable-pip-version-check install --quiet --upgrade pip wheel
    case "$VERSION" in
      dev)
        git clone --quiet --depth 1 --branch dev https://github.com/home-assistant/core "$WORK/core"
        SPEC="$WORK/core"
        ;;
      latest) SPEC=homeassistant ;;
      *) SPEC="homeassistant==$VERSION" ;;
    esac
    "$WORK/venv/bin/pip" --disable-pip-version-check install --quiet "$SPEC"
    "$WORK/venv/bin/hass" --version | tee "$WORK/hass-version.txt"

    nohup "$WORK/venv/bin/hass" --config "$WORK/config" \
      > "$WORK/hass-stdout.log" 2>&1 &
    echo "$!" > "$WORK/hass.pid"
    echo "started Home Assistant pid $(cat "$WORK/hass.pid")"
    ;;

  verify)
    : "${APP:?--app required}"
    [[ -f "$WORK/hass.pid" ]] || { echo "Home Assistant is not running" >&2; exit 1; }

    # 120 x 5 s: the first start installs the requirements of every integration
    # in default_config, none of which is cached on a fresh runner.
    for _ in $(seq 1 120); do
      if ! kill -0 "$(cat "$WORK/hass.pid")" 2>/dev/null; then
        echo "Home Assistant exited before it became reachable" >&2
        tail -n 80 "$WORK/hass-stdout.log" >&2 || true
        exit 4
      fi
      if curl -fsS -o /dev/null "$URL/manifest.json"; then
        echo "Home Assistant reachable at $URL"
        break
      fi
      sleep 5
    done
    curl -fsS -o /dev/null "$URL/manifest.json" || { echo "not reachable at $URL" >&2; exit 4; }

    args=(
      --url "$URL"
      --username "${HA_USERNAME:-citest}"
      --password "${HA_PASSWORD:-h7jk99&U}"
      --timeout 300
      --require-component mobile_app
      --require-component websocket_api
      --output "$WORK/homeassistant-config.json"
    )
    [[ -n "$SUMMARY" ]] && args+=(--summary "$SUMMARY")
    python3 "$APP/Tools/home_assistant_e2e_auth.py" "${args[@]}"
    ;;

  stop)
    if [[ -f "$WORK/hass.pid" ]]; then
      kill "$(cat "$WORK/hass.pid")" 2>/dev/null || true
      for _ in $(seq 1 20); do
        kill -0 "$(cat "$WORK/hass.pid")" 2>/dev/null || break
        sleep 1
      done
      rm -f "$WORK/hass.pid"
    fi
    echo "stopped"
    ;;
esac
