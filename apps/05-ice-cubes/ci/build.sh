#!/usr/bin/env bash
# Build qualification for Ice Cubes — three clearly separated strategies.
#
#   build.sh native-sim     Debug + Release simulator .app from IceCubesApp.xcodeproj (Swift Build)
#   build.sh native-device  Release arm64 device .ipa (unsigned) + .dSYM
#   build.sh manifest       external xtool.yml + Package.swift  => REDUCED-FIDELITY
#   build.sh tests          Swift/SPM unit tests of the 5 test targets on the booted phone
#
# Environment:
#   APP_SRC    checkout of Dimillian/IceCubesApp at the pinned commit (required)
#   OUT        output root (default $RUNNER_TEMP/out)
#   BUNDLE_PREFIX  bundle-id prefix for the harness xcconfig (default com.example.icecubes.qualification)
#
# Every step is timed and journalled to $OUT/build-report.json; a failing step does not stop the
# remaining steps (all evidence is collected) but the script exits non-zero at the end.
# Nothing here edits application sources; `manifest` only adds files (see xtool/README.md).
set -uo pipefail

STRATEGY=${1:?usage: build.sh native-sim|native-device|manifest|tests}
APP_SRC=${APP_SRC:?APP_SRC must point at the IceCubesApp checkout}
OUT=${OUT:-$RUNNER_TEMP/out}
BUNDLE_PREFIX=${BUNDLE_PREFIX:-com.example.icecubes.qualification}
RESULTS="$OUT/build-report.json"
FAILED=0

mkdir -p "$OUT/logs" "$OUT/artifacts"
[[ -f "$RESULTS" ]] || echo '{"steps":[]}' > "$RESULTS"

group() { echo "::group::$*"; }
endgroup() { echo "::endgroup::"; }

journal() { # name status seconds log note
  python3 - "$RESULTS" "$1" "$2" "$3" "$4" "${5:-}" <<'PY'
import json, sys
path, name, status, secs, log, note = sys.argv[1:7]
doc = json.load(open(path))
doc["steps"].append({"name": name, "status": status, "seconds": float(secs), "log": log, "note": note})
doc["strategy"] = doc.get("strategy") or name.split(":")[0]
json.dump(doc, open(path, "w"), indent=1)
PY
}

step() { # step <name> <cmd...>
  local name=$1; shift
  local log="$OUT/logs/${name//[:\/ ]/_}.log"
  group "$name"
  local start end rc
  start=$(date +%s)
  "$@" 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  end=$(date +%s)
  if [[ $rc -ne 0 ]]; then
    echo "::warning::$name failed with exit $rc (see $log)"
    FAILED=1
    journal "$name" "failed" "$((end - start))" "$log" "exit $rc"
  else
    journal "$name" "ok" "$((end - start))" "$log"
  fi
  endgroup
  return 0
}

step_in() { # step_in <dir> <name> <cmd...>
  local dir=$1; shift
  pushd "$dir" >/dev/null || { echo "::error::cannot enter $dir"; FAILED=1; return 0; }
  step "$@"
  popd >/dev/null
}

# The unmodified project cannot resolve extension bundle ids: both configurations use a git-ignored
# base xcconfig (BUILD-ANALYSIS.md §1.3). Supply the harness values as command-line overrides so no
# file is written into the checkout.
XCB_OVERRIDES=(
  "BUNDLE_ID_PREFIX=$BUNDLE_PREFIX"
  "DEVELOPMENT_TEAM="
  "CODE_SIGNING_ALLOWED=NO"
  "CODE_SIGNING_REQUIRED=NO"
  "CODE_SIGN_IDENTITY="
  "SWIFT_TREAT_WARNINGS_AS_ERRORS=NO"
)

xcodebuild_available() { command -v xcodebuild >/dev/null 2>&1; }

prepare_swiftbuild() {
  [[ -x "$HOME/.local/share/x86sim-dev/bin/xcodebuild" ]] && return 0
  x86sim dev setup swiftbuild
}

case "$STRATEGY" in
  native-sim)
    prepare_swiftbuild
    export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
    xcodebuild_available || { echo "::error::xcodebuild unavailable after swiftbuild setup"; exit 1; }
    step "native:list" xcodebuild -list -project "$APP_SRC/IceCubesApp.xcodeproj"
    step "native:resolve" xcodebuild -resolvePackageDependencies -project "$APP_SRC/IceCubesApp.xcodeproj" \
      -scheme IceCubesApp "${XCB_OVERRIDES[@]}"
    step "native:debug-sim" xcodebuild -project "$APP_SRC/IceCubesApp.xcodeproj" -scheme IceCubesApp \
      -configuration Debug -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath "$OUT/dd-debug" build "${XCB_OVERRIDES[@]}"
    step "native:release-sim" xcodebuild -project "$APP_SRC/IceCubesApp.xcodeproj" -scheme IceCubesApp \
      -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
      -derivedDataPath "$OUT/dd-release" build "${XCB_OVERRIDES[@]}"
    for cfg in Debug Release; do
      app=$(find "$OUT" -path "*${cfg}-iphonesimulator/*.app" -maxdepth 6 -print -quit)
      if [[ -n "$app" ]]; then
        ( cd "$(dirname "$app")" && zip -qry "$OUT/artifacts/IceCubes-$cfg-simulator.app.zip" "$(basename "$app")" )
        printf '%s\n' "$app" > "$OUT/artifacts/$(echo "$cfg" | tr 'A-Z' 'a-z')-sim-app-path.txt"
      else
        echo "::warning::no $cfg simulator .app produced"; FAILED=1
      fi
    done
    ;;

  native-device)
    prepare_swiftbuild
    export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
    step "native:release-device" xcodebuild -project "$APP_SRC/IceCubesApp.xcodeproj" -scheme IceCubesApp \
      -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
      -derivedDataPath "$OUT/dd-device" build ARCHS=arm64 "${XCB_OVERRIDES[@]}"
    app=$(find "$OUT/dd-device" -path "*Release-iphoneos/*.app" -maxdepth 5 -print -quit)
    if [[ -n "$app" ]]; then
      rm -rf "$OUT/artifacts/Payload"; mkdir -p "$OUT/artifacts/Payload"
      cp -R "$app" "$OUT/artifacts/Payload/"
      ( cd "$OUT/artifacts" && zip -qry "IceCubes-Release-unsigned.ipa" Payload )
      rm -rf "$OUT/artifacts/Payload"
      find "$OUT/dd-device" -name '*.dSYM' -maxdepth 6 -print0 |
        while IFS= read -r -d '' d; do
          ( cd "$(dirname "$d")" && zip -qry "$OUT/artifacts/dSYMs-Release.zip" "$(basename "$d")" )
        done
    else
      echo "::warning::no device .app produced"; FAILED=1
    fi
    ;;

  manifest)
    step "manifest:materialise" "$GITHUB_WORKSPACE/apps/05-ice-cubes/xtool/materialize.sh" "$APP_SRC"
    step_in "$APP_SRC" "manifest:resolve" swift package resolve
    step_in "$APP_SRC" "manifest:build-debug" xtool dev build --configuration debug
    echo 'reduced-fidelity: any artifact below is NOT the IceCubesApp.xcodeproj product' \
      > "$OUT/artifacts/MANIFEST-FIDELITY.txt"
    app=$(find "$APP_SRC" -maxdepth 5 -name '*.app' -print -quit)
    if [[ -n "$app" ]]; then
      ( cd "$(dirname "$app")" && zip -qry "$OUT/artifacts/IceCubes-manifest-REDUCED-FIDELITY.app.zip" "$(basename "$app")" )
    fi
    ;;

  tests)
    # x86sim's documented route for a Swift package's XCTest/Swift Testing suites on a device.
    for pkg in Models NetworkClient Env StatusKit Account Timeline; do
      [[ -f "$APP_SRC/Packages/$pkg/Package.swift" ]] || continue
      step "tests:$pkg" x86sim dev test --xctest "$APP_SRC/Packages/$pkg"
    done
    ;;

  *) echo "unknown strategy $STRATEGY" >&2; exit 2 ;;
esac

python3 - "$RESULTS" "$FAILED" "$STRATEGY" <<'PY'
import json, sys
path, failed, strategy = sys.argv[1:4]
doc = json.load(open(path))
doc["strategy"] = strategy
doc["status"] = "failed" if failed == "1" else "ok"
doc["total_seconds"] = round(sum(s["seconds"] for s in doc["steps"]), 1)
json.dump(doc, open(path, "w"), indent=1)
print(json.dumps({"strategy": strategy, "status": doc["status"], "total_seconds": doc["total_seconds"]}))
PY

exit "$FAILED"
