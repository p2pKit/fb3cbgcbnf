#!/usr/bin/env bash
# Assemble the Swift modules that Kotlin 2.5 Swift Export generates as *sources*.
#
# Xcode normally compiles the generated Swift package. On Linux the campaign runner replaces
# Xcode, so this script performs that step with the Linux Swift toolchain against the pinned
# Apple SDK. It is package-aware: it consumes both the export source tree
# (`ios-export/build/SwiftExport/<target>/…`) and the generated SwiftPM package
# (`ios-export/build/SPMPackage/<target>/<Config>/…`), including its module maps and include
# directories (`KotlinRuntimeSupportBridge`, `KotlinRuntime`, `OtherIncludes`).
#
# Everything it writes goes under $STAGE. Application sources are never modified.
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

swift_resources="$bundle/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
swift_platform_lib="$swift_resources/iphonesimulator"
[[ -d $swift_resources ]] || { echo "missing Swift resources at $swift_resources" >&2; exit 5; }

out="$stage/swift-modules"
mkdir -p "$out"
log="$evidence/swift-assembly.txt"
: > "$log"

export_root="$app_root/ios-export/build/SwiftExport/iosSimulatorArm64"
pkg_root=$(find "$app_root/ios-export/build/SPMPackage" -maxdepth 3 -type d -name Debug 2>/dev/null | head -1 || true)
[[ -n $pkg_root ]] || pkg_root=$(find "$app_root/ios-export/build/SPMPackage" -maxdepth 3 -type d 2>/dev/null | tail -1 || true)

{
  echo "export_root=$export_root present=$([[ -d $export_root ]] && echo yes || echo no)"
  echo "spm_package_root=${pkg_root:-none}"
  echo '--- package tree ---'
  [[ -n $pkg_root ]] && find "$pkg_root" -maxdepth 4 | head -120 || true
} >> "$log"

# ---------------------------------------------------------------- module maps/includes
# The package ships each Objective-C bridge twice (`OtherIncludes/<X>/module.modulemap`
# and `Sources/<X>/include/module.modulemap`); declaring both redefines the module. Keep
# exactly one map per module name, preferring the package target's own include directory.
mapfile -t module_maps < <( { find "$export_root" "$pkg_root" -name 'module.modulemap' -type f 2>/dev/null || true; } \
  | sort -u | grep -v '/OtherIncludes/' || true)
include_dirs=()
map_flags=()
declare -A seen_module=()
for map in "${module_maps[@]}"; do
  name=$(sed -nE 's/^[[:space:]]*module[[:space:]]+"?([A-Za-z0-9_]+)"?.*/\1/p' "$map" | head -1)
  [[ -n $name ]] || continue
  [[ -n ${seen_module[$name]:-} ]] && continue
  seen_module[$name]=$map
  include_dirs+=("$(dirname "$map")")
  map_flags+=("-Xcc" "-fmodule-map-file=$map")
done
# Kotlin/Native's own Swift Export runtime module map (only if the package did not supply it).
kn_map="${XTOOL_WORK:-}/kn/konan/swift_export/kotlin_runtime/module.modulemap"
if [[ -f $kn_map && -z ${seen_module[KotlinRuntime]:-} ]]; then
  include_dirs+=("$(dirname "$kn_map")")
  map_flags+=("-Xcc" "-fmodule-map-file=$kn_map")
  seen_module[KotlinRuntime]=$kn_map
fi
{
  echo '--- module maps ---'
  printf '  %s\n' "${module_maps[@]}" 2>/dev/null || true
  echo "kn_map=${kn_map} present=$([[ -f $kn_map ]] && echo yes || echo no)"
} >> "$log"

# ------------------------------------------------------------------------ swift sources
# One file per exported module. Prefer the SwiftPM package copy when both exist.
declare -A source_for=()
while IFS= read -r source; do
  module=$(basename "$(dirname "$source")")
  [[ -n ${source_for[$module]:-} ]] || source_for[$module]=$source
done < <( { find "$export_root" -name '*.swift' -type f 2>/dev/null || true; } | sort -u)
if [[ -n $pkg_root ]]; then
  while IFS= read -r source; do
    module=$(basename "$(dirname "$source")")
    source_for[$module]=$source
  done < <( { find "$pkg_root" -path '*/Sources/*' -name '*.swift' -type f 2>/dev/null || true; } | sort -u)
fi
{
  echo '--- modules to compile ---'
  for module in "${!source_for[@]}"; do echo "  $module <- ${source_for[$module]}"; done
} >> "$log"
(( ${#source_for[@]} > 0 )) || { echo "no generated Swift sources found" >&2; exit 3; }

compile_one() {
  local module=$1 source=$2
  local include_flags=()
  local dir
  for dir in "${include_dirs[@]}"; do include_flags+=(-I "$dir"); done
  swiftc -target "$triple" -sdk "$sdkroot" -parse-as-library \
    -swift-version 5 -resource-dir "$swift_resources" \
    -package-name PeopleInSpaceSwiftExport \
    -Xfrontend -enable-cross-import-overlays \
    -L "$swift_platform_lib" \
    -module-name "$module" \
    -emit-module -emit-module-path "$out/$module.swiftmodule" \
    -emit-object -o "$out/$module.o" \
    -I "$out" "${include_flags[@]}" "${map_flags[@]}" \
    "$source" >> "$log" 2>&1
}

# Retry passes: generated modules import each other, so compile order is discovered.
declare -A built=()
pending=("${!source_for[@]}")
for _pass in 1 2 3 4 5 6 7 8; do
  (( ${#pending[@]} == 0 )) && break
  next=()
  for module in "${pending[@]}"; do
    if compile_one "$module" "${source_for[$module]}"; then
      built[$module]=1
    else
      next+=("$module")
    fi
  done
  pending=("${next[@]}")
done

{
  echo "modules_built=${#built[@]}"
  printf 'built:%s\n' "${!built[@]}"
  echo "unbuilt=${#pending[@]}"
  printf 'unbuilt:%s\n' "${pending[@]}"
  ls -1 "$out"
} >> "$log"

(( ${#pending[@]} == 0 )) || exit 4

# Flags the host compile needs to see the same modules and Objective-C module maps.
{
  echo "-I"
  echo "$out"
  for dir in "${include_dirs[@]}"; do
    echo "-I"
    echo "$dir"
    echo "-Xcc"
    echo "-I$dir"
  done
  for map in "${module_maps[@]}"; do
    echo "-Xcc"
    echo "-fmodule-map-file=$map"
  done
  if [[ -f ${kn_map:-} ]]; then
    echo "-Xcc"
    echo "-fmodule-map-file=$kn_map"
  fi
} > "$out/include-flags.txt"
