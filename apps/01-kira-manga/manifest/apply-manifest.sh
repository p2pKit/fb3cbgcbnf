#!/usr/bin/env bash
# Apply the external qualification manifest to a job-local app checkout, then prove the
# application tree is unchanged. Read-only with respect to tracked application files.
#
# Usage: apply-manifest.sh <app-checkout> <qualification-repo-root>
set -euo pipefail
umask 077

app=${1:?app checkout}
qual=${2:?qualification repo root}
here="$qual/apps/01-kira-manga/manifest"

cd "$app"
# shellcheck disable=SC1091
source "$here/pin.env"

head_commit=$(git rev-parse HEAD)
if [[ $head_commit != "$SOURCE_COMMIT" ]]; then
  # The qualification branch descends from the pinned revision and may contain ONLY the
  # documented, owner-authorized edits. Anything else is a hard failure.
  git merge-base --is-ancestor "$SOURCE_COMMIT" HEAD || {
    echo "::error::app checkout does not descend from the pinned revision $SOURCE_COMMIT" >&2
    exit 1
  }
  allowed=$(printf '%s\n' \
    "settings.gradle.kts" \
    "gradle/libs.versions.toml" \
    "iosApp/iosApp/AppDelegate.swift" \
    "composeApp/build.gradle.kts" \
    "composeApp/src/iosCrashlytics/kotlin/me/manga/kira/crash/CrashSetup.kt" \
    "composeApp/src/iosNoCrashlytics/kotlin/me/manga/kira/crash/CrashSetup.kt" \
    "composeApp/src/iosMain/kotlin/me/manga/kira/crash/CrashSetup.kt" \
    ".github/workflows/qualify-ios-linux-campaign.yml" | sort)
  changed=$(git diff --name-only "$SOURCE_COMMIT" HEAD | sort)
  unexpected=$(comm -23 <(printf '%s\n' "$changed") <(printf '%s\n' "$allowed"))
  if [[ -n $unexpected ]]; then
    echo "::error::unexpected application changes on the qualification branch:" >&2
    printf '%s\n' "$unexpected" >&2
    exit 1
  fi
  printf 'branch_delta=%s\n' "$(printf '%s' "$changed" | tr '\n' ' ')" >&2
fi
printf 'head_commit=%s\n' "$head_commit" >&2
if [[ -n $(git status --porcelain --untracked-files=no) ]]; then
  echo "::error::app checkout has modified tracked files before manifest application" >&2
  git status --porcelain --untracked-files=no >&2
  exit 1
fi
for required in iosApp/iosApp/ContentView.swift iosApp/iosApp/NativeReader iosApp/iosApp/Assets.xcassets \
                iosApp/iosApp/PrivacyInfo.xcprivacy iosApp/iosApp/Settings.bundle composeApp/build.gradle.kts; do
  [[ -e $required ]] || { echo "::error::missing expected application path: $required" >&2; exit 1; }
done
[[ ! -e xtool.yml ]] || { echo "::error::application already ships an xtool.yml" >&2; exit 1; }

mkdir -p .option-a/host
cp "$here/xtool.yml" xtool.yml
cp "$here/host/KiraQualificationHost.swift" .option-a/host/
cp "$here/host/QualificationInfo.plist" .option-a/host/
install -m755 "$here/gradle-bridge" .option-a/gradle-bridge

# The only added paths must be the manifest, the harness and the bridge. Tracked files: unchanged.
if git status --porcelain --untracked-files=no | grep -q .; then
  echo "::error::tracked application files were modified by the harness overlay" >&2
  git status --porcelain --untracked-files=no >&2
  exit 1
fi
# Untracked campaign scaffolding (.qualification/.platform/.deps) is expected in the in-repo
# lane; only the manifest outputs are created here.
[[ -f xtool.yml && -f .option-a/gradle-bridge ]] || {
  echo "::error::manifest outputs are missing" >&2
  exit 1
}

# Swift source list in the manifest must exist verbatim.
python3 - "$app" "$here/xtool.yml" <<'PY'
import sys, pathlib, re
app, manifest = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
text = manifest.read_text()
block = text.split("sources:", 1)[1].split("debugSwiftDefines:", 1)[0]
missing = []
for line in block.splitlines():
    m = re.match(r'\s*-\s*"([^"]+)"', line)
    if not m:
        continue
    p = app / m.group(1)
    if not p.exists():
        missing.append(m.group(1))
if missing:
    sys.exit("missing manifest source(s): " + ", ".join(missing))
print(f"manifest sources verified: {len(block.splitlines())} entries")
PY

echo "manifest applied; tracked application tree unchanged"
