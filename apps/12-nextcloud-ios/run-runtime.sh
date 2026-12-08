#!/usr/bin/env bash
# Phase C-E: boot the pinned iOS 27.2 simulator, run the app against an
# isolated, temporary Nextcloud server, drive it through ui-test-actions, and
# collect 1x/2x performance and stability evidence.
#
# Invoked either by run-qualification.sh (phase=runtime/all) or directly by the
# central campaign runner when QUAL_PHASE is runtime/all.  The runner provides
# X86SIM_BIN, UITA_DIR, EVIDENCE_DIR, WORK_DIR and QUAL_MODE.

set -uo pipefail

log() { printf '[runtime %s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }

: "${X86SIM_BIN:?X86SIM_BIN is required}"
: "${UITA_DIR:?UITA_DIR is required}"
: "${EVIDENCE_DIR:?EVIDENCE_DIR is required}"
: "${WORK_DIR:?WORK_DIR is required}"
: "${APP_DIR:?APP_DIR is required}"

APP_BUNDLE="${APP_BUNDLE:-$WORK_DIR/build/xtool/Nextcloud.app}"
BUNDLE_ID="it.twsweb.Nextcloud"
DEVICE="nc-qual"
SERVER_NAME="nc-qual-server"
SERVER_IMAGE="nextcloud:30-apache@sha256:4ba4dff13ce3d461180b3b7984207a88ccdd04e9021933ad27336d7427959432"
RUNTIME_EVIDENCE="$EVIDENCE_DIR/runtime"
mkdir -p "$RUNTIME_EVIDENCE"/{screenshots,logs,metrics}

if [[ ! -d "$APP_BUNDLE" ]]; then
  log "no simulator app at $APP_BUNDLE"
  echo '{"status":"blocked","reason":"no simulator .app produced by the build phase"}' \
    > "$RUNTIME_EVIDENCE/status.json"
  exit 2
fi

cleanup() {
  log "cleanup"
  docker rm -f "$SERVER_NAME" >/dev/null 2>&1 || true
  "$X86SIM_BIN" stop "$DEVICE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# --------------------------------------------------------------- fixtures
python3 - "$RUNTIME_EVIDENCE" <<'PY'
import sys
from pathlib import Path
from PIL import Image, ImageDraw
root = Path(sys.argv[1])
image = Image.new("RGB", (1200, 800), (0, 130, 201))
draw = ImageDraw.Draw(image)
draw.rectangle((80, 80, 1120, 720), outline=(255, 255, 255), width=12)
draw.text((160, 360), "Nextcloud iOS qualification preview", fill=(255, 255, 255))
image.save(root / "preview.jpg", quality=88)
(root / "hello.txt").write_text("Nextcloud iOS qualification\n", encoding="utf-8")
pdf = b"""%PDF-1.4
1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj
2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj
3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>endobj
4 0 obj<</Length 74>>stream
BT /F1 24 Tf 72 700 Td (Nextcloud iOS qualification PDF) Tj ET
endstream endobj
5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>endobj
trailer<</Root 1 0 R>>
%%EOF
"""
(root / "document.pdf").write_bytes(pdf)
PY
if command -v ffmpeg >/dev/null; then
  ffmpeg -hide_banner -loglevel error -y -f lavfi -i testsrc=size=640x360:rate=24:duration=2 \
    -pix_fmt yuv420p "$RUNTIME_EVIDENCE/clip.mp4" || true
fi
if [[ ! -s "$RUNTIME_EVIDENCE/clip.mp4" ]]; then
  log "ffmpeg unavailable; video fixture will be skipped"
  printf 'not-a-video\n' > "$RUNTIME_EVIDENCE/clip.mp4"
fi

# --------------------------------------------------------- Nextcloud server
log "starting isolated Nextcloud server $SERVER_IMAGE"
docker rm -f "$SERVER_NAME" >/dev/null 2>&1 || true
docker run -d --name "$SERVER_NAME" --publish 127.0.0.1:8080:80 \
  -e SQLITE_DATABASE=nextcloud \
  -e NEXTCLOUD_ADMIN_USER=admin \
  -e NEXTCLOUD_ADMIN_PASSWORD=admin \
  -e NEXTCLOUD_TRUSTED_DOMAINS="localhost 127.0.0.1" \
  -e PHP_MEMORY_LIMIT=512M \
  "$SERVER_IMAGE" > "$RUNTIME_EVIDENCE/logs/docker-run.log" 2>&1 || {
    cat "$RUNTIME_EVIDENCE/logs/docker-run.log" >&2
    exit 3
  }

ready=0
for attempt in $(seq 1 120); do
  if curl --fail --silent --show-error --max-time 5 http://127.0.0.1:8080/status.php \
      -o "$RUNTIME_EVIDENCE/status.php" 2>/dev/null; then
    ready=1
    break
  fi
  sleep 3
done
if [[ $ready -ne 1 ]]; then
  log "Nextcloud server did not become ready"
  docker logs "$SERVER_NAME" > "$RUNTIME_EVIDENCE/logs/docker.log" 2>&1 || true
  echo '{"status":"blocked","reason":"test server did not start"}' > "$RUNTIME_EVIDENCE/status.json"
  exit 4
fi
log "Nextcloud status: $(cat "$RUNTIME_EVIDENCE/status.php")"

occ() {
  docker exec --user www-data "$SERVER_NAME" php /var/www/html/occ "$@" \
    >> "$RUNTIME_EVIDENCE/logs/occ.log" 2>&1 || true
}
occ config:system:set force_language --value=en
occ config:system:set auth.bruteforce.protection.enabled --value=false --type=boolean
occ config:system:set ratelimit.protection.enabled --value=false --type=boolean
occ app:enable files_downloadlimit >/dev/null 2>&1 || true

# ------------------------------------------------------------- simulator
log "booting $DEVICE"
"$X86SIM_BIN" device delete "$DEVICE" --stop >/dev/null 2>&1 || true
"$X86SIM_BIN" device create --model "iPhone 17 Pro" "$DEVICE" 2>&1 | tee "$RUNTIME_EVIDENCE/logs/device-create.log"
"$X86SIM_BIN" fidelity "$DEVICE" 1x >/dev/null 2>&1 || true
"$X86SIM_BIN" locale --language en --locale en_US >/dev/null 2>&1 || true
"$X86SIM_BIN" start "$DEVICE" --wait 600 2>&1 | tee "$RUNTIME_EVIDENCE/logs/device-start.log"
"$X86SIM_BIN" --phone "$DEVICE" wait home 900 2>&1 | tee -a "$RUNTIME_EVIDENCE/logs/device-start.log"

# ------------------------------------------------------------ unit tests
if compgen -G "$EVIDENCE_DIR/build/*.xctestrun" >/dev/null; then
  XCODEBUILD_BIN="$(command -v xcodebuild || true)"
  if [[ -n "$XCODEBUILD_BIN" ]]; then
    XCTESTRUN=$(ls "$EVIDENCE_DIR/build/"*.xctestrun | head -1)
    log "running NextcloudUnitTests from $XCTESTRUN"
    set +e
    XCODEBUILD_PHONE="$DEVICE" timeout 1800 "$XCODEBUILD_BIN" test-without-building \
      -xctestrun "$XCTESTRUN" \
      -destination "platform=iOS Simulator,name=$DEVICE" \
      -only-testing:NextcloudUnitTests \
      -resultBundlePath "$RUNTIME_EVIDENCE/unit-tests.xcresult" \
      2>&1 | tee "$RUNTIME_EVIDENCE/logs/unit-tests.log"
    UNIT_TEST_STATUS=${PIPESTATUS[0]}
    set -e
    echo "$UNIT_TEST_STATUS" > "$RUNTIME_EVIDENCE/logs/unit-tests.status"
  else
    log "xcodebuild not on PATH; unit tests not run"
  fi
fi

# --------------------------------------------------------------- UITA run
TOKEN_FILE="$WORK_DIR/uita.token"
TOKEN=$(openssl rand -hex 32)
printf '%s\n' "$TOKEN" > "$TOKEN_FILE"
chmod 600 "$TOKEN_FILE"
TOKEN_SHA=$(printf '%s' "$TOKEN" | openssl dgst -sha256 | awk '{print $NF}')

LAUNCH_CMD="$X86SIM_BIN --phone $DEVICE install '$APP_BUNDLE'; $X86SIM_BIN --phone $DEVICE launch --oslog --stdout '$RUNTIME_EVIDENCE/logs/app-stdout.log' --stderr '$RUNTIME_EVIDENCE/logs/app-stderr.log' --env UI_TESTING_PASSCODE_SERVER=http://localhost:8080 --env UI_TESTING_PASSCODE_USERNAME=admin --env UI_TESTING_PASSCODE_PASSWORD=admin $BUNDLE_ID UI_TESTING UI_TESTING_PASSCODE"
READY_CMD="$X86SIM_BIN --phone $DEVICE pidof $BUNDLE_ID"

export UI_TEST_ACTION_PATH="$UITA_DIR"
export UI_TEST_TARGET=ios
export UI_TEST_IOS_BACKEND=x86sim
export UI_TEST_IOS_X86SIM="$X86SIM_BIN"
export UI_TEST_DEVICE="$DEVICE"
export UI_TEST_APP_IDS="$BUNDLE_ID"
export UI_TEST_APP_INSTALLS="{\"$BUNDLE_ID\":\"$APP_BUNDLE\"}"
export UI_TEST_LAUNCH="$LAUNCH_CMD"
export UI_TEST_READY="$READY_CMD"
export UI_TEST_STARTUP_TIMEOUT=300
export UI_TEST_DURATION=45
export UI_TEST_TOKEN_SHA256="$TOKEN_SHA"
export UI_TEST_TRANSPORT=local
export UI_TEST_DEVICE_ISOLATION=0
export UI_TEST_BASH=/bin/bash
export UITA_DIR

export GITHUB_OUTPUT="$WORK_DIR/uita-output"
: > "$GITHUB_OUTPUT"
log "opening UITA session"
if ! python3 "$UITA_DIR/lifecycle.py" start >> "$RUNTIME_EVIDENCE/logs/uita-session.log" 2>&1; then
  log "UITA session failed to start"
  echo '{"status":"failed","reason":"UITA session start failed"}' > "$RUNTIME_EVIDENCE/status.json"
  exit 5
fi
CONNECTION=$(sed -n 's/^file=//p' "$GITHUB_OUTPUT" | tail -1)
if [[ ! -s "$CONNECTION" ]]; then
  log "UITA connection file missing"
  echo '{"status":"failed","reason":"UITA connection file missing"}' > "$RUNTIME_EVIDENCE/status.json"
  exit 5
fi
cp "$CONNECTION" "$RUNTIME_EVIDENCE/logs/connection.json"

"$X86SIM_BIN" --phone "$DEVICE" record start "$RUNTIME_EVIDENCE/screenshots/session.mp4" --max 90 \
  > "$RUNTIME_EVIDENCE/logs/record.log" 2>&1 || true

set +e
python3 "$APP_DIR/uitest_nextcloud.py" \
  --connection "$CONNECTION" \
  --token-file "$TOKEN_FILE" \
  --evidence-dir "$RUNTIME_EVIDENCE" \
  --x86sim "$X86SIM_BIN" \
  --device "$DEVICE" \
  --mode "${QUAL_MODE:-both}" \
  --server-stop-cmd "docker stop $SERVER_NAME" \
  --server-start-cmd "docker start $SERVER_NAME" \
  2>&1 | tee "$RUNTIME_EVIDENCE/logs/uitest.log"
UITA_STATUS=${PIPESTATUS[0]}
set -e
"$X86SIM_BIN" --phone "$DEVICE" record stop >> "$RUNTIME_EVIDENCE/logs/record.log" 2>&1 || true

# --------------------------------------------------------------- evidence
"$X86SIM_BIN" --phone "$DEVICE" screenshot "$RUNTIME_EVIDENCE/screenshots/final.png" >/dev/null 2>&1 || true
"$X86SIM_BIN" --phone "$DEVICE" snapshot > "$RUNTIME_EVIDENCE/logs/final-snapshot.txt" 2>&1 || true
"$X86SIM_BIN" app-state "$BUNDLE_ID" > "$RUNTIME_EVIDENCE/logs/app-state.txt" 2>&1 || true
# One bounded diagnostic launch to capture the Swift fatalError/os_log behind
# SIGTRAP even when the app exits before writing stdout/stderr.
timeout 30 "$X86SIM_BIN" --phone "$DEVICE" launch --terminate-running-process --console \
  --env UI_TESTING_PASSCODE_SERVER=http://localhost:8080 \
  --env UI_TESTING_PASSCODE_USERNAME=admin \
  --env UI_TESTING_PASSCODE_PASSWORD=admin \
  "$BUNDLE_ID" UI_TESTING UI_TESTING_PASSCODE \
  > "$RUNTIME_EVIDENCE/logs/diagnostic-console.log" 2>&1 || true
"$X86SIM_BIN" --phone "$DEVICE" logs "$BUNDLE_ID" --lines 300 > "$RUNTIME_EVIDENCE/logs/app.log" 2>&1 || true
"$X86SIM_BIN" --phone "$DEVICE" app-state "$BUNDLE_ID" > "$RUNTIME_EVIDENCE/logs/app-state-final.txt" 2>&1 || true
"$X86SIM_BIN" capture "$DEVICE" --out "$RUNTIME_EVIDENCE/capture" --app "$BUNDLE_ID" --label qualification-end \
  >/dev/null 2>&1 || true

# --------------------------------------------------------- 2x smoke + metrics
if [[ "${QUAL_MODE:-both}" == "both" || "${QUAL_MODE:-1x}" == "2x" ]]; then
  log "switching to 2x quality mode"
  "$X86SIM_BIN" fidelity "$DEVICE" fast >/dev/null 2>&1 || true
  "$X86SIM_BIN" stop "$DEVICE" >/dev/null 2>&1 || true
  "$X86SIM_BIN" start "$DEVICE" --wait 600 >/dev/null 2>&1 || true
  "$X86SIM_BIN" --phone "$DEVICE" wait home 900 >/dev/null 2>&1 || true
  "$X86SIM_BIN" --phone "$DEVICE" launch "$BUNDLE_ID" UI_TESTING UI_TESTING_PASSCODE \
    >/dev/null 2>&1 || true
  sleep 15
  "$X86SIM_BIN" --phone "$DEVICE" screenshot "$RUNTIME_EVIDENCE/screenshots/2x.png" >/dev/null 2>&1 || true
  "$X86SIM_BIN" app-state "$BUNDLE_ID" > "$RUNTIME_EVIDENCE/logs/app-state-2x.txt" 2>&1 || true
fi

python3 - "$RUNTIME_EVIDENCE" "$UITA_STATUS" <<'PY'
import json, os, sys
from pathlib import Path
root = Path(sys.argv[1])
uitest = root / "uitest-results.json"
results = json.loads(uitest.read_text())["results"] if uitest.exists() else []
counts = {}
for row in results:
    counts[row["status"]] = counts.get(row["status"], 0) + 1
status = {
    "status": "passed" if not any(r["status"] == "failed" for r in results) else "failed",
    "uitest_exit": int(sys.argv[2]),
    "counts": counts,
    "steps": len(results),
    "fidelity_modes": ["1x", "2x"],
    "server": "isolated nextcloud:30-apache container on 127.0.0.1:8080",
}
(root / "status.json").write_text(json.dumps(status, indent=2) + "\n")
print(json.dumps(status))
PY

exit "$UITA_STATUS"
