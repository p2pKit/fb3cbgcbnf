#!/usr/bin/env bash
# Qualification entry point executed by ios-linux/ios-linux-qualification's
# campaign-14app-runner.yml.  The runner has already provisioned xtool, x86sim,
# actool, ui-test-actions and the decrypted Xcode 27.2 slim SDK; it has also
# unset every secret before this script starts.
#
# Inputs (exported by the runner):
#   APP_DIR, CAMPAIGN_DIR, EVIDENCE_DIR, WORK_DIR, XTOOL_BIN, X86SIM_BIN,
#   ACTOOL_BIN, UITA_DIR, SDKROOT_SIM, SDKROOT_IOS, QUAL_PHASE, QUAL_MODE
#
# Read-only policy: the nextcloud/ios checkout is only read.  The only file
# added to it is Firebase's public mock GoogleService-Info.plist, exactly as
# upstream's own CI does.

set -euo pipefail

APP_REPOSITORY="https://github.com/nextcloud/ios.git"
APP_COMMIT="3171ade58735a5e376f155e5bdc874d65bc27ea1"
APP_TARGET="Nextcloud"

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
fail() { printf '::error::%s\n' "$*" >&2; return 1; }

: "${APP_DIR:?APP_DIR is required}"
: "${EVIDENCE_DIR:?EVIDENCE_DIR is required}"
: "${WORK_DIR:?WORK_DIR is required}"
: "${XTOOL_BIN:?XTOOL_BIN is required}"

mkdir -p "$EVIDENCE_DIR/build" "$EVIDENCE_DIR/logs" "$WORK_DIR"
BUILD_DIR="$WORK_DIR/build"
SOURCE_DIR="$WORK_DIR/app-source"
STATUS="$EVIDENCE_DIR/build/status.json"

phase="${QUAL_PHASE:-all}"
mode="${QUAL_MODE:-both}"
log "phase=$phase mode=$mode xtool=$XTOOL_BIN xtool_rev=${XTOOL_REV:-unknown}"

write_status() {
  python3 - "$STATUS" <<'PY'
import json, os, sys
keys = {
    "source_commit": os.environ.get("SOURCE_COMMIT", ""),
    "xtool_rev": os.environ.get("XTOOL_REV", ""),
    "sim_rev": os.environ.get("SIM_REV", ""),
    "debug_sim": os.environ.get("STAGE_DEBUG_SIM", "not-run"),
    "release_sim": os.environ.get("STAGE_RELEASE_SIM", "not-run"),
    "device_ipa": os.environ.get("STAGE_DEVICE_IPA", "not-run"),
    "unit_tests": os.environ.get("STAGE_UNIT_TESTS", "not-run"),
    "runtime": os.environ.get("STAGE_RUNTIME", "not-run"),
    "note": os.environ.get("STAGE_NOTE", ""),
}
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump(keys, stream, indent=2, sort_keys=True)
    stream.write("\n")
PY
}

trap write_status EXIT

# ---------------------------------------------------------------- source
log "fetching nextcloud/ios@$APP_COMMIT"
if [[ ! -d "$SOURCE_DIR/.git" ]]; then
  git clone --filter=blob:none --no-checkout "$APP_REPOSITORY" "$SOURCE_DIR" 2>&1 | tee "$EVIDENCE_DIR/logs/clone.log"
fi
git -C "$SOURCE_DIR" fetch --depth 1 origin "$APP_COMMIT" 2>&1 | tee -a "$EVIDENCE_DIR/logs/clone.log"
git -C "$SOURCE_DIR" checkout --detach "$APP_COMMIT" 2>&1 | tee -a "$EVIDENCE_DIR/logs/clone.log"
actual="$(git -C "$SOURCE_DIR" rev-parse HEAD)"
[[ "$actual" == "$APP_COMMIT" ]] || { fail "checked out $actual, expected $APP_COMMIT"; exit 1; }
export SOURCE_COMMIT="$actual"
log "source commit verified: $actual"

# Upstream's xcode.yml downloads Firebase's public mock plist; the project's
# resource phase references it and FirebaseApp.configure reads it at runtime.
if [[ ! -s "$SOURCE_DIR/GoogleService-Info.plist" ]]; then
  curl --fail --silent --show-error --location \
    "https://raw.githubusercontent.com/firebase/quickstart-ios/master/mock-GoogleService-Info.plist" \
    -o "$SOURCE_DIR/GoogleService-Info.plist"
fi
python3 - "$SOURCE_DIR/GoogleService-Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as stream:
    data = plistlib.load(stream)
if not data.get("GOOGLE_APP_ID") and not data.get("PROJECT_ID"):
    raise SystemExit("mock GoogleService-Info.plist is invalid")
print("GoogleService-Info.plist: OK", sorted(data)[:4])
PY

# ------------------------------------------------------------- static audit
log "running static project audit"
python3 "$APP_DIR/audit_project.py" --source "$SOURCE_DIR" --json "$EVIDENCE_DIR/build/audit.json" \
  --markdown "$EVIDENCE_DIR/build/AUDIT.md" > "$EVIDENCE_DIR/logs/audit.log" 2>&1 || true
if [[ -f "$EVIDENCE_DIR/build/audit.json" ]]; then
  python3 - "$EVIDENCE_DIR/build/audit.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
print(f"targets={len(data['project']['targets'])} "
      f"app_swift={data['app_target']['swift_sources']} "
      f"app_objc={data['app_target']['objc_sources']} "
      f"pins={data['dependencies']['count']} "
      f"blockers={','.join(b['id'] for b in data['blockers'])}")
PY
fi

# ------------------------------------------------------------- manifest
mkdir -p "$BUILD_DIR"

# Stage the one binary package whose headers are needed by the bridging header
# (OpenSSL-Package 3.6.5000, the exact pin in Package.resolved).  The v2
# manifest can express prebuilt xcframeworks; source-built packages remain
# blocked and are recorded by the audit.
OPENSSL_XCFRAMEWORK=""
OPENSSL_DIR="$WORK_DIR/openssl"
mkdir -p "$OPENSSL_DIR"
if curl --fail --silent --show-error --location --retry 2 --max-time 300 \
    "https://github.com/krzyzanowskim/OpenSSL/releases/download/3.6.5000/OpenSSL.xcframework.zip" \
    -o "$OPENSSL_DIR/OpenSSL.xcframework.zip"; then
  sha256sum "$OPENSSL_DIR/OpenSSL.xcframework.zip" | tee "$EVIDENCE_DIR/logs/openssl-sha256.txt"
  if unzip -q -o "$OPENSSL_DIR/OpenSSL.xcframework.zip" -d "$OPENSSL_DIR"; then
    OPENSSL_XCFRAMEWORK="$OPENSSL_DIR/OpenSSL.xcframework"
    log "staged OpenSSL.xcframework"
  fi
fi

generate_manifest() {
  local configuration=$1
  local extra=()
  if [[ -n "$OPENSSL_XCFRAMEWORK" ]]; then
    extra=(--openssl-xcframework "$OPENSSL_XCFRAMEWORK")
  fi
  python3 "$APP_DIR/prepare_build.py" \
    --source "$SOURCE_DIR" \
    --output "$BUILD_DIR/xtool.yml" \
    --configuration "$configuration" \
    --notes "$BUILD_DIR/build-notes-$configuration.json" \
    "${extra[@]}" \
    > "$EVIDENCE_DIR/logs/manifest-$configuration.log" 2>&1
  cp "$BUILD_DIR/xtool.yml" "$EVIDENCE_DIR/build/xtool-$configuration.yml"
}

run_stage() {
  local name=$1 configuration=$2 triple=$3 extra=${4:-}
  log "=== xtool build: $name ($configuration, $triple) ==="
  generate_manifest "$configuration"
  set +e
  (
    cd "$BUILD_DIR"
    # shellcheck disable=SC2086
    timeout --signal=TERM 2700 "$XTOOL_BIN" dev build \
      --configuration "$configuration" \
      --triple "$triple" \
      --receipt "$EVIDENCE_DIR/build/receipt-$name.json" \
      $extra 2>&1
  ) | tee "$EVIDENCE_DIR/logs/build-$name.log"
  local status=${PIPESTATUS[0]}
  set -e
  if [[ $status -eq 0 ]]; then
    log "=== $name: SUCCESS ==="
  else
    log "=== $name: FAILED (exit $status) ==="
  fi
  return "$status"
}

STAGE_DEBUG_SIM="failed"
STAGE_RELEASE_SIM="not-run"
STAGE_DEVICE_IPA="not-run"
STAGE_UNIT_TESTS="not-run"
STAGE_RUNTIME="not-run"

if run_stage debug-simulator debug arm64-apple-ios-simulator; then
  STAGE_DEBUG_SIM="passed"
  APP_BUNDLE="$BUILD_DIR/xtool/${APP_TARGET}.app"
  if [[ -d "$APP_BUNDLE" ]]; then
    ditto "$APP_BUNDLE" "$EVIDENCE_DIR/build/Nextcloud-debug.app" 2>/dev/null || cp -a "$APP_BUNDLE" "$EVIDENCE_DIR/build/Nextcloud-debug.app"
    log "debug app: $(du -sh "$APP_BUNDLE" | cut -f1)"
  fi
  STAGE_RELEASE_SIM="failed"
  if run_stage release-simulator release arm64-apple-ios-simulator; then
    STAGE_RELEASE_SIM="passed"
  fi
  STAGE_DEVICE_IPA="failed"
  if run_stage device-release release arm64-apple-ios --ipa; then
    STAGE_DEVICE_IPA="passed"
    cp "$BUILD_DIR/xtool/${APP_TARGET}.ipa" "$EVIDENCE_DIR/build/" 2>/dev/null || true
  fi
  STAGE_UNIT_TESTS="blocked: no .xctest/.xctestrun product exists for an external host build"
else
  STAGE_NOTE="debug simulator build failed; later stages not attempted"
fi

# Runtime phases must not silently succeed when no app was produced.
if [[ "$phase" != "build" ]]; then
  if [[ -d "$BUILD_DIR/xtool/${APP_TARGET}.app" && "$STAGE_DEBUG_SIM" == "passed" ]]; then
    STAGE_RUNTIME="started"
    if bash "$APP_DIR/run-runtime.sh"; then
      STAGE_RUNTIME="passed"
    else
      STAGE_RUNTIME="failed"
    fi
  else
    STAGE_RUNTIME="blocked: no simulator .app"
  fi
fi

# Human-readable summary for the evidence artifact.
{
  echo "# Build evidence — nextcloud/ios@$APP_COMMIT"
  echo
  echo "- xtool: ${XTOOL_REV:-unknown}"
  echo "- x86sim: ${SIM_REV:-unknown}"
  echo "- Debug simulator .app: $STAGE_DEBUG_SIM"
  echo "- Release simulator .app: $STAGE_RELEASE_SIM"
  echo "- ARM64 iPhoneOS Release .ipa/.dSYM: $STAGE_DEVICE_IPA"
  echo "- Unit tests: $STAGE_UNIT_TESTS"
  echo "- Runtime/UITA: $STAGE_RUNTIME"
  echo
  echo "See logs/build-*.log for the exact compiler or manifest failure."
} > "$EVIDENCE_DIR/build/SUMMARY.md"

if [[ "$STAGE_DEBUG_SIM" == "passed" ]]; then
  exit 0
fi
exit 1
