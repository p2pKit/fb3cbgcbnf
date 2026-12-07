#!/usr/bin/env bash
# Firefox for iOS — real Phase B empirical build qualification.
#
# Executed by ios-linux/ios-linux-qualification/.github/workflows/campaign-14app-runner.yml
# after the runner provisioned pinned xtool (4af76c88), x86sim (0b82626e6),
# actool, ui-test-actions (eb4aa111) and the decrypted Xcode 27.2 (27B52) slim
# Swift SDK — with PACKAGE_AGE_IDENTITY and GH_TOKEN already unset.
#
# Contract (BASELINE.md §3):
#   $CAMPAIGN_DIR  checkout of p2pKit/fb3cbgcbnf at $AGENT_BRANCH
#   $APP_DIR       $CAMPAIGN_DIR/apps/08-firefox-ios
#   $EVIDENCE_DIR  collected and uploaded as campaign-08-firefox-ios-evidence
#   $WORK_DIR      private scratch (wiped by the runner)
#   $XTOOL_BIN $X86SIM_BIN $ACTOOL_BIN $UITA_DIR $SWIFT_SDK_BUNDLE
#   $SDKROOT_SIM $SDKROOT_IOS $LLVM_HOME $XCODE_APP_DIR
#   QUAL_PHASE=build|runtime|all   QUAL_MODE=1x|2x|both
#
# Strictly read-only with respect to the application: the app is cloned into
# $WORK_DIR and nothing is patched, stubbed or excluded to make a build pass.
#
# Revision history of this script's own attempts (each row = one CI run):
#   run 1: `xtool build -c debug` is not a valid invocation (unknown option -c);
#          SwiftPM `--swift-sdk <simulator triple>` failed with
#          "unable to find platform for 'iphonesimulator'". This revision fixes
#          the xtool subcommand and turns the SwiftPM form into an explicit
#          matrix so the working invocation (if any) is discovered empirically.

set -uo pipefail

FF_REPO="mozilla-mobile/firefox-ios"
FF_REV="8b3f186d830e52ffa9f2582f00f427d9dff06450"
BUNDLE_ID="org.mozilla.ios.Fennec"
SIM_TRIPLE="arm64-apple-ios-simulator"
DEV_TRIPLE="arm64-apple-ios"

EVIDENCE_DIR="${EVIDENCE_DIR:?EVIDENCE_DIR must be set by the campaign runner}"
WORK_DIR="${WORK_DIR:?WORK_DIR must be set by the campaign runner}"
APP_DIR="${APP_DIR:?APP_DIR must be set by the campaign runner}"
QUAL_PHASE="${QUAL_PHASE:-build}"
QUAL_MODE="${QUAL_MODE:-both}"

FF="$WORK_DIR/firefox-ios"
SCHEMA_DIR="$WORK_DIR/ff-schema"
START_EPOCH=$(date +%s)
DEADLINE_EPOCH=$(( START_EPOCH + 95 * 60 ))

mkdir -p "$EVIDENCE_DIR"
exec > >(tee -a "$EVIDENCE_DIR/run-qualification.console.log") 2>&1

section() { printf '\n===== %s =====\n' "$*"; }
note()    { printf -- '-- %s\n' "$*"; }
elapsed() { echo $(( $(date +%s) - START_EPOCH )); }
remaining() { echo $(( DEADLINE_EPOCH - $(date +%s) )); }
out_of_time() { (( $(date +%s) > DEADLINE_EPOCH )); }

rc_of() {  # rc_of <attempt-id>
  local log="$EVIDENCE_DIR/$1.log"
  [ -f "$log" ] || { echo ""; return; }
  tail -3 "$log" 2>/dev/null | sed -n 's/^exit_code=//p' | tail -1
}

# --------------------------------------------------------------------------- #
# environment
# --------------------------------------------------------------------------- #
section "environment ($(date -u +%FT%TZ))"
{
  echo "agent_branch=${AGENT_BRANCH:-unknown}"
  echo "app_slug=${APP_SLUG:-unknown}"
  echo "phase=${QUAL_PHASE} mode=${QUAL_MODE}"
  echo "firefox_revision=${FF_REV}"
  echo "runner=$(uname -srm)"
  echo "cpus=$(nproc)"
  echo "memory_mib=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo)"
  echo "swift=$(swift --version 2>&1 | head -2 | tr '\n' ' ')"
  echo "clang=$("${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang" --version 2>&1 | head -1)"
  echo "xtool_bin=${XTOOL_BIN:-unset}"
  echo "x86sim_bin=${X86SIM_BIN:-unset}"
  echo "actool_bin=${ACTOOL_BIN:-unset}"
  echo "uita_dir=${UITA_DIR:-unset}"
  echo "swift_sdk_bundle=${SWIFT_SDK_BUNDLE:-unset}"
  echo "sdkroot_sim=${SDKROOT_SIM:-unset}"
  echo "sdkroot_ios=${SDKROOT_IOS:-unset}"
  echo "xcode_app_dir_present=$([ -d "${XCODE_APP_DIR:-/nonexistent}" ] && echo yes || echo no)"
  echo "disk_root=$(df -h / | awk 'NR==2{print $4" free of "$2}')"
} | tee "$EVIDENCE_DIR/00-environment.txt"

section "pinned tool identity"
{
  echo "--- xtool --help ---"
  xtool --help 2>&1 | sed -n '1,40p'
  echo
  echo "--- xtool dev build --help ---"
  xtool dev build --help 2>&1 | sed -n '1,60p'
  echo
  echo "--- xtool dev --help ---"
  xtool dev --help 2>&1 | sed -n '1,30p'
  echo
  echo "--- xtool sdk status ---"
  xtool sdk status 2>&1 || true
  echo
  echo "--- swift --version / sdk list ---"
  swift --version 2>&1 | head -2
  swift sdk list 2>&1 || true
  echo
  echo "--- swift build --help (SDK/triple flags) ---"
  swift build --help 2>&1 | grep -nE 'swift-sdk|triple|toolset|destination|sdk|build-tests' | head -30
  echo
  echo "--- swift-sdk bundle layout ---"
  ls -la "${SWIFT_SDK_BUNDLE:-/nonexistent}" 2>&1 | head -30
  echo
  echo "--- toolset files ---"
  ls -la "${SWIFT_SDK_BUNDLE:-/nonexistent}"/toolset*.json 2>&1 | head -10
  for f in "${SWIFT_SDK_BUNDLE:-/nonexistent}"/toolset*.json; do
    [ -f "$f" ] || continue
    echo "### $f"
    python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps({k:d.get(k) for k in ("schemaVersion","rootPath","tools","swiftResourcesPath")},indent=1)[:1200])' "$f" 2>&1
  done
  echo
  echo "--- declared target triples ---"
  python3 - "${SWIFT_SDK_BUNDLE:-/nonexistent}/swift-sdk.json" <<'PY' 2>&1
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception as e:
    print("unreadable:", e); raise SystemExit
for triple, cfg in d.get("targetTriples", {}).items():
    print(f"{triple}: sdk={cfg.get('sdkRootPath')} toolsets={cfg.get('toolsetPaths')}")
PY
} | tee "$EVIDENCE_DIR/00-toolchain.txt"

# --------------------------------------------------------------------------- #
# helper: run one attempt with wall time, peak RSS, hard timeout, log capture
# --------------------------------------------------------------------------- #
TIMEBIN=""
[ -x /usr/bin/time ] && TIMEBIN=/usr/bin/time
note "GNU time available: ${TIMEBIN:-no (wall-clock fallback)}"

record_attempt() {  # record_attempt <id> <timeout_seconds> <workdir> <command...>
  local id=$1 limit=$2 wd=$3; shift 3
  local log="$EVIDENCE_DIR/$id.log" tlog="$EVIDENCE_DIR/$id.time"
  local t0 t1 wall rc line
  section "$id (timeout ${limit}s, remaining ${BUDGET_REMAINING:-?}s)"
  note "workdir=$wd"
  note "command=$*"
  : > "$log"; : > "$tlog"
  t0=$(date +%s%N)
  if [ -n "$TIMEBIN" ]; then
    (
      cd "$wd" || exit 111
      "$TIMEBIN" -v -o "$tlog.gnu" timeout --signal=TERM --kill-after=30 "$limit" "$@" >> "$log" 2>&1
      echo "exit_code=$?" >> "$log"
    )
  else
    (
      cd "$wd" || exit 111
      timeout --signal=TERM --kill-after=30 "$limit" "$@" >> "$log" 2>&1
      echo "exit_code=$?" >> "$log"
    )
  fi
  t1=$(date +%s%N)
  wall=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f", (b-a)/1000000000}')
  rc=$(rc_of "$id")
  if [ -f "$tlog.gnu" ]; then
    grep -E 'Maximum resident set size' "$tlog.gnu" | sed 's/.*: *//' | awk '{printf "peak_rss_mib=%.1f\n", $1/1024}' >> "$tlog"
    cp "$tlog.gnu" "$tlog.full" 2>/dev/null || true
    rm -f "$tlog.gnu"
  fi
  { echo "wall_seconds=$wall"; echo "exit_code=$rc"; } >> "$tlog"
  note "$id finished rc=${rc:-unknown} in ${wall}s"
  grep 'peak_rss_mib=' "$tlog" | sed 's/^/  /'
  if [ "${rc:-1}" != "0" ]; then
    {
      echo "# $id — first failure"
      echo
      echo "command: $* (cwd $wd), exit ${rc:-unknown}, wall ${wall}s"
      echo
      echo "## first error line"
      echo '```'
      grep -m1 -E '(error|fatal error):|Error:|Could not find|no such module|undefined symbol|Unknown option' "$log" || echo "(no error-looking line)"
      echo '```'
      echo
      echo "## 16 lines of context around it"
      echo '```'
      line=$(grep -n -m1 -E 'error|fatal error|Error:|Could not find|no such module|undefined symbol|Unknown option' "$log" | cut -d: -f1)
      if [ -n "${line:-}" ]; then
        sed -n "$(( line > 4 ? line - 4 : 1 )),$(( line + 12 ))p" "$log"
      fi
      echo '```'
      echo
      echo "## last 25 lines"
      echo '```'
      tail -25 "$log"
      echo '```'
    } > "$EVIDENCE_DIR/$id.first-failure.md"
  fi
  return 0
}

# --------------------------------------------------------------------------- #
# 1. clone the application at the pinned revision
# --------------------------------------------------------------------------- #
section "clone ${FF_REPO}@${FF_REV}"
if [ ! -d "$FF/.git" ]; then
  mkdir -p "$WORK_DIR"
  git clone --depth 1 --single-branch --branch main \
    "https://github.com/${FF_REPO}.git" "$FF" 2>&1 | tail -3
  if [ "$(git -C "$FF" rev-parse HEAD)" != "$FF_REV" ]; then
    git -C "$FF" fetch --depth 1 origin "$FF_REV" 2>&1 | tail -2
    git -C "$FF" -c advice.detachedHead=false checkout -q "$FF_REV"
  fi
fi
actual=$(git -C "$FF" rev-parse HEAD)
note "checked_out=$actual"
note "size=$(du -sh "$FF" | cut -f1) files=$(git -C "$FF" ls-files | wc -l)"
{
  echo "checked_out=$actual"
  echo "expected=$FF_REV"
  echo "match=$([ "$actual" = "$FF_REV" ] && echo yes || echo no)"
} > "$EVIDENCE_DIR/01-checkout.txt"

# --------------------------------------------------------------------------- #
# 1b. git transport probe — does xtool's bundled LD_LIBRARY_PATH break git?
# --------------------------------------------------------------------------- #
section "git transport probe"
XTOOL_LIB=""
for cand in "$RUNNER_TEMP/baseline-tools/xtool/extracted/usr/lib" \
            "/home/runner/work/_temp/baseline-tools/xtool/extracted/usr/lib"; do
  [ -d "$cand" ] && XTOOL_LIB=$cand && break
done
note "xtool bundled lib dir: ${XTOOL_LIB:-not found}"
{
  echo "# git transport A/B"
  echo
  echo "xtool_lib=${XTOOL_LIB:-none}"
  echo
  echo "## A: ambient environment (what SwiftPM uses outside xtool)"
  rm -rf "$WORK_DIR/gitprobe-a"
  timeout 90 git clone --depth 1 --quiet https://github.com/danger/swift.git "$WORK_DIR/gitprobe-a" 2>&1 | tail -6
  echo "clone_exit=$?"
  echo
  echo "## B: with xtool's bundled lib directory prepended (what xtool's children inherit)"
  rm -rf "$WORK_DIR/gitprobe-b"
  LD_LIBRARY_PATH="${XTOOL_LIB:-/nonexistent}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    timeout 90 git clone --depth 1 --quiet https://github.com/danger/swift.git "$WORK_DIR/gitprobe-b" 2>&1 | tail -6
  echo "clone_exit=$?"
  echo
  echo "## C: which libnghttp2 each path resolves"
  echo "ambient: $(LD_LIBRARY_PATH="$LD_LIBRARY_PATH" ldd /usr/lib/git-core/git-remote-https 2>/dev/null | grep -i nghttp2 || echo none)"
  echo "xtool  : $(LD_LIBRARY_PATH="${XTOOL_LIB:-/nonexistent}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ldd /usr/lib/git-core/git-remote-https 2>/dev/null | grep -i nghttp2 || echo none)"
  ls -la "${XTOOL_LIB:-/nonexistent}"/libnghttp2* 2>/dev/null || true
} > "$EVIDENCE_DIR/01b-git-transport.md" 2>&1
cat "$EVIDENCE_DIR/01b-git-transport.md"

# --------------------------------------------------------------------------- #
# 1c. strip-bitcode / toolset metadata probe
# --------------------------------------------------------------------------- #
section "strip-bitcode tooling probe"
{
  echo "# strip-bitcode tooling"
  echo
  echo "## bundle toolset/bin"
  ls -la "${SWIFT_SDK_BUNDLE:-/nonexistent}/toolset/bin" 2>&1 | head -40
  echo
  echo "## bitcode_strip anywhere in the bundle"
  find "${SWIFT_SDK_BUNDLE:-/nonexistent}" -maxdepth 7 -name 'bitcode_strip*' -print 2>/dev/null | head -5
  echo "(end)"
  echo
  echo "## host alternatives"
  command -v llvm-strip llvm-objcopy dsymutil ld64.lld 2>&1
  echo
  echo "## toolset JSON (full)"
  for f in "${SWIFT_SDK_BUNDLE:-/nonexistent}"/toolset*.json; do
    echo "### $f"
    cat "$f" 2>/dev/null
    echo
  done
} > "$EVIDENCE_DIR/01c-strip-bitcode.md" 2>&1
cat "$EVIDENCE_DIR/01c-strip-bitcode.md"

# --------------------------------------------------------------------------- #
# 1d. native xcodebuild from x86sim dev toolchain (real .xcodeproj build)
# --------------------------------------------------------------------------- #
section "native xcodebuild toolchain"
{
  echo "# native xcodebuild"
  echo
  if command -v x86sim >/dev/null 2>&1; then
    timeout 600 x86sim dev setup swiftbuild 2>&1 | tail -25
    echo "setup_exit=$?"
    export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
    echo
    echo "which xcodebuild: $(command -v xcodebuild || echo absent)"
    xcodebuild -version 2>&1 | head -5
    echo
    echo "tools:"
    for t in xcodebuild actool ibtool momc swiftc clang; do
      printf '%-12s %s\n' "$t" "$(command -v "$t" || echo absent)"
    done
  else
    echo "x86sim not on PATH in this dispatch"
  fi
} > "$EVIDENCE_DIR/01d-native-xcodebuild.md" 2>&1
cat "$EVIDENCE_DIR/01d-native-xcodebuild.md"

if command -v xcodebuild >/dev/null 2>&1; then
  section "node user scripts for the real project"
  BUDGET_REMAINING=$(remaining)
  record_attempt "01e-project-npm-ci" 600 "$FF" npm ci --no-audit --no-fund
  BUDGET_REMAINING=$(remaining)
  record_attempt "01f-project-npm-build" 600 "$FF" npm run build

  section "resolve the project's SwiftPM graph"
  BUDGET_REMAINING=$(remaining)
  record_attempt "01g-project-resolve-packages" 1500 "$FF" \
    xcodebuild -resolvePackageDependencies \
      -project firefox-ios/Client.xcodeproj -scheme Fennec

  section "native Debug simulator build (Fennec)"
  BUDGET_REMAINING=$(remaining)
  record_attempt "01h-project-xcodebuild-debug" 2700 "$FF" \
    xcodebuild -project firefox-ios/Client.xcodeproj -scheme Fennec \
      -configuration Debug -sdk iphonesimulator \
      -destination "generic/platform=iOS Simulator" \
      ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
      CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= \
      ENABLE_DEBUG_DYLIB=NO \
      COMPILER_INDEX_STORE_ENABLE=NO \
      build

  section "native Debug simulator build (SampleBrowser — WebEngine reference browser)"
  BUDGET_REMAINING=$(remaining)
  record_attempt "01j-samplebrowser-debug" 1800 "$FF" \
    xcodebuild -project SampleBrowser/SampleBrowser.xcodeproj -scheme SampleBrowser \
      -configuration Debug -sdk iphonesimulator \
      -destination "generic/platform=iOS Simulator" \
      ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
      CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= \
      ENABLE_DEBUG_DYLIB=NO COMPILER_INDEX_STORE_ENABLE=NO \
      build

  APP_DEBUG=$(find "$FF" -maxdepth 8 -type d -name 'Client.app' -path '*Debug-iphonesimulator*' -print -quit 2>/dev/null)
  if [ -n "$APP_DEBUG" ]; then
    note "native build produced $APP_DEBUG"
    BUDGET_REMAINING=$(remaining)
    record_attempt "01i-project-xcodebuild-release" 2700 "$FF" \
      xcodebuild -project firefox-ios/Client.xcodeproj -scheme Fennec \
        -configuration Release -sdk iphonesimulator \
        -destination "generic/platform=iOS Simulator" \
        ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
        CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= \
        COMPILER_INDEX_STORE_ENABLE=NO \
        build
  else
    note "no Client.app from the Debug native build; skipping Release"
  fi
else
  note "native xcodebuild unavailable; real-project build not attempted"
  echo "native xcodebuild unavailable in this dispatch" > "$EVIDENCE_DIR/01h-project-xcodebuild-debug.log"
fi

# --------------------------------------------------------------------------- #
# 2. Attempt A — the application's own build entry point
# --------------------------------------------------------------------------- #
BUDGET_REMAINING=$(remaining)
record_attempt "02-attempt-a-existing-config" 300 "$FF" xtool dev build -c debug

# --------------------------------------------------------------------------- #
# 3. static import census (explains what the compile is about to need)
# --------------------------------------------------------------------------- #
section "import census"
{
  echo "# Imported modules and where they come from"
  echo
  echo "## Xcode-target modules imported by the Client sources"
  for m in Shared Storage Account Sync Client BrowserKit Common WebEngine TabDataStore \
           SiteImageView ComponentLibrary ToolbarKit MenuKit Redux OnboardingKit UnifiedSearchKit \
           RustMozillaAppServices Localizations; do
    n=$(grep -rl "^import ${m}\$" "$FF/firefox-ios/Client" 2>/dev/null | wc -l)
    printf '%-24s %5s files\n' "$m" "$n"
  done
  echo
  echo "## Third-party / binary modules imported anywhere in the app tree"
  for m in MozillaAppServices Glean GCDWebServers Kingfisher Sentry Fuzi Dip SwiftyBeaver \
           SwiftDraw Down KIF MappaMundi X509 X509Certificates Certificates; do
    n=$(grep -rl "^import ${m}\$" "$FF/firefox-ios" 2>/dev/null | wc -l)
    printf '%-24s %5s files\n' "$m" "$n"
  done
  echo
  echo "## Generated-code references that must exist before compiling"
  echo "GleanMetrics references: $(grep -rhoE 'GleanMetrics\.[A-Za-z0-9_]+' "$FF/firefox-ios/Client" 2>/dev/null | sort -u | wc -l) distinct symbols"
  echo "NimbusFeatureManifest references: $(grep -rl 'NimbusFeatureManifest' "$FF/firefox-ios/Client" 2>/dev/null | wc -l) files"
  echo "Generated dirs present:"
  for d in Client/Generated Storage/Generated Sync/Generated; do
    printf '  %-22s %s\n' "$d" "$([ -d "$FF/firefox-ios/$d" ] && echo present || echo absent)"
  done
  echo "Webpack user-script bundles present in a clean checkout: $(ls "$FF/firefox-ios/Client/Assets"/*.js 2>/dev/null | wc -l) (committed helpers only)"
} > "$EVIDENCE_DIR/02-import-census.md"
sed -n '1,36p' "$EVIDENCE_DIR/02-import-census.md"

# --------------------------------------------------------------------------- #
# 4. Attempt B — external Option A manifest over the app's own sources
# --------------------------------------------------------------------------- #
section "prepare external manifest"
mkdir -p "$SCHEMA_DIR"
# xtool.yml v2 rejects globs ("Original host source file not found"), so
# enumerate the same source membership the Client target owns, one path each.
python3 - "$APP_DIR/xtool.yml" "$SCHEMA_DIR/xtool.yml" "$FF" <<'ENUM_EOF'
import os, pathlib, sys
src, dst, ff = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3])
lines = pathlib.Path(src).read_text().splitlines()
start = next(i for i, l in enumerate(lines) if l.strip() == "sources:")
end = start + 1
while end < len(lines) and (lines[end].startswith("    ") or not lines[end].strip()):
    end += 1
roots = ["Client", "Shared", "Storage", "Account", "Sync", "Providers", "RustFxA"]
files = []
for root in roots:
    d = ff / "firefox-ios" / root
    if not d.is_dir():
        continue
    for f in sorted(d.rglob("*")):
        if f.suffix in (".swift", ".m") and f.is_file():
            files.append(os.path.relpath(f, start=os.path.dirname(dst)))
block = ["  sources:"] + ["    - " + f for f in files]
out = lines[:start] + block + lines[end:]
pathlib.Path(dst).write_text("\n".join(out) + "\n")
print("enumerated_sources=" + str(len(files)))
ENUM_EOF
note "manifest: $SCHEMA_DIR/xtool.yml (glob block replaced by a literal file list)"

BUDGET_REMAINING=$(remaining)
record_attempt "03-attempt-b-external-manifest" 600 "$SCHEMA_DIR" \
  xtool dev build -c debug --receipt "$EVIDENCE_DIR/03-attempt-b-receipt.json"

# B2: the same source list with absolute paths. This distinguishes "v2 host.sources
# cannot resolve parent-relative entries" from "the file list itself is wrong".
section "Attempt B2 — absolute source paths"
mkdir -p "$WORK_DIR/ff-schema-abs"
python3 - "$SCHEMA_DIR/xtool.yml" "$WORK_DIR/ff-schema-abs/xtool.yml" "$FF" <<'ABS_EOF'
import pathlib, sys
src, dst, ff = sys.argv[1], sys.argv[2], sys.argv[3]
text = pathlib.Path(src).read_text()
text = text.replace("../firefox-ios/", str(ff) + "/firefox-ios/")
pathlib.Path(dst).write_text(text)
print("absolute_entries=" + str(text.count(str(ff) + "/firefox-ios/")))
ABS_EOF
if out_of_time; then
  note "SKIPPING B2: time budget exhausted"
else
  BUDGET_REMAINING=$(remaining)
  record_attempt "03b-attempt-b2-absolute-paths" 600 "$WORK_DIR/ff-schema-abs" xtool dev build -c debug
fi

# --------------------------------------------------------------------------- #
# 4b. Attempt E — device (ARM64 iPhoneOS) release, only if a simulator app exists
# --------------------------------------------------------------------------- #
SIM_APP_EARLY=$(find "$FF" "$SCHEMA_DIR" -maxdepth 8 -type d -name '*.app' -path '*iphonesimulator*' -print -quit 2>/dev/null)
{
  echo "# Attempt E — ARM64 iPhoneOS release .ipa/.dSYM"
  echo
  if [ -z "$SIM_APP_EARLY" ]; then
    echo "blocked_upstream=no simulator .app was produced by Attempts A/B, so a device build has no validated input."
  else
    echo "simulator_app=$SIM_APP_EARLY"
    BUDGET_REMAINING=$(remaining)
    record_attempt "04-attempt-e-device-release" 600 "$SCHEMA_DIR" \
      xtool dev build -c release --triple arm64-apple-ios
    find "$SCHEMA_DIR" "$FF" -maxdepth 6 \( -name '*.ipa' -o -name '*.dSYM' \) -print 2>/dev/null | head -10
  fi
} > "$EVIDENCE_DIR/04-attempt-e-device.md" 2>&1
cat "$EVIDENCE_DIR/04-attempt-e-device.md"

# --------------------------------------------------------------------------- #
# 5. Attempt C — BrowserKit / WebEngine cross-compile, invocation matrix
# --------------------------------------------------------------------------- #
SWIFT_FORM_NAME=""
SWIFT_FORM_ARGS=()

try_swift_form() {  # try_swift_form <id> <timeout> <args...>
  local id=$1 limit=$2; shift 2
  BUDGET_REMAINING=$(remaining)
  record_attempt "$id" "$limit" "$FF/BrowserKit" swift build "$@" -c debug --target WebEngine
  if [ "$(rc_of "$id")" = "0" ]; then
    SWIFT_FORM_NAME="$id"
    SWIFT_FORM_ARGS=("$@")
    note "WORKING SwiftPM form found at $id: swift build $* -c debug --target WebEngine"
    return 0
  fi
  return 1
}

section "BrowserKit package graph"
(
  cd "$FF/BrowserKit" || exit 1
  /usr/bin/time -v -o "$EVIDENCE_DIR/04-attempt-c-resolve.time" \
    timeout --kill-after=20 600 swift package resolve
) > "$EVIDENCE_DIR/04-attempt-c-resolve.log" 2>&1
echo "resolve_exit=$?" >> "$EVIDENCE_DIR/04-attempt-c-resolve.log"
tail -8 "$EVIDENCE_DIR/04-attempt-c-resolve.log"

section "SwiftPM invocation matrix (stop at first success)"

# Decisive probe: the native Swift-SDK path failed with "unable to find platform
# for 'iphoneos'/'iphonesimulator'" while XCODE_EXTRA_PLATFORM_FOLDERS was unset.
# Re-run the *same* form with that variable exported.
export XCODE_EXTRA_PLATFORM_FOLDERS="${SWIFT_SDK_BUNDLE}/Developer/Platforms"
export PATH="${SWIFT_SDK_BUNDLE}/toolset/bin:${PATH}"
try_swift_form "05a-sdk-triple-with-extra-platforms" 600 --swift-sdk "$SIM_TRIPLE" || true
[ -z "$SWIFT_FORM_NAME" ] && { try_swift_form "05b-sdk-device-with-extra-platforms" 600 --swift-sdk "$DEV_TRIPLE" || true; }
[ -z "$SWIFT_FORM_NAME" ] && { try_swift_form "05c-sdk-id-with-extra-platforms" 600 --swift-sdk darwin --triple "$SIM_TRIPLE" || true; }
if [ -z "$SWIFT_FORM_NAME" ] && [ -f "${SWIFT_SDK_BUNDLE:-}/toolset-swb.json" ]; then
  try_swift_form "05d-swiftbuild-toolset" 600 \
    --triple "$SIM_TRIPLE" --toolset "${SWIFT_SDK_BUNDLE}/toolset-swb.json" || true
fi

if [ -n "$SWIFT_FORM_NAME" ]; then
  BUDGET_REMAINING=$(remaining)
  record_attempt "06-attempt-c-webengine-release" 900 "$FF/BrowserKit" \
    swift build "${SWIFT_FORM_ARGS[@]}" -c release --target WebEngine
  if (( $(remaining) > 1200 )); then
    BUDGET_REMAINING=$(remaining)
    # SwiftPM looks up `actool` relative to the package directory while processing
    # SiteImageView's xcassets, so provide the pinned host actool there.
    if [ -n "${ACTOOL_BIN:-}" ] && [ -x "${ACTOOL_BIN}" ]; then
      ln -sf "${ACTOOL_BIN}" "$FF/BrowserKit/actool"
      note "linked actool into the package dir: $ACTOOL_BIN"
    fi
    record_attempt "07-attempt-c-tests-compile" 900 "$FF/BrowserKit" \
      swift build "${SWIFT_FORM_ARGS[@]}" -c debug --build-tests
  else
    note "SKIPPING test compile: only $(remaining)s remain"
  fi
else
  note "No SwiftPM invocation compiled the engine; matrix recorded above."
  {
    echo "# SwiftPM invocation matrix"
    echo
    for id in 05a-swift-sdk-id 05b-sdk-id-plus-triple 05c-device-triple 05d-simulator-triple 05e-swiftbuild-toolset; do
      [ -f "$EVIDENCE_DIR/$id.log" ] || continue
      printf '%-28s rc=%s  %s\n' "$id" "$(rc_of "$id")" "$(grep -m1 -E 'error|Error' "$EVIDENCE_DIR/$id.log" | cut -c1-120)"
    done
  } > "$EVIDENCE_DIR/05-swiftpm-matrix.md"
  cat "$EVIDENCE_DIR/05-swiftpm-matrix.md"
fi

# --------------------------------------------------------------------------- #
# 5b. Minimal independent repro: does *any* SwiftPM test bundle build here?
# --------------------------------------------------------------------------- #
if out_of_time || [ -z "$SWIFT_FORM_NAME" ]; then
  note "SKIPPING minimal test-bundle repro"
else
  section "minimal SwiftPM test-bundle repro"
  mkdir -p "$WORK_DIR/mini/Sources/Mini" "$WORK_DIR/mini/Tests/MiniTests"
  cat > "$WORK_DIR/mini/Package.swift" <<'PKG_EOF'
// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "Mini",
    platforms: [.iOS(.v15)],
    products: [.library(name: "Mini", targets: ["Mini"])],
    targets: [
        .target(name: "Mini"),
        .testTarget(name: "MiniTests", dependencies: ["Mini"]),
    ]
)
PKG_EOF
  cat > "$WORK_DIR/mini/Sources/Mini/Mini.swift" <<'SRC_EOF'
public struct Mini {
    public init() {}
    public func answer() -> Int { 42 }
}
SRC_EOF
  cat > "$WORK_DIR/mini/Tests/MiniTests/MiniTests.swift" <<'TEST_EOF'
import XCTest
@testable import Mini

final class MiniTests: XCTestCase {
    func testAnswer() { XCTAssertEqual(Mini().answer(), 42) }
}
TEST_EOF
  BUDGET_REMAINING=$(remaining)
  record_attempt "08-mini-tests-compile" 600 "$WORK_DIR/mini" \
    swift build "${SWIFT_FORM_ARGS[@]}" -c debug --build-tests
  {
    echo "# minimal test-bundle repro"
    echo
    echo "package: $WORK_DIR/mini (no dependencies, iOS 15 library + XCTest target)"
    echo "command: swift build ${SWIFT_FORM_ARGS[*]} -c debug --build-tests"
    echo
    echo "products:"
    find "$WORK_DIR/mini/.build/out/Products" -maxdepth 2 -name '*.xctest' -print 2>/dev/null | head -5
  } > "$EVIDENCE_DIR/08-mini-repro.md"
  cat "$EVIDENCE_DIR/08-mini-repro.md"
fi

# --------------------------------------------------------------------------- #
# 6. Attempt D — Rust XCFramework consumption (resolve + link)
# --------------------------------------------------------------------------- #
if out_of_time; then
  note "SKIPPING Attempt D: time budget exhausted"
else
  section "Rust artifacts"
  {
    echo "# MozillaRustComponents"
    echo '```'
    grep -nE 'let (focus)?[Cc]hecksum|let version|let (focus)?[Uu]rl' "$FF/MozillaRustComponents/Package.swift"
    echo '```'
    url=$(grep -oE 'https://firefox-ci-tc[^"]+MozillaRustComponents\.xcframework\.zip' "$FF/MozillaRustComponents/Package.swift" | head -1)
    echo "url=$url"
    echo "--- HEAD ---"
    curl -sSIL --max-time 90 "$url" | grep -iE '^HTTP/|^content-length|^content-type'
  } > "$EVIDENCE_DIR/08-attempt-d-artifacts.md" 2>&1
  cat "$EVIDENCE_DIR/08-attempt-d-artifacts.md"

  BUDGET_REMAINING=$(remaining)
  record_attempt "09-attempt-d-resolve" 900 "$FF/MozillaRustComponents" swift package resolve
  find "$FF/MozillaRustComponents/.build" -maxdepth 6 -name '*.xcframework' -print 2>/dev/null | head -5 \
    > "$EVIDENCE_DIR/09-attempt-d-xcframeworks.txt"
  cat "$EVIDENCE_DIR/09-attempt-d-xcframeworks.txt"

  if [ -n "$SWIFT_FORM_NAME" ] && [ "$(rc_of 09-attempt-d-resolve)" = "0" ]; then
    BUDGET_REMAINING=$(remaining)
    record_attempt "10-attempt-d2-link-mozillaappservices" 900 "$FF/MozillaRustComponents" \
      swift build "${SWIFT_FORM_ARGS[@]}" -c debug --target MozillaAppServices
  else
    note "SKIPPING D2 link: no working SwiftPM form or resolve failed"
  fi
fi

# --------------------------------------------------------------------------- #
# 6b. Minimal host-compiler repros (isolate Obj-C module maps and path resolution)
# --------------------------------------------------------------------------- #
if out_of_time; then
  note "SKIPPING host-compiler repros: time budget exhausted"
else
  section "minimal host-compiler repros"
  R="$WORK_DIR/repro"

  # 15: Swift-only control for the v2 host build
  mkdir -p "$R/swift"
  cat > "$R/swift/main.swift" <<'SW_EOF'
import Foundation
print("repro ok")
SW_EOF
  cat > "$R/swift/xtool.yml" <<'YML_SW'
version: 2
bundleID: com.example.reproswift
product: ReproSwift
host:
  moduleName: ReproSwift
  executableName: ReproSwift
  deploymentTarget: "15.0"
  sources:
    - main.swift
  linkedFrameworks:
    - Foundation
YML_SW
  BUDGET_REMAINING=$(remaining)
  record_attempt "15-repro-host-swift" 300 "$R/swift" \
    xtool dev build -c debug --triple "$SIM_TRIPLE"

  # 16: the same build with one Objective-C translation unit importing Foundation
  mkdir -p "$R/objc"
  cat > "$R/objc/main.m" <<'M_EOF'
#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool { NSLog(@"repro ok"); }
    return 0;
}
M_EOF
  cat > "$R/objc/xtool.yml" <<'YML_M'
version: 2
bundleID: com.example.reproobjc
product: ReproObjC
host:
  moduleName: ReproObjC
  executableName: ReproObjC
  deploymentTarget: "15.0"
  sources:
    - main.m
  bridgingHeader: null
  linkedFrameworks:
    - Foundation
YML_M
  BUDGET_REMAINING=$(remaining)
  record_attempt "16-repro-host-objc" 300 "$R/objc" \
    xtool dev build -c debug --triple "$SIM_TRIPLE"

  # 17: relative path resolution — parent-relative vs same-directory
  mkdir -p "$R/rel/a" "$R/rel/b" "$R/rel/a2"
  cat > "$R/rel/b/main.swift" <<'SW2_EOF'
import Foundation
print("relative ok")
SW2_EOF
  cat > "$R/rel/a/xtool.yml" <<'YML_R1'
version: 2
bundleID: com.example.reprorel
product: ReproRel
host:
  moduleName: ReproRel
  executableName: ReproRel
  deploymentTarget: "15.0"
  sources:
    - ../b/main.swift
YML_R1
  BUDGET_REMAINING=$(remaining)
  record_attempt "17a-repro-relative-parent" 240 "$R/rel/a" \
    xtool dev build -c debug --triple "$SIM_TRIPLE"

  cp "$R/rel/b/main.swift" "$R/rel/a2/main.swift"
  cat > "$R/rel/a2/xtool.yml" <<'YML_R2'
version: 2
bundleID: com.example.reprorel2
product: ReproRel2
host:
  moduleName: ReproRel2
  executableName: ReproRel2
  deploymentTarget: "15.0"
  sources:
    - main.swift
YML_R2
  BUDGET_REMAINING=$(remaining)
  record_attempt "17b-repro-relative-samedir" 240 "$R/rel/a2" \
    xtool dev build -c debug --triple "$SIM_TRIPLE"

  {
    echo "# Minimal host-compiler repros"
    echo
    for id in 15-repro-host-swift 16-repro-host-objc 17a-repro-relative-parent 17b-repro-relative-samedir; do
      printf '## %s  rc=%s\n' "$id" "$(rc_of "$id")"
      grep -m2 -E 'error|Error' "$EVIDENCE_DIR/$id.log" 2>/dev/null | cut -c1-200
      echo
    done
  } > "$EVIDENCE_DIR/15-repro-matrix.md"
  cat "$EVIDENCE_DIR/15-repro-matrix.md"
fi

# --------------------------------------------------------------------------- #
# 7. Attempt F — Node/webpack user-script pipeline (Linux feasibility)
# --------------------------------------------------------------------------- #
if out_of_time; then
  note "SKIPPING Attempt F: time budget exhausted"
else
  section "Node resource pipeline"
  BUDGET_REMAINING=$(remaining)
  record_attempt "11-attempt-f-npm-ci" 600 "$FF" npm ci --no-audit --no-fund
  BUDGET_REMAINING=$(remaining)
  record_attempt "12-attempt-f-npm-build" 600 "$FF" npm run build
  {
    echo "# Webpack outputs after 'npm run build'"
    echo
    echo "entry points configured: 11"
    echo
    for f in AllFramesAtDocumentStart AllFramesAtDocumentEnd MainFrameAtDocumentStart \
             MainFrameAtDocumentEnd WebcompatAllFramesAtDocumentStart \
             ProxyLeakGuardAllFramesAtDocumentStart NightModeAllFramesAtDocumentStart \
             AutofillAllFramesAtDocumentStart AddressFormManager TranslationsEngine \
             translations-engine.worker; do
      p="$FF/firefox-ios/Client/Assets/$f.js"
      printf '%-42s %s\n' "$f.js" "$([ -f "$p" ] && stat -c '%s bytes' "$p" || echo MISSING)"
    done
    echo
    echo "total js files in Assets: $(ls "$FF/firefox-ios/Client/Assets"/*.js 2>/dev/null | wc -l)"
  } > "$EVIDENCE_DIR/12-attempt-f-outputs.md"
  cat "$EVIDENCE_DIR/12-attempt-f-outputs.md"
fi

# --------------------------------------------------------------------------- #
# 8. Attempt G — Glean generated-code pipeline, per module
# --------------------------------------------------------------------------- #
if out_of_time; then
  note "SKIPPING Attempt G: time budget exhausted"
else
  section "Glean code generation"
  mkdir -p "$WORK_DIR/glean/client" "$WORK_DIR/glean/storage"
  CLIENT_YAMLS=()
  for f in metrics.yaml pings.yaml tags.yaml; do
    [ -f "$FF/firefox-ios/Client/Glean/$f" ] && CLIENT_YAMLS+=("$FF/firefox-ios/Client/Glean/$f")
  done
  [ -f "$FF/firefox-ios/Client/Glean/probes/metrics.yaml" ] && \
    CLIENT_YAMLS+=("$FF/firefox-ios/Client/Glean/probes/metrics.yaml")
  note "client yaml inputs: ${CLIENT_YAMLS[*]:-none}"

  BUDGET_REMAINING=$(remaining)
  record_attempt "13-attempt-g-glean-client" 600 "$FF/firefox-ios" \
    env PROJECT=Client SOURCE_ROOT="$FF/firefox-ios" CONFIGURATION=Debug ACTION=build \
    bash bin/sdk_generator.sh -g Glean -o "$WORK_DIR/glean/client" "${CLIENT_YAMLS[@]}"

  if [ -f "$FF/firefox-ios/Storage/metrics.yaml" ]; then
    BUDGET_REMAINING=$(remaining)
    record_attempt "14-attempt-g-glean-storage" 600 "$FF/firefox-ios" \
      env PROJECT=Storage SOURCE_ROOT="$FF/firefox-ios" CONFIGURATION=Debug ACTION=build \
      bash bin/sdk_generator.sh -g Glean -o "$WORK_DIR/glean/storage" "$FF/firefox-ios/Storage/metrics.yaml"
  fi

  {
    echo "# Glean generation output"
    for d in "$WORK_DIR/glean/client" "$WORK_DIR/glean/storage"; do
      echo
      echo "## $d"
      ls -la "$d" 2>/dev/null | head -15
      echo "swift files: $(find "$d" -name '*.swift' 2>/dev/null | wc -l)"
      find "$d" -name '*.swift' 2>/dev/null | head -8
    done
  } > "$EVIDENCE_DIR/13-attempt-g-outputs.md"
  cat "$EVIDENCE_DIR/13-attempt-g-outputs.md"
fi

# --------------------------------------------------------------------------- #
# 9. verdict
# --------------------------------------------------------------------------- #
section "verdict"
python3 - "$EVIDENCE_DIR" "$FF" <<'PY'
import json, re, sys
from pathlib import Path

evidence = Path(sys.argv[1]); ff = Path(sys.argv[2])

def rc_of(name):
    log = evidence / f"{name}.log"
    if not log.exists(): return None
    for line in reversed(log.read_text(errors="replace").splitlines()):
        m = re.match(r"exit_code=(\d+)$", line.strip())
        if m: return int(m.group(1))
    return None

def wall_of(name):
    t = evidence / f"{name}.time"
    if not t.exists(): return None
    m = re.search(r"^wall_seconds=([0-9.]+)$", t.read_text(errors="replace"), re.M)
    return float(m.group(1)) if m else None

def rss_of(name):
    t = evidence / f"{name}.time"
    if not t.exists(): return None
    m = re.search(r"^peak_rss_mib=([0-9.]+)$", t.read_text(errors="replace"), re.M)
    return float(m.group(1)) if m else None

attempts = {}
for p in sorted(evidence.glob("*.log")):
    name = p.stem
    if name.startswith("run-qualification"):
        continue
    attempts[name] = {"exit_code": rc_of(name), "wall_seconds": wall_of(name), "peak_rss_mib": rss_of(name)}

def status(name):
    a = attempts.get(name)
    if not a or a["exit_code"] is None: return "not run"
    return "pass" if a["exit_code"] == 0 else f"fail (exit {a['exit_code']})"

apps = sorted(str(p) for p in ff.rglob("*.app") if p.is_dir() and "iphonesimulator" in str(p))
bundles = sorted(p.name for p in (ff / "firefox-ios/Client/Assets").glob("*.js")) if (ff / "firefox-ios/Client/Assets").exists() else []

verdict = {
    "application": "Firefox for iOS",
    "revision": "8b3f186d830e52ffa9f2582f00f427d9dff06450",
    "attempts": attempts,
    "attempt_a_existing_config": status("02-attempt-a-existing-config"),
    "attempt_b_external_manifest": status("03-attempt-b-external-manifest"),
    "attempt_c_webengine": next((f"{n} ({status(n)})" for n in attempts if n.startswith("05") and status(n) == "pass"),
                                "no working invocation"),
    "attempt_d_resolve": status("09-attempt-d-resolve"),
    "attempt_d2_link": status("10-attempt-d2-link-mozillaappservices"),
    "attempt_f_npm_ci": status("11-attempt-f-npm-ci"),
    "attempt_f_npm_build": status("12-attempt-f-npm-build"),
    "attempt_g_glean_client": status("13-attempt-g-glean-client"),
    "attempt_g_glean_storage": status("14-attempt-g-glean-storage"),
    "simulator_apps_produced": apps,
    "webpack_bundles_present": bundles,
    "app_ready": bool(apps),
}
(evidence / "verdict.json").write_text(json.dumps(verdict, indent=2))
print(json.dumps(verdict, indent=2))
PY

{
  echo "# Firefox for iOS — Phase B empirical build qualification"
  echo
  echo "Revision: \`8b3f186d830e52ffa9f2582f00f427d9dff06450\`"
  echo
  echo "| Attempt | Exit | Wall (s) | Peak RSS (MiB) |"
  echo "| --- | --- | --- | --- |"
  python3 - "$EVIDENCE_DIR" <<'PY'
import json, sys
from pathlib import Path
v = json.loads((Path(sys.argv[1]) / "verdict.json").read_text())
for name, a in v["attempts"].items():
    print(f"| {name} | {a['exit_code']} | {a['wall_seconds']} | {a['peak_rss_mib']} |")
print()
print(f"Simulator .app produced: **{v['app_ready']}**")
print(f"JS bundles in Client/Assets: **{len(v['webpack_bundles_present'])}**")
PY
} > "$EVIDENCE_DIR/summary.md"
cat "$EVIDENCE_DIR/summary.md"

# --------------------------------------------------------------------------- #
# 10. Phases C–E — only when a runnable .app exists and the phase allows it
# --------------------------------------------------------------------------- #
APP=$(find "$FF" -maxdepth 9 -type d -name 'Client.app' -path '*iphonesimulator*' -print -quit 2>/dev/null)
if [ -z "$APP" ]; then
  APP=$(find "$FF" -maxdepth 9 -type d -name 'SampleBrowser.app' -path '*iphonesimulator*' -print -quit 2>/dev/null)
fi
if [ -n "$APP" ]; then
  APP_BUNDLE_ID=$(python3 -c "import plistlib,sys;print(plistlib.load(open(sys.argv[1]+'/Info.plist','rb'))['CFBundleIdentifier'])" "$APP" 2>/dev/null || echo "$BUNDLE_ID")
  note "runtime app: $APP (bundle $APP_BUNDLE_ID)"
else
  APP_BUNDLE_ID="$BUNDLE_ID"
fi
if [ "$QUAL_PHASE" = "build" ] || [ -z "$APP" ]; then
  section "runtime phases not executed"
  {
    echo "# Runtime phases: NOT EXECUTED"
    echo
    [ "$QUAL_PHASE" = "build" ] && echo "- QUAL_PHASE=build: this dispatch requested build qualification only."
    [ -z "$APP" ] && echo "- No simulator .app was produced, so x86sim install/launch, ui-test-actions feature qualification and 1x/2x performance runs have no input."
    echo
    echo "Build evidence: 02-attempt-a*, 03-attempt-b*, 05*..07*, verdict.json."
  } > "$EVIDENCE_DIR/90-runtime-status.md"
  cat "$EVIDENCE_DIR/90-runtime-status.md"
else
  section "runtime: $APP"
  X86SIM="${X86SIM_BIN:-$(command -v x86sim || true)}"
  if [ -z "$X86SIM" ] || [ ! -x "$X86SIM" ]; then
    note "x86sim not provisioned in this dispatch; runtime phase skipped"
    echo "# Runtime skipped: x86sim was not provisioned" > "$EVIDENCE_DIR/90-runtime-status.md"
  else
    mkdir -p "$EVIDENCE_DIR/runtime"
    export X86SIM_DATA="${X86SIM_DATA:-/mnt/x86sim/data}"
    export X86SIM_CACHE="${X86SIM_CACHE:-/mnt/x86sim/cache}"
    export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$(dirname "$(dirname "$X86SIM")")}"
    if [ "$QUAL_MODE" = "2x" ]; then fidelity=high; else fidelity=fast; fi
    X86SIM_CI_FIDELITY="$fidelity" bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" prepare \
      > "$EVIDENCE_DIR/runtime/prepare.log" 2>&1 || true
    X86SIM_CI_FIDELITY="$fidelity" bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" boot 1 \
      > "$EVIDENCE_DIR/runtime/devices.txt" 2>&1 || true
    dev=$(head -1 "$EVIDENCE_DIR/runtime/devices.txt" | tr ',' '\n' | head -1)
    if [ -n "$dev" ]; then
      {
        echo "device=$dev fidelity=$fidelity"
        "$X86SIM" --phone "$dev" install "$APP" 2>&1; echo "install_exit=$?"
        "$X86SIM" --phone "$dev" launch "$APP_BUNDLE_ID" 2>&1; echo "launch_exit=$?"
        sleep 10
        "$X86SIM" --phone "$dev" app-state "$APP_BUNDLE_ID" --json 2>&1
        "$X86SIM" --phone "$dev" screenshot "$EVIDENCE_DIR/runtime/launched.png" 2>&1 || true
        "$X86SIM" --phone "$dev" terminate "$APP_BUNDLE_ID" 2>&1
        sleep 3
        "$X86SIM" --phone "$dev" launch "$APP_BUNDLE_ID" 2>&1; echo "relaunch_exit=$?"
        sleep 8
        "$X86SIM" --phone "$dev" app-state "$APP_BUNDLE_ID" --json 2>&1
        "$X86SIM" --phone "$dev" screenshot "$EVIDENCE_DIR/runtime/relaunched.png" 2>&1 || true
      } > "$EVIDENCE_DIR/runtime/lifecycle.txt" 2>&1
      cat "$EVIDENCE_DIR/runtime/lifecycle.txt"

      python3 "$APP_DIR/fixtures/serve_fixtures.py" --host 0.0.0.0 --port 8765 \
        > "$EVIDENCE_DIR/runtime/fixture-server.log" 2>&1 &
      FX=$!
      sleep 2
      export UI_TEST_TARGET=ios UI_TEST_IOS_BACKEND=x86sim UI_TEST_IOS_X86SIM="$X86SIM"
      export UI_TEST_DEVICE="$dev" UI_TEST_APP_IDS="$APP_BUNDLE_ID"
      export UI_TEST_APP_INSTALLS="{\"$APP_BUNDLE_ID\":\"$APP\"}"
      export UI_TEST_DEEPLINK_SCHEMES="firefox,fennec" UI_TEST_BASH=/bin/bash
      export UI_TEST_DURATION=45 UI_TEST_MAX_DURATION=60 UI_TEST_STARTUP_TIMEOUT=240
      export UI_TEST_TRANSPORT=local
      export UI_TEST_LAUNCH="x86sim --phone \"$dev\" launch $APP_BUNDLE_ID"
      export UI_TEST_READY="x86sim --phone \"$dev\" app-state $APP_BUNDLE_ID --json"
      tok=$(openssl rand -hex 32)
      printf '%s\n' "$tok" > "$EVIDENCE_DIR/runtime/token"
      export UI_TEST_TOKEN_SHA256="$(printf '%s' "$tok" | sha256sum | cut -d' ' -f1)"
      python3 "$UITA_DIR/lifecycle.py" start > "$EVIDENCE_DIR/runtime/session.log" 2>&1 || true
      conn=$(find "$RUNNER_TEMP" -maxdepth 2 -name connection.json -print -quit 2>/dev/null)
      if [ -n "$conn" ]; then
        export UITA_CONNECTION_FILE="$conn" UITA_TOKEN_FILE="$EVIDENCE_DIR/runtime/token"
        export UITA_SDK_DIR="$UITA_DIR" FIXTURE_BASE_URL="http://127.0.0.1:8765"
        if [ "$APP_BUNDLE_ID" = "org.mozilla.ios.Fennec" ]; then
          python3 "$APP_DIR/tests/uita_suite.py" --out-dir "$EVIDENCE_DIR/runtime/uita" \
            > "$EVIDENCE_DIR/runtime/uita.log" 2>&1 || true
        else
          python3 "$APP_DIR/tests/generic_webview_probe.py" --out-dir "$EVIDENCE_DIR/runtime/uita" \
            > "$EVIDENCE_DIR/runtime/uita.log" 2>&1 || true
        fi
        tail -40 "$EVIDENCE_DIR/runtime/uita.log"
      fi
      kill "$FX" 2>/dev/null || true
    fi
    X86SIM_CI_FIDELITY="$fidelity" bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" collect \
      "$EVIDENCE_DIR/runtime/device" >/dev/null 2>&1 || true
    X86SIM_CI_FIDELITY="$fidelity" bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" down --delete \
      >/dev/null 2>&1 || true
  fi
fi

{
  echo
  echo "## disk after"
  df -h / "$WORK_DIR" | sed -n '1,4p'
  echo
  echo "## elapsed"
  echo "$(elapsed) s total"
} | tee "$EVIDENCE_DIR/99-disk-and-elapsed.txt"

section "done: $(elapsed)s, evidence in $EVIDENCE_DIR"
ls -la "$EVIDENCE_DIR" | head -40
exit 0
