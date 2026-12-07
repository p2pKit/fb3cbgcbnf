#!/usr/bin/env bash
# Read-only enforcement for the PeopleInSpace checkout.
#
# Verifies that the application tree is exactly the pinned upstream commit with no
# local modifications, and that the app's own build system really is as the manifest
# assumes. Exits non-zero on any drift, so a qualification run can never silently
# qualify a modified app.
#
# Usage: verify-source-pin.sh <checkout> <expected-commit>
set -euo pipefail

checkout=${1:?usage: verify-source-pin.sh <checkout> <expected-commit>}
expected=${2:?usage: verify-source-pin.sh <checkout> <expected-commit>}
[[ "$expected" =~ ^[0-9a-f]{40}$ ]]

cd "$checkout"
actual=$(git rev-parse HEAD)
[[ "$actual" == "$expected" ]] || { echo "HEAD $actual != pinned $expected" >&2; exit 1; }

# `.option-a/` is the only path this harness is allowed to create; nothing else may differ.
if [[ -n $(git status --porcelain --untracked-files=all | grep -v '^?? \.option-a/' || true) ]]; then
  echo "Application checkout is modified:" >&2
  git status --porcelain --untracked-files=all >&2
  exit 1
fi

# Facts the manifest depends on. If upstream changes any of these, the manifest must
# be revisited before the next run instead of failing in a confusing way.
grep -q ':ios-export:embedSwiftExportForXcode' \
  PeopleInSpaceSwiftUI/PeopleInSpaceSwiftUI.xcodeproj/project.pbxproj \
  || { echo "Xcode project no longer invokes :ios-export:embedSwiftExportForXcode" >&2; exit 1; }
grep -q 'xcodeIntegration' ios-export/build.gradle.kts \
  || { echo "ios-export no longer uses Swift Export xcodeIntegration" >&2; exit 1; }
if grep -q 'binaries {' common/build.gradle.kts && grep -q 'framework' common/build.gradle.kts; then
  echo "common now declares a Kotlin/Native framework; manifest assumptions changed" >&2
  exit 1
fi
grep -q 'iosSimulatorArm64\|iosSimulatorArm64()' common/build.gradle.kts \
  || { echo "common no longer declares iosSimulatorArm64" >&2; exit 1; }

printf 'source_pin=%s\nverified=1\n' "$actual"
