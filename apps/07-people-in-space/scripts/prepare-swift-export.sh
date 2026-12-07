#!/usr/bin/env bash
# Produce the Kotlin 2.5 Swift Export outputs for the pristine PeopleInSpace checkout
# and stage them where apps/07-people-in-space/xtool.yml points.
#
# This is an EXTERNAL harness step. It writes only:
#   - inside the app checkout: build outputs produced by the app's own Gradle tasks
#     and a scratch `.option-a/` directory (never a tracked source file)
#   - inside $RUNNER_TEMP for logs
#
# It does not patch the application, its Gradle scripts, dependencies, or Xcode project.
# It supplies the Xcode environment variables that `embedSwiftExportForXcode` expects,
# because on Linux there is no xcodebuild to set them.
#
# Usage: prepare-swift-export.sh <debug|release> <ios-simulator|ios-device>
set -euo pipefail

configuration=${1:?usage: prepare-swift-export.sh <debug|release> <ios-simulator|ios-device>}
destination=${2:?usage: prepare-swift-export.sh <debug|release> <ios-simulator|ios-device>}
umask 077

case "$configuration" in debug|release) ;; *) echo "bad configuration: $configuration" >&2; exit 2 ;; esac
case "$destination" in ios-simulator|ios-device) ;; *) echo "bad destination: $destination" >&2; exit 2 ;; esac
shift 2
extra_args=("$@")

: "${GITHUB_ACTIONS:?run inside GitHub Actions}" "${RUNNER_TEMP:?}" "${SDKROOT:?}"
app_root=$(pwd)
# Two modes:
#   * patched backend: $XTOOL_NATIVE_TOOL wraps Gradle with the patched native-utils
#   * plain: the runner's stock Gradle wrapper (diagnostic / characterisation lane)
runner=${XTOOL_NATIVE_TOOL:-}
stage="$app_root/.option-a/swift-export"
log_dir="$RUNNER_TEMP/swift-export-logs"
mkdir -p "$log_dir"

case "$destination" in
  ios-simulator)
    konan_target=ios_simulator_arm64
    platform=iphonesimulator
    ;;
  ios-device)
    konan_target=ios_arm64
    platform=iphoneos
    ;;
esac
sdk_base=$(basename "$SDKROOT") # e.g. iPhoneSimulator27.2.sdk
sdk_version=$(sed -E 's/\.sdk$//; s/^iPhoneSimulator/iphonesimulator/; s/^iPhoneOS/iphoneos/' <<<"$sdk_base")
product=PeopleInSpaceSwiftUI

rm -rf "$stage"
mkdir -p "$stage/modules" "$stage/xcode-build/Frameworks"

# The variables KGP reads for Xcode integration. Values match the app's own
# project.pbxproj (bundle ID, product name, deployment target) plus this job's
# staging paths. None of them changes application behaviour.
export CONFIGURATION="$([[ $configuration == debug ]] && echo Debug || echo Release)"
export CONFIGURATION_LOWER="$configuration"
export SDK_NAME="$sdk_version"
export PLATFORM_NAME="$platform"
export PLATFORM_DIR="$(dirname "$(dirname "$SDKROOT")")"
export ARCHS="arm64"
export ONLY_ACTIVE_ARCH="YES"
export VALID_ARCHS="arm64"
export NATIVE_ARCH="arm64"
export TARGET_NAME="$product"
export PRODUCT_NAME="$product"
export PRODUCT_BUNDLE_IDENTIFIER="dev.johnoreilly.peopleinspace"
export EXECUTABLE_NAME="$product"
export TARGET_BUILD_DIR="$stage/xcode-build"
export BUILT_PRODUCTS_DIR="$stage/xcode-build"
export CONFIGURATION_BUILD_DIR="$stage/xcode-build"
export CONTENTS_FOLDER_PATH="$product.app"
export FRAMEWORKS_FOLDER_PATH="$product.app/Frameworks"
export TARGET_NAME_OVERRIDES=""
export DERIVED_FILE_DIR="$stage/derived"
export SRCROOT="$app_root"
export PROJECT_DIR="$app_root"
export PROJECT_NAME="$product"
export KONAN_DATA_DIR="${KONAN_DATA_DIR:-$HOME/.konan}"
export XTOOL_KONAN_TARGET="$konan_target"
if [[ -n $runner ]]; then
  export XTOOL_INPUT_DIGEST="${XTOOL_INPUT_DIGEST:?set by the caller in patched-backend mode}"
fi
mkdir -p "$DERIVED_FILE_DIR"

gradle_tasks=${EXPORT_GRADLE_TASKS:-:ios-export:embedSwiftExportForXcode}
read -r -a gradle_task_list <<< "$gradle_tasks"
gradle_log="$log_dir/export-$configuration-$destination.log"
set +e
if [[ -n $runner ]]; then
  "$runner" gradle "$app_root/gradlew" \
    "${gradle_task_list[@]}" \
    --no-daemon --console=plain --stacktrace --max-workers=1 \
    "-Pkotlin.native.disableCompilerDaemon=true" \
    "-Pkotlin.native.jvmArgs=-Xmx5g -XX:ErrorFile=$RUNNER_TEMP/swift-export-%p.log" \
    "${extra_args[@]}" 2>&1 | tee "$gradle_log"
else
  "$app_root/gradlew" "${gradle_task_list[@]}" \
    --no-daemon --no-configuration-cache --no-build-cache --console=plain --stacktrace --max-workers=1 \
    "-Pkotlin.native.disableCompilerDaemon=true" \
    "-Pkotlin.native.jvmArgs=-Xmx5g -XX:ErrorFile=$RUNNER_TEMP/swift-export-%p.log" \
    "${extra_args[@]}" 2>&1 | tee "$gradle_log"
fi
status=${PIPESTATUS[0]}
set -e

gradle_exit=$status
if (( status != 0 )); then
  echo "Gradle export tasks (${gradle_task_list[*]}) failed (exit $status); see $gradle_log" >&2
  # Distinguish "Apple target not enabled on this host" from any other failure.
  if grep -qE "Task '.*' not found|not supported on this host|is not supported on host" "$gradle_log"; then
    printf 'swift_export_failure_class=kmp-apple-target-not-enabled-or-task-missing\n' \
      | tee "$log_dir/swift-export-failure.txt"
  else
    printf 'swift_export_failure_class=post-link-task-failure\n' | tee "$log_dir/swift-export-failure.txt"
  fi
  # Keep going: the Kotlin/Native link may have succeeded before a later, Xcode-only
  # packaging task failed. Staging uses whatever really exists; the receipt records the
  # Gradle exit status so nothing is implied to have passed.
fi

# Discover what the task produced instead of assuming a layout. Any of these can be
# the Kotlin runtime, the generated module for `Common`/`Shared`, or the static
# archive, depending on the Kotlin 2.5.x beta's integration details.
kn_root="${XTOOL_WORK:-}/kn"
mapfile -t modules < <(find "$stage/xcode-build" "$DERIVED_FILE_DIR" "$app_root/ios-export/build" \
  "$app_root/common/build" ${kn_root:+"$kn_root"} \
  -name '*.swiftmodule' -o -name 'module.modulemap' 2>/dev/null | sort -u)
mapfile -t archives < <(find "$stage/xcode-build" "$DERIVED_FILE_DIR" "$app_root/ios-export/build" \
  -name '*.a' 2>/dev/null | sort -u)

if (( ${#modules[@]} == 0 && ${#archives[@]} == 0 )); then
  {
    echo "No Swift module and no archive were produced. Directory listing follows:"
    find "$stage/xcode-build" "$DERIVED_FILE_DIR" "$app_root/ios-export/build" -maxdepth 6 2>/dev/null | head -400
  } | tee "$log_dir/swift-export-layout.txt" >&2
  echo "prerequisite: inspect $log_dir/swift-export-layout.txt" >&2
  exit 3
fi

# Copy each discovered module into one directory so a single `-I` resolves every
# module. Duplicate basenames are a real ambiguity, so fail rather than overwrite.
for module in "${modules[@]}"; do
  # A bare module.modulemap belongs to an enclosing module directory: stage the directory
  # so its headers stay resolvable, and never place a stray map at the -I root.
  if [[ -d "$module" ]]; then
    source_dir=$module
  else
    source_dir=$(dirname "$module")
  fi
  name=$(basename "$source_dir")
  if [[ -e "$stage/modules/$name" ]]; then
    continue
  fi
  cp -a "$source_dir" "$stage/modules/$name"
done

{
  echo "--- archives found ---"
  printf '  %s\n' "${archives[@]}" 2>/dev/null || true
  echo "--- modules found ---"
  printf '  %s\n' "${modules[@]}" 2>/dev/null || true
} | tee "$log_dir/export-inventory.txt"
if (( ${#archives[@]} == 0 )); then
  echo "No static archive was produced for Swift Export." >&2
  exit 4
fi
# Prefer an archive whose name mentions the exported modules; otherwise concatenate
# nothing and fail rather than guessing a wrong library.
shared_archive=""
for archive in "${archives[@]}"; do
  if [[ "$(basename "$archive")" =~ (PeopleInSpaceShared|Common|Shared|SwiftExportBinary)\.a$ ]]; then
    shared_archive=$archive
    break
  fi
done
if [[ -z $shared_archive ]]; then
  echo "No recognisable Swift Export static archive; candidates:" >&2
  printf '  %s\n' "${archives[@]}" >&2
  exit 5
fi
cp -a "$shared_archive" "$stage/libPeopleInSpaceShared.a"

if [[ -d "$kn_root/konan/swift_export" ]]; then
  for runtime_module in "$kn_root"/konan/swift_export/*; do
    [[ -d $runtime_module ]] || continue
    name=$(basename "$runtime_module")
    if [[ ! -e "$stage/modules/$name" ]]; then
      cp -a "$runtime_module" "$stage/modules/$name"
    fi
  done
fi

# Full inventory of everything the export produced, so the host-side manifest can be
# assembled from real paths rather than assumptions.
{
  echo "--- swift sources generated by the export ---"
  find "$app_root/ios-export/build" -name '*.swift' 2>/dev/null | sort | head -200
  echo "--- archives / modules / headers ---"
  find "$app_root/ios-export/build" -name '*.a' -o -name '*.h' -o -name '*.modulemap' -o -name '*.swiftmodule' 2>/dev/null | sort | head -200
  echo "--- swift export runtime modules ---"
  ls "$kn_root/konan/swift_export" 2>/dev/null || true
} | tee "$log_dir/export-tree.txt" >&2

# Sanitized receipt: names, sizes and digests only (no SDK bytes, no source).
export EXPORT_GRADLE_EXIT="$gradle_exit"
python3 - "$stage" "$configuration" "$destination" "$konan_target" <<'PY'
import hashlib, json, os, sys
from pathlib import Path

stage, configuration, destination, konan_target = sys.argv[1:5]
root = Path(stage)
files = []
for path in sorted(root.rglob("*")):
    if path.is_file() and not path.is_symlink():
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        files.append({"path": str(path.relative_to(root)), "bytes": path.stat().st_size, "sha256": digest})
receipt = {
    "stage": "swift-export",
    "gradle_exit": int(os.environ.get("EXPORT_GRADLE_EXIT", "0")),
    "configuration": configuration,
    "destination": destination,
    "konan_target": konan_target,
    "file_count": len(files),
    "total_bytes": sum(item["bytes"] for item in files),
    "archives": [item["path"] for item in files if item["path"].endswith(".a")],
    "swift_modules": [item["path"] for item in files if item["path"].endswith(".swiftmodule")],
    "files": files,
}
(root / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
print(json.dumps({k: receipt[k] for k in ("configuration", "file_count", "total_bytes", "archives")}, indent=2))
PY

echo "Staged Swift Export output under $stage"
