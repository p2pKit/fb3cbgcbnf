#!/usr/bin/env bash
# Phase A preparation for the pinned NetNewsWire checkout.
#
#   prepare-source.sh --source DIR --probe DIR
#
# 1. verifies the checkout is exactly the pinned upstream commit and clean;
# 2. runs the application's own documented secret-source generator
#    (buildscripts/updateSecrets.sh, the Xcode scheme pre-action);
# 3. copies the qualifier-owned SwiftPM probe into NNWQualification/.
#
# It never edits application source, app-owned build configuration, or
# dependencies. Generated SecretKey.swift and the probe directory are build
# artefacts inside a throw-away checkout.
set -euo pipefail

PINNED_COMMIT=70d7fd2ff0be060d0dee5cc2a1caade89ada8827
source_dir=
probe_dir=
while (($#)); do
	case "$1" in
		--source) source_dir=${2:?}; shift 2 ;;
		--probe) probe_dir=${2:?}; shift 2 ;;
		*) echo "unknown argument: $1" >&2; exit 2 ;;
	esac
done
[[ -n "$source_dir" && -n "$probe_dir" ]]
source_dir=$(realpath -e -- "$source_dir")
probe_dir=$(realpath -e -- "$probe_dir")

actual=$(git -C "$source_dir" rev-parse HEAD)
[[ "$actual" == "$PINNED_COMMIT" ]] || {
	echo "NetNewsWire checkout is $actual, expected $PINNED_COMMIT" >&2
	exit 3
}
if [[ -n "$(git -C "$source_dir" status --porcelain --untracked-files=no)" ]]; then
	echo "NetNewsWire checkout has tracked modifications; refusing to continue" >&2
	exit 4
fi

echo "== generating SecretKey.swift with the project's own gyb pre-action =="
(
	cd "$source_dir"
	PROJECT_DIR="$source_dir" ./buildscripts/updateSecrets.sh
)
test -s "$source_dir/Modules/Secrets/Sources/Secrets/SecretKey.swift"

echo "== installing qualifier-owned SwiftPM probe =="
rm -rf -- "$source_dir/NNWQualification"
cp -R -- "$probe_dir" "$source_dir/NNWQualification"

# Record the qualification inputs that are not part of the application.
{
	printf 'netnewswire_commit=%s\n' "$actual"
	printf 'probe_package=%s\n' "$(sha256sum "$source_dir/NNWQualification/Package.swift" | cut -d' ' -f1)"
	printf 'secretkey_sha256=%s\n' "$(sha256sum "$source_dir/Modules/Secrets/Sources/Secrets/SecretKey.swift" | cut -d' ' -f1)"
} > "$source_dir/.nnw-prepare.txt"
cat "$source_dir/.nnw-prepare.txt"
