#!/usr/bin/env bash
# Assemble the Swift modules that Kotlin 2.5 Swift Export generates as *sources*.
#
# `:ios-export:embedSwiftExportForXcode` is the Xcode integration: Xcode normally compiles
# the generated `.swift` files into Swift modules and links them into the app. On Linux the
# campaign runner replaces Xcode, so this script does that compile step with the Linux
# Swift toolchain against the pinned Apple SDK.
#
# Everything it writes goes under $STAGE (inside the app checkout's harness directory).
# Application sources are never modified.
#
# Usage: assemble-swift-export.sh <app-root> <stage> <sdkroot> <triple> <evidence-dir> <swift-sdk-bundle>
set -euo pipefail
umask 077

app_root=${1:?app root}
stage=${2:?stage dir}
sdkroot=${3:?sdkroot}
triple=${4:?triple}
evidence=${5:?evidence dir}
bundle=${6:?swift sdk bundle}
# Match xtool's own host-compile environment: the SDK's Swift resource directory carries
# SwiftShims and the target overlays that a bare Linux swiftc cannot find.
swift_resources="$bundle/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
swift_platform_lib="$swift_resources/iphonesimulator"
[[ -d $swift_resources ]] || { echo "missing Swift resources at $swift_resources" >&2; exit 5; }

export_root="$app_root/ios-export/build/SwiftExport/iosSimulatorArm64"
[[ -d $export_root ]] || { echo "no Swift Export source tree at $export_root" >&2; exit 2; }

out="$stage/swift-modules"
kotlin_runtime_map="$stage/modules/kotlin_runtime/module.modulemap"
[[ -f $kotlin_runtime_map ]] || kotlin_runtime_map=""
mkdir -p "$out"
: > "$evidence/swift-assembly.txt"

# Sources: one generated file per exported module, plus the runtime support modules.
mapfile -t sources < <(find "$export_root" -name '*.swift' -type f | sort)
printf 'generated_swift_files=%s\n' "${#sources[@]}" >> "$evidence/swift-assembly.txt"
for source in "${sources[@]}"; do
  echo "source $(basename "$(dirname "$source")")/$(basename "$source")" >> "$evidence/swift-assembly.txt"
done
[[ ${#sources[@]} -gt 0 ]] || exit 3

module_of() { basename "$(dirname "$1")"; }

# Dependency-ordered build: repeat passes while progress is made, because the generated
# modules import each other (e.g. Common imports KotlinStdlib and Koin).
declare -A built=()
remaining=()

compile_one() {
  local source=$1 module
  module=$(module_of "$source")
  swiftc -target "$triple" -sdk "$sdkroot" -parse-as-library \
    -swift-version 5 -resource-dir "$swift_resources" \
    -Xfrontend -enable-cross-import-overlays \
    ${swift_platform_lib:+-L "$swift_platform_lib"} \
    -module-name "$module" \
    -emit-module -emit-module-path "$out/$module.swiftmodule" \
    -emit-object -o "$out/$module.o" \
    -I "$out" -I "$stage/modules" -I "$stage/modules/kotlin_runtime" \
    ${kotlin_runtime_map:+-Xcc -fmodule-map-file=$kotlin_runtime_map} \
    "$source" >> "$evidence/swift-assembly.txt" 2>&1
}

for source in "${sources[@]}"; do
  module=$(module_of "$source")
  if compile_one "$source"; then
    built[$module]=1
  else
    remaining+=("$source")
  fi
done

for _pass in 1 2 3; do
  (( ${#remaining[@]} == 0 )) && break
  next=()
  for source in "${remaining[@]}"; do
    module=$(module_of "$source")
    if compile_one "$source"; then
      built[$module]=1
    else
      next+=("$source")
    fi
  done
  remaining=("${next[@]}")
done

{
  echo "modules_built=${#built[@]}"
  printf 'built:%s\n' "${!built[@]}"
  echo "unbuilt=${#remaining[@]}"
  printf 'unbuilt_source:%s\n' "${remaining[@]}"
} >> "$evidence/swift-assembly.txt"

(( ${#remaining[@]} == 0 )) || exit 4
ls -1 "$out" >> "$evidence/swift-assembly.txt"
