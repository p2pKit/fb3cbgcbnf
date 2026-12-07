#!/usr/bin/env bash
# Build the application's local SwiftPM modules for one iOS destination and
# stage them, plus the bundle resources, in the layout consumed by xtool.yml.
#
#   build-modules.sh --source DIR --stage-name .nnw-stage \
#                    --configuration debug|release \
#                    --triple arm64-apple-ios-simulator|arm64-apple-ios
#
# The modules are built by the qualifier-owned NNWProbe package through xtool's
# supported SwiftPM path. Nothing in Modules/ is edited.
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
		# xtool's packer can fail copying a dynamic product it lists twice.
		# The SwiftPM build products are still complete and are what this
		# harness stages; accept that failure only when they exist.
		product_dir="$probe/.build/out/Products/Debug-iphonesimulator"
		if [[ "$configuration" == release ]]; then
			product_dir="$probe/.build/out/Products/Release-iphonesimulator"
		fi
		if [[ "$triple" == arm64-apple-ios ]]; then
			product_dir="${product_dir/iphonesimulator/iphoneos}"
		fi
		if [[ ! -f "$product_dir/libRSCore.dylib" ]]; then
			echo "xtool dev build failed before producing module products (status $status)" >&2
			ls -la "$probe" >&2 || true
			find -L "$probe" -maxdepth 6 -name 'lib*.dylib' 2>/dev/null | head -n 20 >&2 || true
			exit "$status"
		fi
		echo "note: xtool packer failed after a successful SwiftPM build; staging products from $product_dir" >&2
	fi
)

probe_app="$probe/xtool/NNWProbe.app"
[[ -d "$probe_app/Frameworks" ]] || mkdir -p "$probe_app/Frameworks"

rm -rf -- "$stage"
mkdir -p "$stage"/{frameworks,resources,logs}
cp "$probe/xtool.yml" "$stage/logs/probe-xtool.yml"

# ---------------------------------------------------------------------------
# Locate one dynamic library per module product. xtool embeds dynamic library
# products in the probe app's Frameworks directory.
# ---------------------------------------------------------------------------
declare -A lib_for=()
for lib in "$probe_app"/Frameworks/lib*.dylib; do
	[[ -f "$lib" ]] || continue
	base=${lib##*/}
	base=${base#lib}
	base=${base%.dylib}
	lib_for[$base]=$lib
done

# Swift Build places the real dynamic products in PackageFrameworks; the
# top-level libX.dylib files are 1 KB linker stubs. Prefer the framework.
config_title=$([[ "$configuration" == release ]] && echo Release || echo Debug)
platform_title=$([[ "$triple" == *simulator ]] && echo iphonesimulator || echo iphoneos)
package_frameworks="$probe/.build/out/Products/${config_title}-${platform_title}/PackageFrameworks"
if [[ -d "$package_frameworks" ]]; then
	while IFS= read -r fw; do
		name=${fw##*/}
		name=${name%.framework}
		if [[ -f "$fw/$name" ]]; then
			lib_for[$name]="$fw/$name"
		fi
	done < <(find -L "$package_frameworks" -maxdepth 1 -type d -name '*.framework' 2>/dev/null | sort)
fi

# Merge products from the SwiftPM build tree (the probe app may be partial).
while IFS= read -r lib; do
	base=${lib##*/}
	base=${base#lib}
	base=${base%.dylib}
	[[ -n "${lib_for[$base]:-}" ]] || lib_for[$base]=$lib
done < <(find -L "$probe/.build" "$probe/out" -type f -name 'lib*.dylib' 2>/dev/null | sort -u)

for required in RSCore RSDatabase RSParser RSWeb Account Articles \
	ArticlesDatabase ActivityLog CloudKitSync ErrorLog FeedFinder Secrets SyncDatabase \
	NewsBlur RSTree HTMLMetadata ArticleExtractor Images NNWZipShim; do
	[[ -n "${lib_for[$required]:-}" ]] || {
		echo "missing built dynamic library for module '$required'" >&2
		printf 'available: %s\n' "${!lib_for[*]}" >&2
		exit 5
	}
done

# ---------------------------------------------------------------------------
# Wrap each dylib in a .framework with its Swift/Clang module, then rewrite the
# install names so the host executable and the frameworks resolve each other
# through @rpath/<Name>.framework/<Name>.
# ---------------------------------------------------------------------------
find_tool() {
	for candidate in "$@"; do
		if command -v "$candidate" >/dev/null 2>&1; then
			command -v "$candidate"
			return 0
		fi
	done
	return 1
}
install_name_tool=$(find_tool llvm-install-name-tool-20 llvm-install-name-tool-19 llvm-install-name-tool) || {
	echo "llvm-install-name-tool (LLVM 20) is required to stage frameworks" >&2
	exit 6
}
otool=$(find_tool llvm-otool-20 llvm-otool-19 llvm-otool) || {
	echo "llvm-otool (LLVM 20) is required to stage frameworks" >&2
	exit 6
}
echo "install_name_tool=$install_name_tool" > "$stage/logs/tools.txt"
"$install_name_tool" --version >> "$stage/logs/tools.txt" 2>&1 || true

module_search_roots=("$probe/out" "$probe/.build")
find_swiftmodule() {
	local name=$1 root
	local roots=()
	for root in "${module_search_roots[@]}"; do
		[[ -d "$root" ]] && roots+=("$root")
	done
	((${#roots[@]})) || return 0
	find -L "${roots[@]}" -name "$name.swiftmodule" 2>/dev/null | head -n 1 || true
}

declare -A framework_names=()
for module in "${!lib_for[@]}"; do
	framework=$module
	# The Zip shim supplies NetNewsWire's direct `import Zip`.
	[[ "$module" == NNWZipShim ]] && framework=Zip
	framework_names[$framework]=1
	lib=${lib_for[$module]}
	fw="$stage/frameworks/$framework.framework"
	mkdir -p "$fw/Modules" "$fw/Headers"
	cp "$lib" "$fw/$framework"

	case "$module" in
		RSCoreObjC)
			cp -R "$source_dir/Modules/RSCore/Sources/RSCoreObjC/." "$fw/Headers/"
			umbrella=include/RSCore.h
			;;
		RSDatabaseObjC)
			cp -R "$source_dir/Modules/RSDatabase/Sources/RSDatabaseObjC/." "$fw/Headers/"
			umbrella=include/RSDatabaseObjC.h
			;;
		*)
			umbrella="$framework.h"
			printf '#pragma once\n' > "$fw/Headers/$framework.h"
			;;
	esac

	swiftmodule=$(find_swiftmodule "$framework")
	if [[ -z "$swiftmodule" && "$module" != RSCoreObjC && "$module" != RSDatabaseObjC ]]; then
		echo "missing .swiftmodule for $framework" >&2
		exit 7
	fi
	if [[ -n "$swiftmodule" ]]; then
		cp -R "$swiftmodule" "$fw/Modules/"
	fi

	cat > "$fw/Modules/module.modulemap" <<EOF
framework module $framework {
  umbrella header "$umbrella"
  export *
  module * { export * }
}
EOF

	cat > "$fw/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.ranchero.NetNewsWire.iOS-DEBUG.$framework</string>
  <key>CFBundleName</key><string>$framework</string>
  <key>CFBundleExecutable</key><string>$framework</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>7.4</string>
  <key>CFBundleVersion</key><string>7246</string>
</dict>
</plist>
EOF
done

# Rewrite install names after every framework exists, so all -change targets
# are known.
for fw in "$stage"/frameworks/*.framework; do
	framework=${fw##*/}
	framework=${framework%.framework}
	binary="$fw/$framework"
	"$install_name_tool" -id "@rpath/$framework.framework/$framework" "$binary"
	for dep in "${!framework_names[@]}"; do
		for old in "@rpath/lib$dep.dylib" "@loader_path/lib$dep.dylib" "lib$dep.dylib"; do
			if "$otool" -L "$binary" | grep -Fq -- "$old"; then
				"$install_name_tool" -change "$old" "@rpath/$dep.framework/$dep" "$binary"
			fi
		done
	done
done

# External SwiftPM modules (for example Tidemark) are linked into their
# parent dynamic products, but their .swiftmodule must still be visible to the
# host compile. Collect every distinct module interface the build produced,
# preferring the product directory's directory-form interface.
mkdir -p "$stage/modules"
while IFS= read -r mod; do
	[[ -e "$mod" ]] || continue
	base=${mod##*/}
	module=${base%.swiftmodule}
	# Modules already embedded in a staged .framework must be resolved there;
	# a duplicate -I interface can disagree with the framework binary.
	[[ -n "${framework_names[$module]:-}" ]] && continue
	[[ "$module" == RSCoreObjC || "$module" == RSDatabaseObjC ]] && continue
	if [[ -d "$stage/modules/$base" ]]; then
		continue
	fi
	[[ -e "$stage/modules/$base" ]] && rm -rf "$stage/modules/$base"
	cp -R "$mod" "$stage/modules/"
done < <(find -L "$probe/.build" -name '*.swiftmodule' 2>/dev/null | sort -u)

# The Swift modules import their package's ObjC target as a Clang module.
# SwiftPM linked those objects into the parent dylib, so only the module map
# and headers are needed for the host compile (no extra binary, no manifest
# framework entry).
stage_objc_module() {
	local name=$1 source=$2 umbrella=$3
	local fw="$stage/frameworks/$name.framework"
	mkdir -p "$fw/Modules" "$fw/Headers"
	cp -R "$source/." "$fw/Headers/"
	cat > "$fw/Modules/module.modulemap" <<EOF
framework module $name {
  umbrella header "$umbrella"
  export *
  module * { export * }
}
EOF
}
stage_objc_module RSCoreObjC "$source_dir/Modules/RSCore/Sources/RSCoreObjC" include/RSCore.h
stage_objc_module RSDatabaseObjC "$source_dir/Modules/RSDatabase/Sources/RSDatabaseObjC" include/RSDatabaseObjC.h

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
cp "$source_dir/iOS/Resources/About.rtf" "$source_dir/iOS/Resources/Dedication.rtf" "$res"/

# SwiftPM resource bundles (for example ActivityLog_ActivityLog.bundle).
while IFS= read -r bundle; do
	base=${bundle##*/}
	[[ "$base" == *.bundle ]] || continue
	cp -R "$bundle" "$res/"
done < <(find "$probe_app" "$probe/out" "$probe/.build" -maxdepth 6 -type d -name '*_*.bundle' 2>/dev/null | sort -u)

# Evidence of exactly what was staged.
{
	printf 'configuration=%s\ntriple=%s\n' "$configuration" "$triple"
	printf 'frameworks=%s\n' "$(find "$stage/frameworks" -maxdepth 1 -name '*.framework' -printf '%f\n' | sort | tr '\n' ' ')"
	printf 'resources=%s\n' "$(find "$res" -maxdepth 1 -printf '%f\n' | sort | tr '\n' ' ')"
	printf 'modules=%s\n' "$(find "$stage/modules" -maxdepth 1 -printf '%f\n' | sort | tr '\n' ' ')"
	for name in RSCore Account RSParser; do
		bin="$stage/frameworks/$name.framework/$name"
		{
			printf 'staged_size=%s\n' "$(stat -c %s "$bin" 2>/dev/null || echo missing)"
			printf 'package_frameworks=%s\n' "$package_frameworks"
			ls -la "$package_frameworks" 2>&1 | head -n 30 || true
			find -L "$probe/.build" -name "lib$name.a" -o -name "$name.framework" 2>/dev/null | head -n 20 || true
			command -v llvm-nm-20 || true
			command -v llvm-objdump-20 || true
			llvm-nm-20 --defined-only --extern-only "$bin" 2>&1 | head -n 40 || true
			llvm-objdump-20 --macho --syms "$bin" 2>&1 | head -n 40 || true
		} > "$stage/logs/$name-symbols.txt"
		llvm-otool -L "$bin" > "$stage/logs/$name-dylibs.txt" 2>&1 || true
	done
	printf 'probe_app=%s\n' "$probe_app"
} > "$stage/logs/stage.txt"
cat "$stage/logs/stage.txt"
