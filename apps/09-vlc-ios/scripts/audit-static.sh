#!/usr/bin/env bash
# Static Phase A audit for VLC for iOS. Read-only: it only reads the pinned checkout and
# writes a JSON report. Fails (exit 1) if the checkout drifts from the pinned revision or
# loses a structural property this qualification depends on.
#
# Usage: audit-static.sh <vlc-ios-checkout> <output-json>
set -euo pipefail

repo=${1:?path to vlc-ios checkout}
out=$(realpath -m "${2:?output json path}")
expected_sha=7d44018ecc91962a4a46e0cdc0703bfe518b7ce5
mkdir -p "$(dirname "$out")"

cd "$repo"
actual_sha=$(git rev-parse HEAD)
if [[ "$actual_sha" != "$expected_sha" ]]; then
  echo "revision drift: HEAD=$actual_sha expected=$expected_sha" >&2
  exit 1
fi

count() { git ls-files "$@" | wc -l | tr -d ' '; }
have() { [[ -e "$1" ]] && echo true || echo false; }

pod_lock_vlckit=$(grep -c 'VLCKit' Podfile.lock || true)
spm_vlckit_version=$(python3 - <<'PY'
import json
data = json.load(open("VLC.xcworkspace/xcshareddata/swiftpm/Package.resolved"))
for pin in data["pins"]:
    if pin["identity"] == "vlckit":
        print(pin["state"]["version"] + " " + pin["state"]["revision"])
        break
else:
    print("absent")
PY
)

python3 - "$out" "$actual_sha" "$pod_lock_vlckit" "$spm_vlckit_version" <<'PY'
import json, subprocess, sys

out, sha, pod_lock_vlckit, spm = sys.argv[1:5]

def files(pattern):
    result = subprocess.run(["git", "ls-files", pattern], capture_output=True, text=True, check=True)
    return [line for line in result.stdout.splitlines() if line]

def count(pattern):
    return len(files(pattern))

def exists(path):
    import os
    return os.path.exists(path)

pbx = open("VLC.xcodeproj/project.pbxproj", encoding="utf-8").read()
targets = sorted({
    name for name in __import__("re").findall(r'/\* ([A-Za-z0-9_-]+) \*/ = \{\n\t\t\tisa = PBXNativeTarget', pbx)
})

report = {
    "commit": sha,
    "checks": {
        "podfile": exists("Podfile"),
        "podfile_lock": exists("Podfile.lock"),
        "xcworkspace": exists("VLC.xcworkspace/contents.xcworkspacedata"),
        "xcodeproj": exists("VLC.xcodeproj/project.pbxproj"),
        "swiftpm_package": exists("Package.swift"),
        "makefile": exists("Makefile"),
        "cmake": exists("CMakeLists.txt"),
        "cocoapods_pods_dir": exists("Pods"),
        "info_plist_ios": exists("Resources/iOS/Info.plist"),
        "entitlements": exists("VLC-iOSDebug.entitlements"),
        "bridging_header": exists("Sources/Headers/VLC-iOS-Bridging-Header.h"),
        "prefix_header": exists("Sources/Headers/VLC-iOS-Prefix-Header.pch"),
        "gitlab_ci": exists("Buildsystem/gitlab-ci.yml"),
        "upstream_ci_uses_xcodebuild": "xcodebuild" in open("Buildsystem/gitlab-ci.yml", encoding="utf-8").read(),
    },
    "counts": {
        "tracked_files": count("*"),
        "swift": count("*.swift"),
        "objc": count("*.m"),
        "objcpp": count("*.mm"),
        "headers": count("*.h"),
        "storyboards": count("*.storyboard"),
        "xibs": count("*.xib"),
        "strings": count("*.strings"),
        "script_build_phases": pbx.count("PBXShellScriptBuildPhase"),
    },
    "targets": targets,
    "dependencies": {
        "swiftpm_vlckit": spm,
        "podfile_lock_mentions_of_vlckit": int(pod_lock_vlckit),
        "pods_declared": sorted(set(
            line.strip().split(" (")[0].lstrip("- ")
            for line in open("Podfile.lock", encoding="utf-8")
            if line.startswith("  - ")
        ))[:40],
    },
    "requirements": {
        "needs_xcodebuild": True,
        "needs_cocoapods": True,
        "needs_swiftpm_binary_artifacts": True,
        "needs_prefix_header": True,
        "has_linux_entry_point": False,
    },
}
json.dump(report, open(out, "w", encoding="utf-8"), indent=2)
print(json.dumps({k: report["checks"][k] for k in ("swiftpm_package", "cocoapods_pods_dir", "upstream_ci_uses_xcodebuild")}))
PY

echo "wrote $out"
