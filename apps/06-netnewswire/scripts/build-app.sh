#!/usr/bin/env bash
# Build the NetNewsWire iOS application through the external xtool manifest.
#
#   build-app.sh --source DIR --manifest FILE --configuration debug|release \
#                --triple TRIPLE --evidence DIR [--name LABEL] [--ipa]
#
# Never edits the application. The selected external manifest is copied to the
# checkout root as xtool.yml for the duration of the build.
set -euo pipefail

source_dir=
manifest=
configuration=debug
triple=arm64-apple-ios-simulator
evidence=
name=
make_ipa=false
while (($#)); do
	case "$1" in
		--source) source_dir=${2:?}; shift 2 ;;
		--manifest) manifest=${2:?}; shift 2 ;;
		--configuration) configuration=${2:?}; shift 2 ;;
		--triple) triple=${2:?}; shift 2 ;;
		--evidence) evidence=${2:?}; shift 2 ;;
		--name) name=${2:?}; shift 2 ;;
		--ipa) make_ipa=true; shift ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done
[[ -n "$source_dir" && -n "$manifest" && -n "$evidence" ]]
source_dir=$(realpath -e -- "$source_dir")
manifest=$(realpath -e -- "$manifest")
mkdir -p "$evidence"
evidence=$(realpath -e -- "$evidence")
name=${name:-"$configuration-${triple//[^A-Za-z0-9]/-}"}

cp "$manifest" "$source_dir/xtool.yml"
rm -rf -- "$source_dir/xtool"
echo "== xtool v2 host build: $name ($configuration / $triple) =="
(
	cd "$source_dir"
	xtool dev build --configuration "$configuration" --triple "$triple" \
		--receipt "$evidence/$name-receipt.json"
)

app="$source_dir/xtool/NetNewsWire.app"
[[ -d "$app" ]] || { echo "expected app bundle missing at $app" >&2; exit 4; }

python3 - "$app" "$triple" <<'PY'
import json
import os
import plistlib
import sys
from pathlib import Path

app = Path(sys.argv[1])
triple = sys.argv[2]
info = plistlib.loads((app / "Info.plist").read_bytes())
exe = app / info["CFBundleExecutable"]
errors = []
if not exe.is_file():
    errors.append("missing executable")
expected_bundle = ("com.ranchero.NetNewsWire.iOS-DEBUG" if "simulator" in triple
                   else "com.ranchero.NetNewsWire.iOS")
if info.get("CFBundleIdentifier") != expected_bundle:
    errors.append("unexpected bundle id " + str(info.get("CFBundleIdentifier")))
for required in ("Main.storyboardc", "LaunchScreenPhone.storyboardc", "LaunchScreenPad.storyboardc",
                 "Assets.car", "template.html", "stylesheet.css", "core.css", "main.js",
                 "ContentRules.json", "DefaultFeeds.opml", "GlobalKeyboardShortcuts.plist"):
    if not (app / required).exists():
        errors.append("missing bundle resource " + required)
if not (app / "Inspector.storyboardc").exists():
    errors.append("missing Inspector.storyboardc")
frameworks = sorted(p.name for p in (app / "Frameworks").glob("*.framework"))
for required in ("RSCore.framework", "Account.framework", "Images.framework"):
    if required not in frameworks:
        errors.append("missing embedded " + required)
result = {
    "bundle_id": info.get("CFBundleIdentifier"),
    "executable": info.get("CFBundleExecutable"),
    "minimum_os": info.get("MinimumOSVersion"),
    "device_family": info.get("UIDeviceFamily"),
    "storyboards": sorted(p.name for p in app.glob("*.storyboardc")),
    "dylibs": frameworks,
    "resources_present": all((app / r).exists() for r in ("Assets.car", "template.html", "DefaultFeeds.opml")),
    "errors": errors,
}
print(json.dumps(result, indent=2, sort_keys=True))
if errors:
    raise SystemExit("app bundle verification failed: " + "; ".join(errors))
PY

rm -rf -- "$evidence/$name"
mkdir -p "$evidence/$name"
cp -R -- "$app" "$evidence/$name/NetNewsWire.app"
if [[ -f "$source_dir/xtool/NetNewsWire.app.dSYM/Contents/Info.plist" ]]; then
	cp -R -- "$source_dir/xtool/NetNewsWire.app.dSYM" "$evidence/$name/"
fi

if [[ "$make_ipa" == true ]]; then
	payload="$evidence/$name/Payload"
	mkdir -p "$payload"
	cp -R -- "$app" "$payload/NetNewsWire.app"
	(
		cd "$evidence/$name"
		rm -f NetNewsWire-unsigned.ipa
		zip -qry NetNewsWire-unsigned.ipa Payload
		shasum -a 256 NetNewsWire-unsigned.ipa > NetNewsWire-unsigned.ipa.sha256
	)
	rm -rf -- "$payload"
fi

{
	printf 'name=%s\nconfiguration=%s\ntriple=%s\n' "$name" "$configuration" "$triple"
	printf 'app=%s\n' "$app"
	printf 'app_size_bytes=%s\n' "$(du -sb "$app" | cut -f1)"
	printf 'frameworks=%s\n' "$(find "$app/Frameworks" -maxdepth 1 -name '*.framework' | wc -l)"
	printf 'dsym=%s\n' "$(test -d "$source_dir/xtool/NetNewsWire.app.dSYM" && echo yes || echo no)"
} > "$evidence/$name/summary.txt"
cat "$evidence/$name/summary.txt"
