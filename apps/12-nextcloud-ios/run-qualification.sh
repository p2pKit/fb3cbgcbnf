#!/usr/bin/env bash
# Qualification entry point executed by ios-linux/ios-linux-qualification's
# campaign-14app-runner.yml.  The runner has already provisioned xtool, x86sim,
# actool, ui-test-actions and the decrypted Xcode 27.2 slim SDK; it has also
# unset every secret before this script starts.
#
# Two build routes are attempted:
#   1. Apple's open-source Swift Build + Linux xcodebuild (x86sim dev setup
#      swiftbuild).  This understands .xcodeproj targets, extensions, Swift
#      packages, Info.plist processing, intent definitions and Interface
#      Builder, so it is the primary route.
#   2. The pinned xtool v2 original-host manifest, kept as a diagnostic
#      fallback and to preserve evidence for ios-linux/xtool#20.
#
# Read-only policy: the nextcloud/ios checkout is only read.  The only file
# added to it is Firebase's public mock GoogleService-Info.plist, exactly as
# upstream's own CI does.

set -euo pipefail

APP_REPOSITORY="https://github.com/nextcloud/ios.git"
APP_COMMIT="3171ade58735a5e376f155e5bdc874d65bc27ea1"
APP_TARGET="Nextcloud"
SCHEME="Nextcloud"

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
fail() { printf '::error::%s\n' "$*" >&2; return 1; }

: "${APP_DIR:?APP_DIR is required}"
: "${EVIDENCE_DIR:?EVIDENCE_DIR is required}"
: "${WORK_DIR:?WORK_DIR is required}"
: "${XTOOL_BIN:?XTOOL_BIN is required}"

mkdir -p "$EVIDENCE_DIR/build" "$EVIDENCE_DIR/logs" "$WORK_DIR"
BUILD_DIR="$WORK_DIR/build"
mkdir -p "$BUILD_DIR"
SOURCE_DIR="$WORK_DIR/app-source"
STATUS="$EVIDENCE_DIR/build/status.json"

phase="${QUAL_PHASE:-all}"
mode="${QUAL_MODE:-both}"
log "phase=$phase mode=$mode xtool=$XTOOL_BIN xtool_rev=${XTOOL_REV:-unknown}"

write_status() {
  python3 - "$STATUS" "${SOURCE_COMMIT:-}" "${XTOOL_REV:-}" "${SIM_REV:-}" \
    "${STAGE_NATIVE_DEBUG:-not-run}" "${STAGE_DEBUG_SIM:-not-run}" \
    "${STAGE_RELEASE_SIM:-not-run}" "${STAGE_DEVICE_IPA:-not-run}" \
    "${STAGE_UNIT_TESTS:-not-run}" "${STAGE_RUNTIME:-not-run}" "${STAGE_NOTE:-}" <<'PY'
import json, sys
keys = dict(zip(
    ("source_commit", "xtool_rev", "sim_rev", "native_debug", "debug_sim",
     "release_sim", "device_ipa", "unit_tests", "runtime", "note"),
    sys.argv[2:],
))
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

STAGE_NATIVE_DEBUG="not-run"
STAGE_DEBUG_SIM="not-run"
STAGE_RELEASE_SIM="not-run"
STAGE_DEVICE_IPA="not-run"
STAGE_UNIT_TESTS="not-run"
STAGE_RUNTIME="not-run"

# ============================================================ native route
# Apple's Swift Build with sweetpad's Linux xcodebuild front end.  Installed in
# about a minute; understands the real project graph (targets, extensions,
# SwiftPM, intentbuilder, ibtool, actool).
NATIVE_DEBUG_APP=""
XCODEBUILD=""
if [[ -n "${X86SIM_BIN:-}" ]]; then
  xsim="$X86SIM_BIN"
  log "installing Swift Build (x86sim dev setup swiftbuild)"
  if timeout 900 "$xsim" dev setup swiftbuild > "$EVIDENCE_DIR/logs/swiftbuild-setup.log" 2>&1; then
    export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
    if command -v xcodebuild >/dev/null; then
      XCODEBUILD="$(command -v xcodebuild)"
      log "xcodebuild: $("$XCODEBUILD" -version 2>&1 | tr '\n' ' ')"
      "$XCODEBUILD" -version >> "$EVIDENCE_DIR/logs/xcodebuild-version.log" 2>&1 || true
      # Point every SDK ibtool shim at the pinned x86sim binary.  xtool's SDK
      # installer may leave an older baked shim behind; XTOOL_IBTOOL is the
      # documented override, and the direct wrapper makes the choice explicit
      # in the log (no app/toolchain source is modified).
      export XTOOL_IBTOOL="$xsim"
      for platform in iPhoneSimulator iPhoneOS; do
        ib="$SWIFT_SDK_BUNDLE/Developer/Platforms/$platform.platform/Developer/usr/bin/ibtool"
        if [[ -d "$(dirname "$ib")" ]]; then
          printf '#!/bin/sh\nexec "%s" tool ibtool "$@"\n' "$xsim" > "$ib"
          chmod 755 "$ib"
          log "ibtool shim $platform -> $xsim tool ibtool"
        fi
      done
      "$xsim" tool ibtool --version > "$EVIDENCE_DIR/logs/ibtool-version.log" 2>&1 || true
    else
      log "swiftbuild installed but xcodebuild is not on PATH"
    fi
  else
    log "swiftbuild setup failed; see logs/swiftbuild-setup.log"
  fi
fi

native_build() {
  local configuration=$1 sdk=$2 destination=$3 derived=$4 extra=()
  if [[ "$configuration" == "Debug" ]]; then
    # Explicitly labelled workaround for ios-linux/xtool#18 (ld64.lld cannot
    # alias app-extension debug dylibs).  It only disables the Debug dylib
    # split; it does not change application sources or assertions.
    extra+=(ENABLE_DEBUG_DYLIB=NO)
  fi
  set +e
  "$XCODEBUILD" -project "$SOURCE_DIR/Nextcloud.xcodeproj" \
    -scheme "$SCHEME" -configuration "$configuration" -sdk "$sdk" \
    -destination "$destination" -derivedDataPath "$derived" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
    SDKROOT="$sdk" "${extra[@]}" "${NATIVE_EXTRA_SETTINGS[@]}" build 2>&1 | tee "$EVIDENCE_DIR/logs/native-$configuration.log"
  local status=${PIPESTATUS[0]}
  set -e
  return "$status"
}

NATIVE_EXTRA_SETTINGS=()
if [[ -n "$XCODEBUILD" ]]; then
  STAGE_NATIVE_DEBUG="failed"
  NATIVE_DD_DEBUG="$WORK_DIR/dd-debug"
  # Swift Build did not pass the OpenSSL binaryTarget's Headers to the Share
  # extension's Clang dependency scanner (the app target compiled it, Share did
  # not).  Resolve packages first, then give every target the same header path
  # Xcode derives from the package product.  This is harness build
  # configuration; no project or dependency is modified.
  log "resolving Swift packages for the native build"
  set +e
  "$XCODEBUILD" -project "$SOURCE_DIR/Nextcloud.xcodeproj" -scheme "$SCHEME" \
    -derivedDataPath "$NATIVE_DD_DEBUG" -resolvePackageDependencies \
    > "$EVIDENCE_DIR/logs/native-resolve.log" 2>&1
  set -e
  OPENSSL_FW=$(find "$NATIVE_DD_DEBUG/SourcePackages/artifacts" -type d -name 'OpenSSL.framework' 2>/dev/null \
    | grep -m1 'simulator' || true)
  if [[ -n "$OPENSSL_FW" ]]; then
    NATIVE_EXTRA_SETTINGS+=("OTHER_CFLAGS=-I$OPENSSL_FW/Headers -I$OPENSSL_FW/Headers/openssl")
    log "OpenSSL headers -> $OPENSSL_FW/Headers"
  fi
  log "=== native xcodebuild: Debug simulator ==="
  if native_build Debug iphonesimulator "generic/platform=iOS Simulator" "$NATIVE_DD_DEBUG"; then
    candidate="$NATIVE_DD_DEBUG/Build/Products/Debug-iphonesimulator/${APP_TARGET}.app"
    if [[ -d "$candidate" ]]; then
      STAGE_NATIVE_DEBUG="passed"
      NATIVE_DEBUG_APP="$candidate"
      mkdir -p "$BUILD_DIR/xtool"
      rm -rf "$BUILD_DIR/xtool/${APP_TARGET}.app"
      cp -a "$candidate" "$BUILD_DIR/xtool/${APP_TARGET}.app"
      log "native Debug .app: $(du -sh "$candidate" | cut -f1) ($candidate)"
    else
      log "native build succeeded but $candidate is missing"
    fi
  fi
fi

# Debug path consumed by the xtool fallback and by runtime.
if [[ -n "$NATIVE_DEBUG_APP" ]]; then
  STAGE_DEBUG_SIM="passed"
fi

# ========================================================== xtool fallback
# Only used when the native route did not produce an app.  This keeps the
# pinned-v2 limitation evidence (ios-linux/xtool#20) reproducible.
OPENSSL_XCFRAMEWORK=""
OPENSSL_DIR="$WORK_DIR/openssl"
mkdir -p "$OPENSSL_DIR"
if [[ -z "$NATIVE_DEBUG_APP" ]]; then
  if curl --fail --silent --show-error --location --retry 2 --max-time 300 \
      "https://github.com/krzyzanowskim/OpenSSL/releases/download/3.6.5000/OpenSSL.xcframework.zip" \
      -o "$OPENSSL_DIR/OpenSSL.xcframework.zip"; then
    sha256sum "$OPENSSL_DIR/OpenSSL.xcframework.zip" | tee "$EVIDENCE_DIR/logs/openssl-sha256.txt"
    if unzip -q -o "$OPENSSL_DIR/OpenSSL.xcframework.zip" -d "$OPENSSL_DIR"; then
      OPENSSL_XCFRAMEWORK="$OPENSSL_DIR/OpenSSL.xcframework"
      log "staged OpenSSL.xcframework"
    fi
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

run_xtool_stage() {
  local name=$1 configuration=$2 triple=$3 extra=${4:-}
  log "=== xtool build (diagnostic fallback): $name ==="
  generate_manifest "$configuration"
  set +e
  (
    cd "$BUILD_DIR"
    # shellcheck disable=SC2086
    timeout --signal=TERM 2700 "$XTOOL_BIN" dev build \
      --configuration "$configuration" --triple "$triple" \
      --receipt "$EVIDENCE_DIR/build/receipt-$name.json" $extra 2>&1
  ) | tee "$EVIDENCE_DIR/logs/build-$name.log"
  local status=${PIPESTATUS[0]}
  set -e
  return "$status"
}

if [[ -z "$NATIVE_DEBUG_APP" ]]; then
  STAGE_DEBUG_SIM="failed"
  if run_xtool_stage debug-simulator debug arm64-apple-ios-simulator; then
    STAGE_DEBUG_SIM="passed"
    if [[ -d "$BUILD_DIR/xtool/${APP_TARGET}.app" ]]; then
      cp -a "$BUILD_DIR/xtool/${APP_TARGET}.app" "$EVIDENCE_DIR/build/Nextcloud-debug.app"
    fi
  fi
fi

# ================================================ Release / device / tests
if [[ "$STAGE_DEBUG_SIM" == "passed" ]]; then
  if [[ -n "$XCODEBUILD" && -n "$NATIVE_DEBUG_APP" ]]; then
    STAGE_RELEASE_SIM="failed"
    log "=== native xcodebuild: Release simulator ==="
    if native_build Release iphonesimulator "generic/platform=iOS Simulator" "$WORK_DIR/dd-release"; then
      STAGE_RELEASE_SIM="passed"
      cp -a "$WORK_DIR/dd-release/Build/Products/Release-iphonesimulator/${APP_TARGET}.app" \
        "$EVIDENCE_DIR/build/Nextcloud-release.app" 2>/dev/null || true
    else
      # Known Release gap: ios-linux/xtool#19 (appintents-phrases.json).
      log "Release simulator failed (see ios-linux/xtool#19 if AppIntents metadata is the cause)"
    fi

    STAGE_DEVICE_IPA="failed"
    log "=== native xcodebuild: Release iPhoneOS archive ==="
    ARCHIVE="$WORK_DIR/Nextcloud.xcarchive"
    set +e
    "$XCODEBUILD" -project "$SOURCE_DIR/Nextcloud.xcodeproj" -scheme "$SCHEME" \
      -configuration Release -sdk iphoneos -destination "generic/platform=iOS" \
      -archivePath "$ARCHIVE" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" SDKROOT=iphoneos archive \
      2>&1 | tee "$EVIDENCE_DIR/logs/native-device.log"
    archive_status=${PIPESTATUS[0]}
    set -e
    if [[ $archive_status -eq 0 && -d "$ARCHIVE/Products/Applications/${APP_TARGET}.app" ]]; then
      STAGE_DEVICE_IPA="passed"
      mkdir -p "$EVIDENCE_DIR/build/ipa/Payload"
      cp -a "$ARCHIVE/Products/Applications/${APP_TARGET}.app" "$EVIDENCE_DIR/build/ipa/Payload/"
      (cd "$EVIDENCE_DIR/build/ipa" && zip -qry "../${APP_TARGET}-unsigned.ipa" Payload)
      dSYM=$(find "$ARCHIVE/dSYMs" -maxdepth 1 -name '*.dSYM' | head -1 || true)
      [[ -n "$dSYM" ]] && cp -a "$dSYM" "$EVIDENCE_DIR/build/"
      cp -a "$ARCHIVE" "$EVIDENCE_DIR/build/Nextcloud.xcarchive" 2>/dev/null || true
    fi

    STAGE_UNIT_TESTS="failed"
    log "=== native xcodebuild: build-for-testing (unit tests) ==="
    set +e
    "$XCODEBUILD" -project "$SOURCE_DIR/Nextcloud.xcodeproj" -scheme "$SCHEME" \
      -configuration Debug -sdk iphonesimulator \
      -destination "generic/platform=iOS Simulator" \
      -derivedDataPath "$WORK_DIR/dd-tests" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" SDKROOT=iphonesimulator \
      ENABLE_DEBUG_DYLIB=NO build-for-testing 2>&1 | tee "$EVIDENCE_DIR/logs/native-build-for-testing.log"
    tests_status=${PIPESTATUS[0]}
    set -e
    if [[ $tests_status -eq 0 ]]; then
      STAGE_UNIT_TESTS="built; xctestrun ready"
      find "$WORK_DIR/dd-tests" -name '*.xctestrun' -exec cp {} "$EVIDENCE_DIR/build/" \; 2>/dev/null || true
    fi
  else
    # xtool fallback: try Release simulator and device IPA exactly as before.
    STAGE_RELEASE_SIM="failed"
    if run_xtool_stage release-simulator release arm64-apple-ios-simulator; then
      STAGE_RELEASE_SIM="passed"
    fi
    STAGE_DEVICE_IPA="failed"
    if run_xtool_stage device-release release arm64-apple-ios --ipa; then
      STAGE_DEVICE_IPA="passed"
      cp "$BUILD_DIR/xtool/${APP_TARGET}.ipa" "$EVIDENCE_DIR/build/" 2>/dev/null || true
    fi
    STAGE_UNIT_TESTS="blocked: no test product in the xtool v2 host path"
  fi
fi

# ======================================================== runtime / UITA
if [[ "$phase" != "build" ]]; then
  if [[ "$STAGE_DEBUG_SIM" == "passed" && -d "$BUILD_DIR/xtool/${APP_TARGET}.app" ]]; then
    STAGE_RUNTIME="started"
    export APP_BUNDLE="$BUILD_DIR/xtool/${APP_TARGET}.app"
    if bash "$APP_DIR/run-runtime.sh"; then
      STAGE_RUNTIME="passed"
    else
      STAGE_RUNTIME="failed"
    fi
  else
    STAGE_RUNTIME="blocked: no simulator .app"
  fi
fi

# ------------------------------------------------------------- summary
{
  echo "# Build evidence — nextcloud/ios@$APP_COMMIT"
  echo
  echo "- xtool: ${XTOOL_REV:-unknown}"
  echo "- x86sim: ${SIM_REV:-unknown}"
  echo "- Native xcodebuild Debug .app: $STAGE_NATIVE_DEBUG"
  echo "- Debug simulator .app: $STAGE_DEBUG_SIM"
  echo "- Release simulator .app: $STAGE_RELEASE_SIM"
  echo "- ARM64 iPhoneOS Release .ipa/.dSYM: $STAGE_DEVICE_IPA"
  echo "- Unit tests: $STAGE_UNIT_TESTS"
  echo "- Runtime/UITA: $STAGE_RUNTIME"
  echo
  echo "Native logs: logs/native-*.log; xtool fallback: logs/build-*.log."
  echo "Known platform gaps: ios-linux/xtool#18 (Debug appex alias), #19 (Release AppIntents), #20 (v2 host)."
} > "$EVIDENCE_DIR/build/SUMMARY.md"

if [[ "$STAGE_DEBUG_SIM" == "passed" ]]; then
  exit 0
fi
exit 1
