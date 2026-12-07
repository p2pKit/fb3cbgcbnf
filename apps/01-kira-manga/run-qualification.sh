#!/usr/bin/env bash
# Kira Manga — campaign Phase B–E driver, executed by
# ios-linux/ios-linux-qualification `.github/workflows/campaign-14app-runner.yml`.
#
# The runner has already: checked out p2pKit/fb3cbgcbnf@agent-01-kira-manga into $CAMPAIGN_DIR,
# provisioned pinned xtool 4af76c88 + x86sim 0b82626e6 + actool + ui-test-actions eb4aa111,
# decrypted the Xcode 27.2 (27B52) slim store into $XCODE_APP_DIR, run `xtool sdk install --slim`,
# exported $SWIFT_SDK_BUNDLE/$SDKROOT_SIM/$SDKROOT_IOS (and optionally fetched iOS 24B8117), and
# UNSET every secret before invoking this file.
#
# Everything written to $EVIDENCE_DIR is uploaded as artifact campaign-01-kira-manga-evidence.
# No application file is modified here: the external xtool.yml manifest is applied to a job-local
# clone and the tracked tree is asserted unchanged.
set -euo pipefail
umask 077

phase=${QUAL_PHASE:-all}          # build | runtime | all
mode=${QUAL_MODE:-both}           # 1x | 2x | both
app_dir=${APP_DIR:?APP_DIR}
evidence=${EVIDENCE_DIR:?EVIDENCE_DIR}
work=${WORK_DIR:?WORK_DIR}
platform_root=$(dirname "$(dirname "${KOTLIN_LINUX_APPLE:?}")")
app_ref=${KIRA_APP_REF:-qualify/ios-linux-campaign}
app_commit_expected=${KIRA_APP_COMMIT_HEAD:-de51a577}
boot_budget=${BOOT_BUDGET_SECONDS:-900}

mkdir -p "$evidence"/{build,runtime,uitest,perf,logs}
log="$evidence/logs/run.log"
exec > >(tee -a "$log") 2>&1

step() { printf '\n===== %s =====\n' "$*"; }
die()  { printf '\n::error::%s\n' "$*"; exit 1; }

# Sanitize: strip anything that looks like a credential from evidence logs.
sanitize() {
  local src=$1 dst=$2
  grep -viE 'authorization|bearer |ghp_|github_pat_|AGE-SECRET-KEY|password|token=' "$src" > "$dst" || true
}

json() { python3 -c 'import json,sys; print(json.dumps(json.loads(sys.stdin.read()), indent=2, sort_keys=True))'; }

step "environment (paths only)"
{
  printf 'phase=%s mode=%s\n' "$phase" "$mode"
  for v in XTOOL_BIN X86SIM_BIN ACTOOL_BIN UITA_DIR XCODE_APP_DIR SWIFT_SDK_BUNDLE SDKROOT_SIM SDKROOT_IOS LLVM_HOME KOTLIN_LINUX_APPLE WORK_DIR APP_DIR PLATFORM_ROOT; do
    printf '%s=%s\n' "$v" "${!v-}"
  done
} | tee "$evidence/logs/environment.txt"

[[ -n ${XTOOL_BIN:-} && -x $XTOOL_BIN ]] || die "xtool binary missing from runner environment"
[[ -n ${X86SIM_BIN:-} && -x $X86SIM_BIN ]] || die "x86sim binary missing from runner environment"
[[ -n ${SDKROOT_SIM:-} && -d $SDKROOT_SIM ]] || die "simulator SDKROOT missing from runner environment"
[[ -n ${LLVM_HOME:-} && -d $LLVM_HOME ]] || die "LLVM_HOME missing from runner environment"
[[ -d $KOTLIN_LINUX_APPLE ]] || die "Kotlin/Native Linux→Apple overlay missing"

step "pinned tool identities"
{
  "$XTOOL_BIN" --version || true
  "$X86SIM_BIN" help 2>&1 | head -3 || true
  "$LLVM_HOME/bin/clang" --version | head -2
  swift --version
} 2>&1 | tee "$evidence/build/tool-versions.txt"

step "job-local application clone ($app_ref)"
app="$work/kira-app"
rm -rf "$app"
git clone --quiet --depth 1 --branch "$app_ref" https://github.com/kira-manga/kira-app.git "$app" \
  || die "cannot clone kira-manga/kira-app@$app_ref"
app_sha=$(git -C "$app" rev-parse HEAD)
printf 'app_repo=%s\napp_ref=%s\napp_commit=%s\n' kira-manga/kira-app "$app_ref" "$app_sha" \
  | tee "$evidence/build/app-revision.txt"
[[ $app_sha == "$app_commit_expected"* ]] || printf '::warning::branch head %s != expected %s\n' "$app_sha" "$app_commit_expected"

step "apply the external manifest (tracked tree must stay identical)"
bash "$app_dir/manifest/apply-manifest.sh" "$app" "$CAMPAIGN_DIR" 2>&1 | tee "$evidence/build/manifest-apply.txt"
git -C "$app" status --porcelain --untracked-files=no | tee "$evidence/build/tracked-tree.txt"
[[ -z $(cat "$evidence/build/tracked-tree.txt") ]] || die "tracked application files changed"

# ---------------------------------------------------------------------------------------------
# Kotlin/Native Linux→Apple toolchain (pinned overlay), Kotlin version from the campaign pin.
# ---------------------------------------------------------------------------------------------
# shellcheck disable=SC1091
source "$app_dir/manifest/pin.env"
[[ $KOTLIN_VERSION == 2.4.21 ]] || die "unexpected KOTLIN_VERSION=$KOTLIN_VERSION"

export XTOOL_WORK="$work/toolchain"
export KONAN_DATA_DIR="$work/konan"
export KOTLIN_LINUX_APPLE
export XTOOL_KONAN_TARGET=ios_simulator_arm64
export IOS_MIN
export APPLE_TOOLCHAIN="$work/apple-toolchain"
export PLATFORM_ROOT="$platform_root"
export LD64_LLD="$SWIFT_SDK_BUNDLE/toolset/bin/orig/ld64.lld"
export SDKROOT="$SDKROOT_SIM"
export XTOOL_NATIVE_TOOL="$KOTLIN_LINUX_APPLE/scripts/native-tool"
export PATH="$LLVM_HOME/bin:$PATH"
mkdir -p "$XTOOL_WORK" "$KONAN_DATA_DIR"

step "build the destination Apple toolchain view"
[[ -x $LD64_LLD ]] || die "ld64.lld missing from $SWIFT_SDK_BUNDLE"
xcode_usr="$XCODE_APP_DIR/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr"
[[ -d $xcode_usr ]] || die "Xcode toolchain not found in \$XCODE_APP_DIR"
timeout 300 bash "$KOTLIN_LINUX_APPLE/scripts/toolchain.sh" "$APPLE_TOOLCHAIN" "$LLVM_HOME" "$xcode_usr" \
  | tee "$evidence/build/apple-toolchain.txt"
for tool in ld libtool strip dsymutil; do [[ -x $APPLE_TOOLCHAIN/bin/$tool ]] || die "Apple toolchain $tool missing"; done

step "Kotlin/Native $KOTLIN_VERSION Linux→Apple overlay (build-fast + prepare)"
timeout 900 bash "$KOTLIN_LINUX_APPLE/scripts/build-fast.sh" 2>&1 | tee "$evidence/build/konan-build-fast.log"
timeout 1200 bash "$KOTLIN_LINUX_APPLE/scripts/prepare.sh" 2>&1 | tee "$evidence/build/konan-prepare.log"
rg_konan="$XTOOL_WORK/kn"
[[ -x $rg_konan/bin/konanc ]] || die "prepared Kotlin/Native distribution is incomplete"

step "toolchain sanity (NOT application evidence): compile+link a Kotlin iOS simulator framework"
sanity="$work/sanity"
mkdir -p "$sanity"
cat > "$sanity/sanity.kt" <<'KOTLIN'
fun kiraToolchainSanity(): String = "kira-toolchain-ok"
KOTLIN
toolchain_status=ok
if timeout 420 "$rg_konan/bin/konanc" -target ios_simulator_arm64 -produce framework \
     -o "$sanity/Sanity" "$sanity/sanity.kt" > "$evidence/build/toolchain-sanity.log" 2>&1; then
  printf 'konanc framework link: ok\n' | tee -a "$evidence/build/toolchain-sanity.log"
else
  toolchain_status=failed
  printf 'konanc framework link: FAILED\n' | tee -a "$evidence/build/toolchain-sanity.log"
fi
sanitize "$evidence/build/toolchain-sanity.log" "$evidence/build/toolchain-sanity.sanitized.log"
printf 'toolchain_sanity=%s\n' "$toolchain_status" | tee "$evidence/build/toolchain-sanity.txt"

# ---------------------------------------------------------------------------------------------
# Phase B — real application build through the external manifest.
# ---------------------------------------------------------------------------------------------
step "Gradle environment probe"
( cd "$app" && ./gradlew --version ) 2>&1 | tee "$evidence/build/gradle-version.txt"

step "Phase B: xtool dev build (Debug, arm64 iOS Simulator)"
build_status=failed
set +e
( cd "$app" && timeout 4200 "$XTOOL_BIN" dev build \
    --configuration debug \
    --triple arm64-apple-ios-simulator \
    --receipt .option-a/receipt.json ) > "$evidence/build/xtool-build.log" 2>&1
build_rc=$?
set -e
sanitize "$evidence/build/xtool-build.log" "$evidence/build/xtool-build.sanitized.log"
printf 'xtool_build_exit=%s\n' "$build_rc" | tee "$evidence/build/xtool-build-status.txt"

# Classify the failure without guessing.
classification=unknown
if (( build_rc == 0 )) && [[ -d $app/xtool/$PRODUCT_NAME ]]; then
  build_status=ok
  classification=built
else
  logf="$evidence/build/xtool-build.sanitized.log"
  if grep -q 'maven.pkg.github.com/kira-manga/kira-source-engine' "$logf" \
     && grep -Eq '401|403|Unauthorized|Could not resolve' "$logf"; then
    classification=blocked_private_dependency
  elif grep -Eq 'Could not resolve me\.manga\.kira\.source:source-engine' "$logf"; then
    classification=blocked_private_dependency
  elif grep -Eq 'Unsupported|unsupported|No such file|error: ' "$logf"; then
    classification=build_error
  elif (( build_rc == 124 )); then
    classification=timeout
  fi
fi
printf 'build_status=%s\nclassification=%s\n' "$build_status" "$classification" \
  | tee "$evidence/build/classification.txt"

if [[ $build_status == ok ]]; then
  step "verify the produced bundle"
  appbundle="$app/xtool/$PRODUCT_NAME"
  python3 -B "$app_dir/scripts/verify_app.py" "$appbundle" "$BUNDLE_ID_DEBUG" "Kira" \
    "$evidence/build/app-receipt.json" | tee "$evidence/build/bundle-verify.txt"
  cp "$app/.option-a/receipt.json" "$evidence/build/xtool-receipt.json" 2>/dev/null || true
  tar --format=gnu -C "$(dirname "$appbundle")" -czf "$evidence/build/Kira.app.tgz" "$(basename "$appbundle")"
  python3 - "$evidence" "$app_sha" <<'PY'
import json, pathlib, sys
ev, sha = pathlib.Path(sys.argv[1]), sys.argv[2]
(ev / "build/build-receipt.json").write_text(json.dumps({
    "app": "kira-manga", "commit": sha, "phase": "app", "build_host": "ubuntu-24.04",
    "build_source": "campaign-14app-runner external manifest", "product": "Kira.app",
    "bundle_id": "me.manga.kira.debug", "architecture": "arm64", "platform": "iOS Simulator",
}, indent=2, sort_keys=True) + "\n")
PY
fi

# ---------------------------------------------------------------------------------------------
# Phases C–E — only when a bundle exists.
# ---------------------------------------------------------------------------------------------
if [[ $build_status == ok && $phase != build ]]; then
  step "Phase C: boot pinned x86sim guest and install"
  device="kira"
  "$X86SIM_BIN" device delete "$device" --stop > /dev/null 2>&1 || true
  "$X86SIM_BIN" device create --model "iPhone 17 Pro" --ios 24B8117 "$device" \
    | tee "$evidence/runtime/device-create.txt"
  boot_start=$SECONDS
  if ! timeout "$boot_budget" "$X86SIM_BIN" start "$device" --wait 600 > "$evidence/runtime/boot.log" 2>&1; then
    printf 'boot_failed=1\n' | tee "$evidence/runtime/boot-status.txt"
    die "x86sim guest failed to boot within ${boot_budget}s"
  fi
  printf 'boot_seconds=%s\n' "$((SECONDS - boot_start))" | tee "$evidence/runtime/boot-status.txt"
  timeout 900 "$X86SIM_BIN" --phone "$device" wait home 900 || die "guest never reached Home"

  install_start=$SECONDS
  timeout 600 "$X86SIM_BIN" --phone "$device" install "$app/xtool/$PRODUCT_NAME" \
    | tee "$evidence/runtime/install.txt"
  printf 'install_seconds=%s\n' "$((SECONDS - install_start))" | tee -a "$evidence/runtime/install.txt"
  "$X86SIM_BIN" --phone "$device" listapps --json > "$evidence/runtime/listapps.json"
  python3 - "$evidence/runtime/listapps.json" "$BUNDLE_ID_DEBUG" <<'PY'
import json, sys
apps = json.load(open(sys.argv[1])); bundle = sys.argv[2]
def walk(v):
    if isinstance(v, dict):
        return v.get("CFBundleIdentifier") == bundle or any(walk(x) for x in v.values())
    if isinstance(v, list):
        return any(walk(x) for x in v)
    return False
if not walk(apps):
    raise SystemExit(f"{bundle} missing from installed apps")
print(f"installed {bundle}")
PY
  launch_start=$SECONDS
  timeout 300 "$X86SIM_BIN" --phone "$device" launch --console "$BUNDLE_ID_DEBUG" \
    > "$evidence/runtime/launch.txt" 2>&1 || true
  printf 'launch_seconds=%s\n' "$((SECONDS - launch_start))" | tee -a "$evidence/runtime/launch.txt"
  sleep 10
  "$X86SIM_BIN" --phone "$device" app-state "$BUNDLE_ID_DEBUG" --json > "$evidence/runtime/app-state.json" || true
  "$X86SIM_BIN" --phone "$device" screenshot "$evidence/runtime/01-first-screen.png" || true
  "$X86SIM_BIN" --phone "$device" snapshot --json > "$evidence/runtime/first-tree.json" || true

  step "Phase D/E: ui-test-actions session + suite"
  shim_dir="$platform_root/integrations/ui-test-actions"
  [[ -f $shim_dir/ios_x86sim.py && -f $shim_dir/x86sim-session.patch ]] \
    || die "platform UITA shim missing at $shim_dir"
  uita="$work/uita"
  rm -rf "$uita"; cp -a "$UITA_DIR" "$uita"
  git -C "$uita" apply "$shim_dir/x86sim-session.patch"
  cp "$shim_dir/ios_x86sim.py" "$uita/"
  python3 -m venv "$work/venv"
  py="$work/venv/bin/python"
  export PATH="$work/venv/bin:$PATH"
  export UI_TEST_TARGET=ios UI_TEST_TRANSPORT=local UI_TEST_DURATION=180
  export UI_TEST_STARTUP_TIMEOUT=180 UI_TEST_DEVICE_ISOLATION=1
  export UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$X86SIM_BIN" UI_TEST_DEVICE="$device"
  export UI_TEST_APP_IDS="$BUNDLE_ID_DEBUG"
  export UI_TEST_IOS_X86SIM_TEXT_MODE=software-targeted UI_TEST_IOS_X86SIM_LONG_INSTALL=1
  export UI_TEST_APP_INSTALLS
  UI_TEST_APP_INSTALLS=$(printf '{"%s":"%s"}' "$BUNDLE_ID_DEBUG" "$app/xtool/$PRODUCT_NAME")
  export UI_TEST_TOKEN_SHA256
  UI_TEST_TOKEN_SHA256=$("$py" - "$work/token" <<'PY'
import hashlib, secrets, sys
t = secrets.token_hex(32); open(sys.argv[1], "w").write(t + "\n")
print(hashlib.sha256(t.encode()).hexdigest())
PY
)
  "$py" -u "$uita/session.py" "$work" > "$evidence/logs/uita-server.log" 2>&1 &
  session_pid=$!
  for _ in $(seq 1 180); do
    [[ -s $work/connection.json ]] && break
    kill -0 "$session_pid" 2>/dev/null || die "UITA session exited before publishing connection.json"
    sleep 1
  done
  [[ -s $work/connection.json ]] || die "UITA session never published connection.json"

  set +e
  PYTHONPATH="$uita:$app_dir/uitest" timeout 2400 "$py" -B "$app_dir/uitest/kira_suite.py" \
    --connection "$work/connection.json" --token-file "$work/token" \
    --output "$evidence/uitest/kira-report.json" --bundle-id "$BUNDLE_ID_DEBUG" \
    --app-sha256 "$(sha256sum "$app/xtool/$PRODUCT_NAME/Kira" | cut -d' ' -f1)" \
    --activation-link "${KIRA_ACTIVATION_LINK:-}" > "$evidence/uitest/suite.log" 2>&1
  suite_rc=$?
  set -e
  printf 'suite_exit=%s\n' "$suite_rc" | tee "$evidence/uitest/suite-status.txt"
  "$X86SIM_BIN" --phone "$device" app-state "$BUNDLE_ID_DEBUG" --json > "$evidence/runtime/app-state-final.json" || true
  timeout 90 "$X86SIM_BIN" --phone "$device" logs "$BUNDLE_ID_DEBUG" > "$evidence/logs/device.log" 2>&1 || true
  "$X86SIM_BIN" stop "$device" > /dev/null 2>&1 || true
  [[ $suite_rc == 0 ]] || printf '::warning::UITA suite reported failures; see evidence\n'
fi

step "done"
{
  printf 'phase=%s\n' "$phase"
  printf 'app_commit=%s\n' "$app_sha"
  printf 'toolchain_sanity=%s\n' "$toolchain_status"
  printf 'build_status=%s\n' "$build_status"
  printf 'classification=%s\n' "$classification"
} | tee "$evidence/summary.txt"

[[ $build_status == ok ]] || exit 1
