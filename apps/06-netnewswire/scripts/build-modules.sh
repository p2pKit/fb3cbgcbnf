#!/usr/bin/env bash
# Build the application's local SwiftPM modules for one iOS destination and
# stage them, plus the bundle resources, in the layout consumed by xtool.yml.
#
#   build-modules.sh --source DIR --stage-name .nnw-stage \
#                    --configuration debug|release \
#                    --triple arm64-apple-ios-simulator|arm64-apple-ios
#
# Swift Build on Linux produces 1 KB linker stubs for SwiftPM dynamic products
# and keeps the implementation in per-target object files. This harness links
# those objects into static framework archives so the external xtool host build
# has real symbols. Nothing in Modules/ is edited.
set -euo pipefail

source_dir=
stage_name=.nnw-stage
configuration=debug
triple=arm64-apple-ios-simulator
while (($#)); do
	case "$1" in
		--source) source_dir=${2:?}; shift 2 ;;
		--stage-name) stage_name=${2:?}; shift 2 ;;
		--configuration) configuration=${2:?}; shift 2 ;;
		--triple) triple=${2:?}; shift 2 ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done
[[ -n "$source_dir" ]]
source_dir=$(realpath -e -- "$source_dir")
probe="$source_dir/NNWQualification"
stage="$source_dir/$stage_name"
[[ -f "$probe/Package.swift" ]] || { echo "probe package missing at $probe" >&2; exit 3; }

case "$configuration" in debug|release) ;; *) echo "bad configuration" >&2; exit 2 ;; esac
case "$triple" in
	arm64-apple-ios-simulator|arm64-apple-ios) ;;
	*) echo "bad triple: $triple" >&2; exit 2 ;;
esac

echo "== building NetNewsWire module graph ($configuration / $triple) =="
(
	cd "$probe"
	set +e
	xtool dev build --configuration "$configuration" --triple "$triple"
	status=$?
	set -e
	if ((status != 0)); then
		echo "note: xtool packer failed after SwiftPM compiled the graph (status $status); staging objects directly" >&2
	fi
)

config_title=$([[ "$configuration" == release ]] && echo Release || echo Debug)
platform_title=$([[ "$triple" == *simulator ]] && echo iphonesimulator || echo iphoneos)
product_dir="$probe/.build/out/Products/${config_title}-${platform_title}"
product_modules="$product_dir/Modules"
intermediates="$probe/.build/out/Intermediates.noindex"
[[ -d "$intermediates" ]] || { echo "Swift Build intermediates missing at $intermediates" >&2; exit 4; }

rm -rf -- "$stage"
mkdir -p "$stage"/{frameworks,modules,resources,logs,libs}
cp "$probe/xtool.yml" "$stage/logs/probe-xtool.yml"

find_objects() {
	local target=$1
	find "$intermediates" -path "*/$target.build/${config_title}-${platform_title}/*Objects-normal/arm64/*.o" -type f 2>/dev/null | sort
}

make_archive() {
	local out=$1
	shift
	local objects=()
	local target
	for target in "$@"; do
		while IFS= read -r obj; do
			[[ -n "$obj" ]] && objects+=("$obj")
		done < <(find_objects "$target")
	done
	if ((${#objects[@]} == 0)); then
		echo "no object files for $out (targets: $*)" >&2
		return 1
	fi
	rm -f "$out"
	llvm-ar rcs "$out" "${objects[@]}"
}

write_modulemap() {
	local fw=$1 name=$2 umbrella=$3
	cat > "$fw/Modules/module.modulemap" <<EOF
framework module $name {
  umbrella header "$umbrella"
  export *
  module * { export * }
}
EOF
}

write_framework_plist() {
	local fw=$1 name=$2
	cat > "$fw/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.ranchero.NetNewsWire.iOS-DEBUG.$name</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>7.4</string>
  <key>CFBundleVersion</key><string>7246</string>
</dict>
</plist>
EOF
}

copy_swiftmodule() {
	local fw=$1 name=$2
	local archfile
	if [[ "$triple" == *simulator ]]; then
		archfile=arm64-apple-ios-simulator.swiftmodule
	else
		archfile=arm64-apple-ios.swiftmodule
	fi
	local candidate="$product_modules/$name.swiftmodule"
	if [[ -d "$candidate" && -e "$candidate/$archfile" ]]; then
		cp -R "$candidate" "$fw/Modules/"
		return 0
	fi
	local found=
	while IFS= read -r candidate; do
		if [[ -d "$candidate" && -e "$candidate/$archfile" ]]; then
			found=$candidate
			break
		fi
	done < <(find -L "$probe/.build" -type d -name "$name.swiftmodule" 2>/dev/null)
	if [[ -n "$found" ]]; then
		cp -R "$found" "$fw/Modules/"
		return 0
	fi
	local file
	file=$(find -L "$probe/.build" -type f -name "$name.swiftmodule" 2>/dev/null | head -n1 || true)
	[[ -n "$file" ]] || { echo "missing .swiftmodule for $name ($archfile)" >&2; return 1; }
	cp "$file" "$fw/Modules/"
}

stage_swift_framework() {
	local name=$1
	shift
	local fw="$stage/frameworks/$name.framework"
	mkdir -p "$fw/Modules" "$fw/Headers"
	if ! make_archive "$stage/libs/lib$name.a" "$name" "$@"; then
		return 1
	fi
	cp "$stage/libs/lib$name.a" "$fw/$name"
	write_modulemap "$fw" "$name" "$name.h"
	printf '#pragma once\n' > "$fw/Headers/$name.h"
	copy_swiftmodule "$fw" "$name"
	write_framework_plist "$fw" "$name"
}

# The local application modules. ObjC targets and the external Tidemark
# objects are folded into their owning Swift archive.
stage_swift_framework RSCore RSCoreObjC
stage_swift_framework RSDatabase RSDatabaseObjC
stage_swift_framework RSParser Tidemark
for name in RSWeb Account Articles ArticlesDatabase ActivityLog CloudKitSync \
	ErrorLog FeedFinder Secrets SyncDatabase NewsBlur RSTree HTMLMetadata \
	ArticleExtractor Images; do
	stage_swift_framework "$name"
done
stage_swift_framework Zip Minizip NNWZipShim

# Clang module maps for the ObjC targets (their objects are in the parent
# archives; these frameworks are compile-time only and not listed in xtool.yml).
stage_objc_module() {
	local name=$1 source=$2 umbrella=$3
	local fw="$stage/frameworks/$name.framework"
	mkdir -p "$fw/Modules" "$fw/Headers"
	cp -R "$source/." "$fw/Headers/"
	write_modulemap "$fw" "$name" "$umbrella"
}
stage_objc_module RSCoreObjC "$source_dir/Modules/RSCore/Sources/RSCoreObjC" include/RSCore.h
stage_objc_module RSDatabaseObjC "$source_dir/Modules/RSDatabase/Sources/RSDatabaseObjC" include/RSDatabaseObjC.h

# External module interfaces that are not staged as a framework.
mkdir -p "$stage/modules"
tidemark="$product_modules/Tidemark.swiftmodule"
if [[ "$triple" == *simulator ]]; then
	tidemark_arch=arm64-apple-ios-simulator.swiftmodule
else
	tidemark_arch=arm64-apple-ios.swiftmodule
fi
if [[ ! -e "$tidemark/$tidemark_arch" ]]; then
	while IFS= read -r candidate; do
		[[ -e "$candidate/$tidemark_arch" ]] && { tidemark=$candidate; break; }
	done < <(find -L "$probe/.build" -type d -name 'Tidemark.swiftmodule' 2>/dev/null)
fi
[[ -e "$tidemark/$tidemark_arch" ]] || { echo "missing Tidemark.swiftmodule for $tidemark_arch" >&2; exit 8; }
cp -R "$tidemark" "$stage/modules/"

# ---------------------------------------------------------------------------
# Resources are flattened into the application bundle root exactly where the
# Xcode synchronized groups put them. Theme packages stay as directories.
# ---------------------------------------------------------------------------
res="$stage/resources"
cp -R "$source_dir"/Themes/*.nnwtheme "$res"/
cp "$source_dir/Shared/Article Rendering/core.css" \
	"$source_dir/Shared/Article Rendering/main.js" \
	"$source_dir/Shared/Article Rendering/newsfoot.js" \
	"$source_dir/Shared/Article Rendering/stylesheet.css" \
	"$source_dir/Shared/Article Rendering/template.html" "$res"/
cp "$source_dir"/Shared/Resources/* "$res"/
cp "$source_dir/Shared/Importers/DefaultFeeds.opml" "$res"/
cp "$source_dir"/Shared/*.xcstrings "$res"/
cp "$source_dir/iOS/Resources/About.rtf" "$source_dir/iOS/Resources/Dedication.rtf" \
	"$source_dir/iOS/Resources/main_ios.js" "$source_dir/iOS/Resources/page.html" \
	"$source_dir/iOS/Resources/Thanks.rtf" "$source_dir/iOS/Resources/PrivacyInfo.xcprivacy" "$res"/

# SwiftPM resource bundles (for example ActivityLog_ActivityLog.bundle).
while IFS= read -r bundle; do
	base=${bundle##*/}
	[[ "$base" == *.bundle ]] || continue
	cp -R "$bundle" "$res/"
done < <(find -L "$product_dir" -maxdepth 3 -type d -name '*_*.bundle' 2>/dev/null | sort -u)

# Evidence of exactly what was staged.
for name in RSCore Account RSParser Zip; do
	bin="$stage/frameworks/$name.framework/$name"
	{
		printf 'staged_size=%s\n' "$(stat -c %s "$bin" 2>/dev/null || echo missing)"
		llvm-ar t "$bin" 2>&1 | head -n 5 || true
	} > "$stage/logs/$name-symbols.txt"
done
{
	printf 'configuration=%s\ntriple=%s\n' "$configuration" "$triple"
	printf 'frameworks=%s\n' "$(find "$stage/frameworks" -maxdepth 1 -name '*.framework' -printf '%f\n' | sort | tr '\n' ' ')"
	printf 'resources=%s\n' "$(find "$res" -maxdepth 1 -printf '%f\n' | sort | tr '\n' ' ')"
	printf 'modules=%s\n' "$(find "$stage/modules" -maxdepth 1 -printf '%f\n' | sort | tr '\n' ' ')"
} > "$stage/logs/stage.txt"
cat "$stage/logs/stage.txt"
