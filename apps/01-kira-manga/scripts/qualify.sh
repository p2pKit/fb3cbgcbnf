#!/usr/bin/env bash
# Kira Manga — Phase B build lane (Option A external manifest) on ubuntu-24.04.
#
# Runs only inside GitHub Actions with the campaign baseline provisioned. Fails closed on any
# missing credential or missing Kotlin/Native overlay; never substitutes the application's
# declared toolchain silently.
#
# Required environment (set by .github/workflows/qualify-01-kira-manga.yml):
#   GH_TOKEN               read:packages token for ghcr.io/ios-linux (IOS_LINUX_GHCR_TOKEN)
#   PACKAGE_REGISTRY_REF   pinned Xcode 27.2 OCI digest (repo variable)
#   PACKAGE_AGE_IDENTITY   age identity for the encrypted store (secret)
#   QUALIFICATION_REPO     qualification repository root (this checkout)
#   PLATFORM_REPO          ios-linux/ios-linux-qualification checkout
#   APP_REPO_URL           https://github.com/kira-manga/kira-app
#   RUNNER_TEMP, GITHUB_WORKSPACE, GITHUB_ACTIONS=true
set -euo pipefail
umask 077

[[ ${GITHUB_ACTIONS:-} == true ]] || { echo "::error::qualify.sh runs only in GitHub Actions" >&2; exit 2; }
[[ $(uname -sm) == 'Linux x86_64' ]] || { echo "::error::expected Linux x86_64" >&2; exit 2; }

qual=${QUALIFICATION_REPO:?}
platform=${PLATFORM_REPO:?}
app_dir=${APP_REPO_URL:-https://github.com/kira-manga/kira-app}
man="$qual/apps/01-kira-manga"
# shellcheck disable=SC1091
source "$man/manifest/pin.env"

step() { printf '\n== %s ==\n' "$*"; }
die() { echo "::error::$*" >&2; exit 1; }

step "credential preflight"
[[ -n ${GH_TOKEN:-} ]] || die "IOS_LINUX_GHCR_TOKEN is not provisioned; cannot pull pinned xtool/x86sim images"
[[ -n ${PACKAGE_REGISTRY_REF:-} ]] || die "QUALIFICATION_COMPONENT_REGISTRY_REF is not configured on this repository"
[[ -n ${PACKAGE_AGE_IDENTITY:-} ]] || die "QUALIFICATION_COMPONENT_AGE_IDENTITY is not provisioned; cannot decrypt the Xcode 27.2 store"
[[ -n ${KIRA_PACKAGES_READ_TOKEN:-} ]] || die "KIRA_PACKAGES_READ_TOKEN is required for me.manga.kira.source:source-engine:0.2.7"

step "Kotlin/Native Linux->Apple overlay availability"
if [[ $KONAN_LINUX_APPLE_OVERLAY != available ]]; then
  die "the pinned Linux->Apple Kotlin/Native overlay covers 2.4.10/2.4.20/2.4.21 only, and Kira pins Kotlin ${KOTLIN_VERSION}. \
Add a reviewed kotlin-${KOTLIN_VERSION}.patch to ${PLATFORM_REPO}/integrations/kotlin-linux-apple (or obtain owner approval for a \
documented external compiler substitution) and set KONAN_LINUX_APPLE_OVERLAY=available in apps/01-kira-manga/manifest/pin.env. \
This lane deliberately does not substitute the compiler silently."
fi
kla="$platform/integrations/kotlin-linux-apple"
for f in scripts/build-fast.sh scripts/prepare.sh scripts/toolchain.sh scripts/native-tool; do
  [[ -x "$kla/$f" || -f "$kla/$f" ]] || die "missing platform toolchain file: $kla/$f"
done

step "private job workspace"
root=$(mktemp -d "$RUNNER_TEMP/kira-build.XXXXXXXX")
export EXPORT_DIR="$RUNNER_TEMP/kira-export"
mkdir -p "$EXPORT_DIR"
copy_evidence() {
  local status=$?
  for log in xtool-build.log deps-refresh.log; do
    [[ -f $root/$log ]] && cp "$root/$log" "$EXPORT_DIR/$log" || true
  done
  [[ -d $RUNNER_TEMP/kira-export/deps ]] && true
  rm -rf "$root"
  return "$status"
}
trap copy_evidence EXIT
export TMPDIR="$root/tmp" XDG_CONFIG_HOME="$root/config" XDG_CACHE_HOME="$root/cache"
export GRADLE_USER_HOME="$root/gradle" KONAN_DATA_DIR="$root/konan" XTOOL_WORK="$root/work"
mkdir -p "$TMPDIR" "$XDG_CONFIG_HOME" "$XTOOL_WORK" "$root/handoff"
export LLVM_HOME=/usr/lib/llvm-20
export APPLE_TOOLCHAIN="$root/toolchain"
export KOTLIN_LINUX_APPLE="$kla"
export KOTLIN_VERSION IOS_MIN
export XTOOL_KONAN_TARGET=ios_simulator_arm64

step "encrypted Xcode 27.2 store -> private SDK tree"
bash "$qual/shared/setup/receive-xcode-registry.sh" "$root/handoff"
unset PACKAGE_AGE_IDENTITY
(
  cd "$root/handoff"
  unzip -q artifact.zip sdk.sha256 xcode-sdk-input.tar.zst
  rm -f artifact.zip
  grep -Ex '[0-9a-f]{64}  (\./)?xcode-sdk-input.tar.zst' sdk.sha256 | sha256sum -c -
  mkdir -p "$root/Xcode.app"
  tar --warning=no-unknown-keyword --zstd -xf xcode-sdk-input.tar.zst -C "$root/Xcode.app"
)
rm -rf "$root/handoff"
usr="$root/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr"
xtool sdk install --slim "$root/Xcode.app"
# Diagnostic: does the store itself carry Apple's simulator parts (SimulatorHID /
# CoreSimulatorBridge), which x86sim needs to boot a guest?
{
  find "$root/Xcode.app" -maxdepth 12 \( -name 'CoreSimulatorBridge*' -o -name 'SimulatorHID*' \) -print 2>/dev/null | head -20
} > "$RUNNER_TEMP/kira-export/simulator-parts.txt" 2>&1 || true
bundle="$XDG_CONFIG_HOME/swiftpm/swift-sdks/darwin.artifactbundle"
export LD64_LLD="$bundle/toolset/bin/orig/ld64.lld"
[[ -x $LD64_LLD ]] || die "ld64.lld missing from the installed darwin artifact bundle"
bash "$kla/scripts/toolchain.sh" "$APPLE_TOOLCHAIN" "$LLVM_HOME" "$usr"
sdk_rel=$(jq -er '.targetTriples["arm64-apple-ios-simulator"].sdkRootPath' "$bundle/swift-sdk.json")
SDKROOT=$(realpath -e "$bundle/$sdk_rel")
export SDKROOT
[[ $SDKROOT == "$root/"* ]] || die "SDKROOT escaped the private workspace"
export XTOOL_NATIVE_TOOL="$kla/scripts/native-tool"

step "pinned Kotlin/Native overlay"
"$kla/scripts/build-fast.sh"
"$kla/scripts/prepare.sh"

step "pinned application checkout"
if [[ -n ${APP_CHECKOUT:-} ]]; then
  # In-repository lane: this run's own checkout of the qualification branch. Lineage and the
  # exact allowed delta are asserted by manifest/apply-manifest.sh below.
  git -C "$APP_CHECKOUT" merge-base --is-ancestor "$SOURCE_COMMIT" HEAD \
    || die "APP_CHECKOUT does not descend from $SOURCE_COMMIT"
  # Tracked files only: the lane's auxiliary checkouts (.qualification/.platform/.deps) live
  # inside the repository directory and are untracked by design.
  [[ -z $(git -C "$APP_CHECKOUT" status --porcelain --untracked-files=no) ]] \
    || die "APP_CHECKOUT has modified tracked files before the overlay is applied"
  app_root=$APP_CHECKOUT
else
  git init -q "$root/app"
  git fetch --quiet --depth=1 "$app_dir" "$SOURCE_COMMIT" || die "cannot fetch $app_dir@$SOURCE_COMMIT"
  git -C "$root/app" checkout -q --detach FETCH_HEAD
  [[ $(git -C "$root/app" rev-parse HEAD) == "$SOURCE_COMMIT" ]] || die "application checkout is not $SOURCE_COMMIT"
  app_root=$root/app
fi
cd "$app_root"
app_sha=$(git rev-parse HEAD)
printf 'head_commit=%s\n' "$app_sha"
unset XTOOL_ACTOOL XTOOL_IBTOOL

step "external manifest application (tracked tree must stay byte-identical)"
bash "$man/manifest/apply-manifest.sh" "$app_root" "$qual"
[[ -n ${GITHUB_PATH:-} ]] && printf '%s\n' "$(dirname "$(command -v xtool)")" >> "$GITHUB_PATH"

step "dependency locks + verification metadata refresh (isolated branch only)"
if [[ ${REFRESH_LOCKS:-0} == 1 ]]; then
  # Kotlin 2.4.21 changes kotlin-stdlib/KGP artifact versions, so the app's STRICT locks and
  # sha256 verification metadata must be regenerated by the app's own Gradle before the strict
  # build. This records exactly what resolved on this runner; the files are uploaded for review
  # and commit. It never disables verification for the build itself.
  mkdir -p "$RUNNER_TEMP/kira-export/deps"
  # settings.gradle.kts refuses to run unless the start parameter is STRICT; writing metadata
  # takes precedence over verification inside Gradle.
  refresh_ok=0
  for attempt in 1 2 3; do
    if "$XTOOL_NATIVE_TOOL" gradle "$app_root/gradlew" \
        --no-daemon --no-configuration-cache \
        --write-locks --write-verification-metadata sha256 \
        -PkiraQualificationRefresh=true \
        -PkiraUseMavenLocal=false -Pandroid.builder.sdkDownload=false \
        -Pkotlin.disableSwiftPMImport=true -PkiraQualificationNoCrashlytics=true \
        -Pkotlin.compiler.execution.strategy=in-process \
        ":composeApp:compileKotlinIosSimulatorArm64" \
        ":composeApp:iosSimulatorArm64AggregateResources" \
        ":composeApp:linkDebugFrameworkIosSimulatorArm64" 2>&1 | tee "$root/deps-refresh.log"; then
      refresh_ok=1
      break
    fi
    # Retry only repository/transport flakes; a real build error must surface immediately.
    grep -Eq 'Could not resolve|Could not GET|Could not HEAD|status code (429|5[0-9][0-9])|Connection reset|Read timed out' \
      "$root/deps-refresh.log" || break
    echo "transient repository failure (attempt $attempt/3); retrying"
    sleep $((attempt * 20))
  done
  [[ $refresh_ok == 1 ]] || die "dependency lock/verification refresh failed"
  changed=$(git -C "$app_root" status --porcelain --untracked-files=no | awk '{print $2}')
  [[ -n $changed ]] || die "lock refresh produced no changes; expected kotlin 2.4.21 artifacts"
  while IFS= read -r file; do
    [[ -n $file ]] || continue
    install -D -m 644 "$app_root/$file" "$RUNNER_TEMP/kira-export/deps/$file"
    printf '%s\n' "$file"
  done <<< "$changed" | tee "$RUNNER_TEMP/kira-export/deps/changed-files.txt"
  grep -viE 'token|password|secret|authorization' "$root/deps-refresh.log" \
    > "$RUNNER_TEMP/kira-export/deps-refresh.log" || true
fi

step "build the real application host + ComposeApp framework"
export KIRA_PACKAGES_READ_TOKEN
/usr/bin/time -p -o "$root/build.time" xtool dev build \
  --configuration debug \
  --triple arm64-apple-ios-simulator \
  --receipt .option-a/receipt.json 2>&1 | tee "$root/xtool-build.log"

step "verify the produced bundle"
appbundle="$app_root/xtool/$PRODUCT_NAME"
[[ -d $appbundle ]] || die "expected bundle not produced at $appbundle"
mkdir -p "$RUNNER_TEMP/kira-export"
python3 -B "$man/scripts/verify_app.py" "$appbundle" "$BUNDLE_ID_DEBUG" "Kira" \
  "$RUNNER_TEMP/kira-export/app-receipt.json"

step "package the simulator handoff"
tar --format=gnu -C "$(dirname "$appbundle")" -cf - "$(basename "$appbundle")" \
  | zstd -19 -T0 -q -o "$RUNNER_TEMP/kira-export/simulator-app.tar.zst"
( cd "$RUNNER_TEMP/kira-export" && sha256sum simulator-app.tar.zst > app.sha256 )
cp "$app_root/.option-a/receipt.json" "$RUNNER_TEMP/kira-export/xtool-receipt.json"
python3 - "$RUNNER_TEMP/kira-export" "$root" "$SOURCE_COMMIT" "$app_sha" <<'PY'
import json, pathlib, sys
export, root, commit = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
head = sys.argv[4]
timing = (root / "build.time").read_text().split()
seconds = float(timing[timing.index("real") + 1]) if "real" in timing else None
receipt = {
    "app": "kira-manga",
    "source_commit": commit,
    "branch_head": head,
    "phase": "app",
    "build_host": "ubuntu-24.04",
    "build_source": "external xtool.yml manifest",
    "harness": False,
    "host": "real application host (iOSApp/AppDelegate/ContentView/native reader)",
    "build_seconds": seconds,
    "product": "Kira.app",
    "bundle_id": "me.manga.kira.debug",
    "architecture": "arm64",
    "platform": "iOS Simulator",
}
(export / "build-receipt.json").write_text(json.dumps(receipt, indent=2, sort_keys=True) + "\n")
print(json.dumps(receipt, indent=2, sort_keys=True))
PY

step "Release simulator build (non-fatal; evidence only)"
release_status=skipped
if [[ ${BUILD_RELEASE:-0} == 1 ]]; then
  if ( cd "$app_root" && timeout 3600 xtool dev build \
        --configuration release \
        --triple arm64-apple-ios-simulator \
        --receipt .option-a/receipt-release.json ) > "$EXPORT_DIR/xtool-build-release.log" 2>&1; then
    release_status=ok
    if [[ -d $app_root/xtool/$PRODUCT_NAME ]]; then
      python3 -B "$man/scripts/verify_app.py" "$app_root/xtool/$PRODUCT_NAME" "$BUNDLE_ID_DEBUG" "Kira" \
        "$EXPORT_DIR/app-receipt-release.json" >> "$EXPORT_DIR/xtool-build-release.log" 2>&1 || release_status=verify-failed
      tar --format=gnu -C "$(dirname "$app_root/xtool/$PRODUCT_NAME")" -czf "$EXPORT_DIR/Kira-release.app.tgz" "$PRODUCT_NAME" || true
      cp "$app_root/.option-a/receipt-release.json" "$EXPORT_DIR/xtool-receipt-release.json" 2>/dev/null || true
    fi
  else
    release_status=failed
  fi
  sanitize "$EXPORT_DIR/xtool-build-release.log" "$EXPORT_DIR/xtool-build-release.sanitized.log" || true
fi
printf 'release_build=%s\n' "$release_status" | tee "$EXPORT_DIR/release-build-status.txt"

step "arm64 iPhoneOS Release .ipa + .dSYM (non-fatal; evidence only)"
ipa_status=skipped
if [[ ${BUILD_IPA:-0} == 1 ]]; then
  if ( cd "$app_root" && timeout 3600 xtool dev build \
        --configuration release \
        --triple arm64-apple-ios \
        --ipa \
        --receipt .option-a/receipt-ipa.json ) > "$EXPORT_DIR/xtool-build-ipa.log" 2>&1; then
    ipa=$(find "$app_root/xtool" -maxdepth 1 -name '*.ipa' -print -quit || true)
    if [[ -n $ipa ]]; then
      ipa_status=ok
      cp "$ipa" "$EXPORT_DIR/" || true
      [[ -d ${ipa%.ipa}.app.dSYM ]] && cp -a "${ipa%.ipa}.app.dSYM" "$EXPORT_DIR/" || true
      cp "$app_root/.option-a/receipt-ipa.json" "$EXPORT_DIR/xtool-receipt-ipa.json" 2>/dev/null || true
    else
      ipa_status=no-ipa-produced
    fi
  else
    ipa_status=failed
  fi
  sanitize "$EXPORT_DIR/xtool-build-ipa.log" "$EXPORT_DIR/xtool-build-ipa.sanitized.log" || true
fi
printf 'device_ipa=%s\n' "$ipa_status" | tee "$EXPORT_DIR/ipa-status.txt"

unset KIRA_PACKAGES_READ_TOKEN

step "sanitize logs"
grep -viE 'token|password|secret|identity|authorization' "$root/xtool-build.log" \
  > "$RUNNER_TEMP/kira-export/xtool-build.log" || true
printf 'build lane completed: %s\n' "$RUNNER_TEMP/kira-export"
