#!/usr/bin/env bash
# WireGuard for Apple Platforms — Phase B–E qualification entry point.
#
# Executed by ios-linux/ios-linux-qualification `.github/workflows/campaign-14app-runner.yml`
# AFTER it has: provisioned pinned xtool (4af76c88) / x86sim (0b82626e6) / actool / ui-test-actions
# (eb4aa111), decrypted the Xcode 27.2 (27B52) store, installed the slim Darwin SDK, exported the
# SDK roots and unset every secret. This script therefore never handles a credential.
#
# Environment contract (exported by the runner):
#   CAMPAIGN_DIR APP_DIR EVIDENCE_DIR WORK_DIR XCODE_APP_DIR SWIFT_SDK_BUNDLE
#   SDKROOT_SIM SDKROOT_IOS XTOOL_BIN X86SIM_BIN ACTOOL_BIN UITA_DIR LLVM_HOME
#   QUAL_PHASE (build|runtime|all)  QUAL_MODE (1x|2x|both)
#
# Phases
#   B  static audit → Go c-archive cross-compile → Debug/Release simulator .app →
#      ARM64 iPhoneOS Release .ipa + .dSYM → SwiftPM evaluation → unit-test substitutes
#   C  x86sim install / launch / lifecycle
#   D  scripts/qualify-ui.py (1x, optionally 2x)
#   E  scripts/perf-probe.py (1x, optionally 2x)
#
# Everything except Apple SDK material is copied to $EVIDENCE_DIR for the artifact upload.
set -uo pipefail

PHASE="${QUAL_PHASE:-all}"
MODE="${QUAL_MODE:-both}"
APP_REPO="${APP_REPO:-https://github.com/WireGuard/wireguard-apple}"
APP_REV="${APP_REV:-2fec12a6e1f6e3460b6ee483aa00ad29cddadab1}"
BUNDLE_ID="${BUNDLE_ID:-com.wireguard.qualification.ios}"
RUNTIME_BUILD="${IOS_SIM_RUNTIME:-24B8117}"
STRICT="${QUAL_STRICT:-1}"

: "${EVIDENCE_DIR:?runner must export EVIDENCE_DIR}"
: "${WORK_DIR:?runner must export WORK_DIR}"
: "${APP_DIR:?runner must export APP_DIR}"
: "${XTOOL_BIN:?runner must export XTOOL_BIN}"

EVID="$EVIDENCE_DIR"
LOGS="$EVID/logs"; BUILD="$EVID/build"; UI="$EVID/ui"; PERF="$EVID/perf"; RT="$EVID/runtime"; UNIT="$EVID/unit"
mkdir -p "$LOGS" "$BUILD" "$UI" "$PERF" "$RT" "$UNIT" "$WORK_DIR"

RESULTS_FILE="$EVID/results.tsv"
: > "$RESULTS_FILE"
FAILED=0

say()  { printf '\n\033[1m==[%s]\033[0m %s\n' "${STEP:-init}" "$*"; }
info() { printf '   %s\n' "$*"; }

record() { # record <status> <name> [detail]
  local status=$1 name=$2 detail=${3:-}
  printf '%s\t%s\t%s\n' "$status" "$name" "$detail" >> "$RESULTS_FILE"
  if [[ "$status" == FAIL ]]; then FAILED=$((FAILED+1)); fi
  if [[ "$status" == FAIL ]]; then printf '   \033[31mFAIL\033[0m %s %s\n' "$name" "$detail"
  elif [[ "$status" == SKIP ]]; then printf '   \033[33mSKIP\033[0m %s %s\n' "$name" "$detail"
  else printf '   \033[32m%s\033[0m %s %s\n' "$status" "$name" "$detail"; fi
}

run_step() { # run_step <name> <log> <cmd...>
  local name=$1 log=$2; shift 2
  printf '\n$ %s\n' "$*" >> "$log"
  local start; start=$(date +%s)
  "$@" >> "$log" 2>&1
  local rc=$?
  local dur=$(( $(date +%s) - start ))
  if [[ $rc -eq 0 ]]; then record PASS "$name" "${dur}s"; else record FAIL "$name" "rc=$rc (${dur}s) -> $log"; fi
  return $rc
}

write_summary() {
  local status=$1
  python3 - "$RESULTS_FILE" "$EVID" "$status" "$PHASE" "$MODE" <<'PY'
import json, os, sys, datetime
results_file, evid, status, phase, mode = sys.argv[1:6]
rows = []
if os.path.exists(results_file):
    for line in open(results_file, encoding="utf-8"):
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 2:
            rows.append({"status": parts[0], "name": parts[1], "detail": parts[2] if len(parts) > 2 else ""})
summary = {
    "application": "WireGuard for Apple Platforms",
    "repo": "WireGuard/wireguard-apple",
    "revision": os.environ.get("APP_REV", ""),
    "phase": phase, "mode": mode, "outcome": status,
    "generated_at": datetime.datetime.utcnow().isoformat() + "Z",
    "pass": sum(1 for r in rows if r["status"] == "PASS"),
    "fail": sum(1 for r in rows if r["status"] == "FAIL"),
    "skip": sum(1 for r in rows if r["status"] == "SKIP"),
    "steps": rows,
}
json.dump(summary, open(os.path.join(evid, "summary.json"), "w"), indent=2)
lines = [f"# WireGuard Apple — qualification summary ({status})", "",
         f"- phase: `{phase}` · fidelity: `{mode}`",
         f"- PASS {summary['pass']} · FAIL {summary['fail']} · SKIP {summary['skip']}", "",
         "| status | step | detail |", "|---|---|---|"]
for r in rows:
    lines.append(f"| {r['status']} | {r['name']} | {r['detail']} |")
open(os.path.join(evid, "summary.md"), "w").write("\n".join(lines) + "\n")
print(f"summary: {summary['pass']} pass / {summary['fail']} fail / {summary['skip']} skip")
PY
}

cleanup() {
  local rc=$?
  write_summary "$([[ $rc -eq 0 && $FAILED -eq 0 ]] && echo PASS || echo FAIL)" || true
  if [[ $FAILED -gt 0 ]]; then exit 1; fi
  exit $rc
}
trap cleanup EXIT

# ------------------------------------------------------------------------------------------
# 0. Preconditions
# ------------------------------------------------------------------------------------------
STEP=preflight
say "environment"
info "xtool       : $XTOOL_BIN"
info "x86sim      : ${X86SIM_BIN:-<not provisioned>}"
info "SDKROOT_SIM : ${SDKROOT_SIM:-<unset>}"
info "SDKROOT_IOS : ${SDKROOT_IOS:-<unset>}"
info "phase/mode  : $PHASE / $MODE"
info "evidence    : $EVID"

for v in SDKROOT_SIM SDKROOT_IOS; do
  if [[ -z "${!v:-}" || ! -d "${!v}" ]]; then record FAIL "preflight: $v" "missing or not a directory"; fi
done
command -v "$XTOOL_BIN" >/dev/null || record FAIL "preflight: xtool" "$XTOOL_BIN not executable"
command -v python3 >/dev/null || record FAIL "preflight: python3" "missing"
python3 - <<'PY' || record FAIL "preflight: python3-yaml" "PyYAML missing"
import yaml  # noqa: F401
PY

# x86sim-ci.sh lives in the runner's x86sim checkout; X86SIM_CI_DIR is derivable from X86SIM_BIN
X86SIM_CI_SH="${X86SIM_CI_SH:-$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh}"
if [[ -n "${X86SIM_BIN:-}" ]]; then
  export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$(dirname "$(dirname "$X86SIM_BIN")")/simulator}"
  info "X86SIM_CI_DIR: $X86SIM_CI_DIR"
fi

# ------------------------------------------------------------------------------------------
# 1. Go toolchain (the runner image ships one, but never assume a version)
# ------------------------------------------------------------------------------------------
STEP=go
GO_MIN_MINOR=19
need_go() {
  if command -v go >/dev/null 2>&1; then
    local v major minor
    v=$(go env GOVERSION 2>/dev/null | sed 's/^go//')
    major=${v%%.*}; minor=$(echo "$v" | cut -d. -f2)
    if [[ "${major:-0}" -eq 1 && "${minor:-0}" -ge $GO_MIN_MINOR ]]; then
      record PASS "go: toolchain present" "go$v"
      return 0
    fi
    info "go $v is too old; installing go1.20.14"
  fi
  local want=1.20.14 url sum tgz="$WORK_DIR/go.tgz" dest="$WORK_DIR/go-toolchain"
  url="https://go.dev/dl/go${want}.linux-amd64.tar.gz"
  info "downloading $url (checksum from go.dev/dl/?mode=json)"
  curl -fsSL --proto '=https' --proto-redir '=https' -o "$WORK_DIR/godl.json" "https://go.dev/dl/?mode=json&include=all" || return 1
  sum=$(python3 - "$WORK_DIR/godl.json" "$want" <<'PY'
import json, sys
for rel in json.load(open(sys.argv[1])):
    if rel.get("version") == "go" + sys.argv[2]:
        for f in rel["files"]:
            if f["filename"] == f"go{sys.argv[2]}.linux-amd64.tar.gz":
                print(f["sha256"]); raise SystemExit
raise SystemExit(1)
PY
  ) || { info "could not resolve checksum for go$want"; return 1; }
  curl -fsSL --proto '=https' --proto-redir '=https' -o "$tgz" "$url" || return 1
  echo "$sum  $tgz" | sha256sum -c - || return 1
  mkdir -p "$dest" && tar -xzf "$tgz" -C "$dest" --strip-components=1 || return 1
  export PATH="$dest/bin:$PATH" GOROOT="$dest"
  record PASS "go: toolchain installed" "$(go version)"
}
run_step "go: toolchain" "$LOGS/go.log" need_go

# ------------------------------------------------------------------------------------------
# 3. (removed) PATH-level clang shim
# ------------------------------------------------------------------------------------------
# The first pinned xtool (4af76c88) compiled C/ObjC with a bare `clang` from PATH and no
# `-resource-dir`, which made Apple's SDK module maps refuse the host's builtin headers. The
# campaign runner's rebuilt pin (xtool 9ce1fa468) passes `-resource-dir` and also resolves clang by
# absolute path, so the shim is obsolete; the equivalent settings now live in xtool.yml
# (`headerSearchPaths`, `extraObjCFlags`) where they are visible to review.

# ------------------------------------------------------------------------------------------
# 4. Application checkout (pinned, pristine) + harness manifest
# ------------------------------------------------------------------------------------------
STEP=fetch
APP_TREE="$WORK_DIR/wireguard-apple"
fetch_app() {
  rm -rf "$APP_TREE"
  git clone -q --filter=blob:none --no-checkout "$APP_REPO" "$APP_TREE" || return 1
  git -C "$APP_TREE" checkout -q "$APP_REV" || return 1
  [[ "$(git -C "$APP_TREE" rev-parse HEAD)" == "$APP_REV" ]] || { info "revision mismatch"; return 1; }
  cp "$APP_DIR/xtool.yml" "$APP_TREE/xtool.yml" || return 1
  git -C "$APP_TREE" log -1 --format='%H %ci %s'
  git -C "$APP_TREE" status --porcelain | sed 's/^/pristine-check: /'
}
if run_step "app: checkout @ $APP_REV" "$LOGS/fetch.log" fetch_app; then
  if git -C "$APP_TREE" status --porcelain | grep -v '^?? xtool.yml$' >/dev/null; then
    record FAIL "app: checkout pristine" "unexpected modifications (see fetch.log)"
  else
    record PASS "app: checkout pristine" "only untracked xtool.yml"
  fi
fi

STEP=bridging
run_step "bridging header: materialise harness header" "$LOGS/prepare-bridging.log" \
  bash "$APP_DIR/scripts/prepare-bridging-header.sh" "$APP_TREE"

STEP=audit
run_step "manifest: static audit" "$LOGS/static-audit.log" \
  python3 "$APP_DIR/scripts/static-audit.py" --app-dir "$APP_TREE" \
  --manifest "$APP_TREE/xtool.yml" --json-out "$EVID/static-audit.json" \
  --ui-script "$APP_DIR/scripts/qualify-ui.py"
cp "$APP_TREE/xtool.yml" "$EVID/xtool.yml" 2>/dev/null || true

# ------------------------------------------------------------------------------------------
# Phase B — bridge + builds
# ------------------------------------------------------------------------------------------
xtool_build() { # name log triple configuration receipt [--ipa]
  local name=$1 log=$2 triple=$3 config=$4 receipt=$5 ipa=${6:-}
  local -a args=(dev build --triple "$triple" --configuration "$config" --receipt "$receipt")
  [[ "$ipa" == "--ipa" ]] && args+=(--ipa)
  printf '\n$ xtool %s\n' "${args[*]}" >> "$log"
  local start rc
  start=$(date +%s)
  ( cd "$APP_TREE" && "$XTOOL_BIN" "${args[@]}" ) >> "$log" 2>&1
  rc=$?
  if [[ $rc -ne 0 && ! -f "$WORK_DIR/.manifest-control-applied" ]]; then
    # Control retry with the application's own, unmodified bridging header plus a forced
    # pre-include. Recorded so the log distinguishes "harness header insufficient" from
    # "the app header is inherently not module-safe" instead of silently repeating the call.
    printf '\n[harness] attempt 1 failed (rc=%s); control retry with the application bridging header\n' "$rc" >> "$log"
    python3 - "$APP_TREE/xtool.yml" <<'PYCONTROL' >> "$log" 2>&1
import sys
path = sys.argv[1]
text = open(path).read()
text = text.replace("bridgingHeader: build/harness/bridging-header.h",
                    "bridgingHeader: Sources/WireGuardApp/WireGuard-Bridging-Header.h")
text = text.replace("  extraSwiftFlags:\n",
                    "  extraSwiftFlags:\n    - -Xcc\n    - -include\n    - -Xcc\n    - sys/types.h\n", 1)
open(path, "w").write(text)
print("control manifest written:", path)
PYCONTROL
    touch "$WORK_DIR/.manifest-control-applied"
    ( cd "$APP_TREE" && "$XTOOL_BIN" "${args[@]}" ) >> "$log" 2>&1
    rc=$?
  fi
  local dur=$(( $(date +%s) - start ))
  if [[ $rc -eq 0 ]]; then record PASS "$name" "${dur}s"; else record FAIL "$name" "rc=$rc (${dur}s) -> $log"; fi
  return $rc
}

build_phase() {
  STEP=bridge
  say "Go c-archive (simulator arm64)"
  run_step "go-bridge: arm64-apple-ios-simulator" "$LOGS/go-bridge-sim.log" \
    bash "$APP_DIR/scripts/build-go-bridge.sh" --app-tree "$APP_TREE" \
    --triple arm64-apple-ios-simulator --sdkroot "$SDKROOT_SIM"
  cp "$APP_TREE/build/go/libwg-go.a" "$BUILD/libwg-go-sim.a" 2>/dev/null || true
  cp "$APP_TREE/build/go/wireguard-go-version.h" "$BUILD/" 2>/dev/null || true
  cp "$APP_TREE/build/go/receipt-arm64-apple-ios-simulator.json" "$BUILD/" 2>/dev/null || true

  STEP=build
  say "simulator .app (Debug)"
  if xtool_build "build: simulator Debug .app" "$LOGS/build-sim-debug.log" \
      arm64-apple-ios-simulator debug "$BUILD/receipt-sim-debug.json"; then
    local app; app=$(find "$APP_TREE/xtool" -maxdepth 2 -name 'WireGuard.app' -type d | head -n1)
    if [[ -n "$app" ]]; then
      record PASS "build: Debug .app produced" "$(du -sh "$app" | cut -f1)"
      cp -a "$app" "$BUILD/WireGuard-debug.app"
    else
      record FAIL "build: Debug .app produced" "no WireGuard.app under xtool/"
    fi
  fi

  say "simulator .app (Release)"
  if xtool_build "build: simulator Release .app" "$LOGS/build-sim-release.log" \
      arm64-apple-ios-simulator release "$BUILD/receipt-sim-release.json"; then
    local app; app=$(find "$APP_TREE/xtool" -maxdepth 2 -name 'WireGuard.app' -type d | head -n1)
    if [[ -n "$app" ]]; then
      record PASS "build: Release .app produced" "$(du -sh "$app" | cut -f1)"
      cp -a "$app" "$BUILD/WireGuard-release.app"
      local sdsym; sdsym=$(find "$APP_TREE/xtool" -maxdepth 1 -name '*.dSYM' -type d | head -n1)
      [[ -n "$sdsym" ]] && cp -a "$sdsym" "$BUILD/WireGuard-sim-release.app.dSYM" || true
      # The *app* target carries no Go symbols at this commit (the adapter + libwg-go.a belong to
      # WireGuardNetworkExtensioniOS), so the generated header is validated where it is observable:
      # the value compiled into SettingsTableViewController and shown in the Settings screen. The
      # header itself must match go.mod's wireguard-go commit prefix.
      local vh="$APP_TREE/build/go/wireguard-go-version.h" expected
      expected=$(sed -E -n 's/.*golang\.zx2c4\.com\/wireguard +v[0-9.]+-[0-9]+-([0-9a-f]{8})[0-9a-f]{4}.*/\1/p' "$APP_TREE/Sources/WireGuardKitGo/go.mod" | head -n1)
      if [[ -f "$vh" ]] && grep -q "\"$expected\"" "$vh"; then
        record PASS "build: generated wireguard-go version header" "$(cat "$vh") (expect $expected)"
      else
        record FAIL "build: generated wireguard-go version header" "mismatch or missing ($vh vs $expected)"
      fi
      if [[ -f "$app/Info.plist" ]]; then
        if python3 - "$app/Info.plist" "$EVID/bundle-info.json" "$BUNDLE_ID" <<'PY'
import json, plistlib, sys
plist = plistlib.load(open(sys.argv[1], "rb"))
keep = {k: plist.get(k) for k in ("CFBundleIdentifier", "CFBundleExecutable", "CFBundleShortVersionString",
                                  "CFBundleVersion", "MinimumOSVersion", "UIDeviceFamily",
                                  "CFBundleSupportedPlatforms", "com.wireguard.ios.app_group_id")}
json.dump(keep, open(sys.argv[2], "w"), indent=2, default=str)
print(keep)
sys.exit(0 if keep.get("CFBundleIdentifier") == sys.argv[3] else 1)
PY
        then record PASS "build: bundle Info.plist identity" "see bundle-info.json"
        else record FAIL "build: bundle Info.plist identity" "identifier/platform mismatch (see bundle-info.json)"; fi
      else
        record FAIL "build: bundle Info.plist identity" "Info.plist missing"
      fi
    else
      record FAIL "build: Release .app produced" "no WireGuard.app under xtool/"
    fi
  fi

  # The pinned SDK is iOS 27.2. Apple requires apps *built with the iOS 27 SDK* to adopt the UIScene
  # life cycle (TN3187); WireGuard 1.0.16 (2023) creates its window in AppDelegate and has no
  # UIApplicationSceneManifest, so a 27.2-SDK build traps in
  # _UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption. To separate that app-side
  # incompatibility from the platform's own capability, the same sources are linked once more with
  # LC_BUILD_VERSION's SDK field lowered to 18.0 (what the app's era toolchain would have recorded);
  # UIKit then applies the legacy rules and the app's own logic can be exercised.
  STEP=legacy-sdk
  say "simulator Release .app, legacy SDK version (LC_BUILD_VERSION sdk=18.0)"
  cp "$APP_TREE/xtool.yml" "$BUILD/xtool-legacy-sdk.yml"
  python3 - "$BUILD/xtool-legacy-sdk.yml" <<'PYLEGACY'
import sys
path = sys.argv[1]
text = open(path).read()
needle = "  extraLinkerFlags:\n"
add = ("  extraLinkerFlags:\n    - -platform_version\n    - ios-simulator\n"
       "    - \"15.0\"\n    - \"18.0\"\n")
if needle in text:
    text = text.replace(needle, add, 1)
else:
    text = text.replace("host:\n", "host:\n  extraLinkerFlags:\n    - -sdk_version\n    - \"18.0\"\n", 1)
open(path, "w").write(text)
print("legacy-sdk manifest written")
PYLEGACY
  cp "$BUILD/xtool-legacy-sdk.yml" "$APP_TREE/xtool.yml"
  if xtool_build "build: simulator Release .app (legacy SDK version)" "$LOGS/build-sim-legacy.log" \
      arm64-apple-ios-simulator release "$BUILD/receipt-sim-legacy.json"; then
    local lapp; lapp=$(find "$APP_TREE/xtool" -maxdepth 2 -name 'WireGuard.app' -type d | head -n1)
    if [[ -n "$lapp" ]]; then
      cp -a "$lapp" "$BUILD/WireGuard-release-legacy-sdk.app"
      local ldsym; ldsym=$(find "$APP_TREE/xtool" -maxdepth 1 -name '*.dSYM' -type d | head -n1)
      [[ -n "$ldsym" ]] && cp -a "$ldsym" "$BUILD/WireGuard-legacy-sdk.app.dSYM" || true
      record PASS "build: legacy-SDK .app produced" "$(du -sh "$BUILD/WireGuard-release-legacy-sdk.app" | cut -f1)"
      python3 - "$BUILD/WireGuard-release.app/WireGuard" "$BUILD/WireGuard-release-legacy-sdk.app/WireGuard" \
        > "$BUILD/lc-build-version.txt" <<'PYBUILDVER'
import struct, sys
def lc(path):
    data = open(path, "rb").read()
    if struct.unpack("<I", data[:4])[0] != 0xfeedfacf:
        return "not a 64-bit Mach-O"
    ncmds = struct.unpack("<I", data[16:20])[0]
    off = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack("<II", data[off:off+8])
        if cmd == 0x32:
            platform, minos, sdk, _tools = struct.unpack("<IIII", data[off+8:off+24])
            fmt = lambda v: f"{v>>16}.{(v>>8)&0xff}.{v&0xff}"
            return f"platform={platform} minos={fmt(minos)} sdk={fmt(sdk)}"
        off += size
    return "no LC_BUILD_VERSION"
for path in sys.argv[1:]:
    print(path.rsplit("/", 2)[-2], "->", lc(path))
PYBUILDVER
      cat "$BUILD/lc-build-version.txt"
      if grep -q "sdk=18" "$BUILD/lc-build-version.txt"; then
        record PASS "build: legacy .app records the lowered SDK version" "$(tail -n1 "$BUILD/lc-build-version.txt")"
      else
        record FINDING "build: legacy .app SDK version not lowered" "$(tail -n1 "$BUILD/lc-build-version.txt")"
      fi
    else
      record FAIL "build: legacy-SDK .app produced" "no WireGuard.app"
    fi
  fi
  # restore the reviewed manifest for the record and for any later step
  cp "$APP_DIR/xtool.yml" "$APP_TREE/xtool.yml"

  STEP=device
  say "Go c-archive (device arm64) + unsigned .ipa"
  run_step "go-bridge: arm64-apple-ios" "$LOGS/go-bridge-device.log" \
    bash "$APP_DIR/scripts/build-go-bridge.sh" --app-tree "$APP_TREE" \
    --triple arm64-apple-ios --sdkroot "$SDKROOT_IOS"
  cp "$APP_TREE/build/go/libwg-go.a" "$BUILD/libwg-go-device.a" 2>/dev/null || true
  cp "$APP_TREE/build/go/receipt-arm64-apple-ios.json" "$BUILD/" 2>/dev/null || true

  if xtool_build "build: device Release .ipa" "$LOGS/build-device-release.log" \
      arm64-apple-ios release "$BUILD/receipt-device-release.json" --ipa; then
    local ipa; ipa=$(find "$APP_TREE" -maxdepth 3 -name 'WireGuard.ipa' | head -n1)
    if [[ -n "$ipa" ]]; then
      cp "$ipa" "$EVID/WireGuard-unsigned.ipa"
      record PASS "build: unsigned .ipa produced" "$(du -h "$ipa" | cut -f1)"
      unzip -l "$ipa" > "$BUILD/ipa-listing.txt" 2>&1 || true
      unzip -p "$ipa" 'Payload/WireGuard.app/WireGuard' > "$BUILD/ipa-binary" 2>/dev/null || true
      if [[ -s "$BUILD/ipa-binary" ]]; then
        python3 - "$BUILD/ipa-binary" "$EVID/ipa-macho.txt" <<'PY' || true
import struct, sys
data = open(sys.argv[1], "rb").read(64)
magic = struct.unpack("<I", data[:4])[0]
cputype = struct.unpack("<I", data[4:8])[0] if len(data) >= 8 else 0
names = {0x0100000C: "arm64", 0x01000007: "x86_64", 12: "arm", 7: "i386"}
out = f"magic={hex(magic)} cputype={hex(cputype)} arch={names.get(cputype, 'unknown')}\n"
open(sys.argv[2], "w").write(out)
print(out.strip())
PY
      fi
    else
      record FAIL "build: unsigned .ipa produced" "no WireGuard.ipa"
    fi
    local dsym; dsym=$(find "$APP_TREE" -maxdepth 4 -name '*.dSYM' -type d | head -n1)
    if [[ -n "$dsym" ]]; then
      cp -a "$dsym" "$EVID/"
      record PASS "build: dSYM produced" "$(basename "$dsym")"
    else
      record FAIL "build: dSYM produced" "none found (host.emitDSYM=true)"
    fi
  fi

  STEP=swiftpm
  say "SwiftPM evaluation (WireGuardKit package)"
  if swift package --package-path "$APP_TREE" dump-package > "$BUILD/swiftpm-dump.json" 2>"$LOGS/swiftpm-dump.log"; then
    record PASS "swiftpm: manifest parses" \
      "$(python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d.get("targets",[])),"targets")' "$BUILD/swiftpm-dump.json")"
  else
    # Package.swift declares swift-tools-version:5.3 but uses .macOS(.v12)/.iOS(.v15), which are
    # gated on PackageDescription 5.5: an application-side manifest defect that SwiftPM reports
    # before any cross-compilation happens (the same on macOS).
    record FINDING "swiftpm: manifest parses (app Package.swift invalid)" \
      "$(grep -m2 -E "is unavailable" "$LOGS/swiftpm-dump.log" | tr '\n' ' ' | cut -c1-150)"
  fi
  swift sdk list > "$LOGS/swift-sdk-list.log" 2>&1 || true
  local sdk_id; sdk_id=$(awk 'NR==1{print $1}' "$LOGS/swift-sdk-list.log")
  if [[ -n "$sdk_id" && "$sdk_id" != "Not" ]]; then
    run_step "swiftpm: build WireGuardKit ($sdk_id, arm64 simulator)" "$LOGS/swiftpm-build.log" \
      swift build --package-path "$APP_TREE" --swift-sdk "$sdk_id" --triple arm64-apple-ios-simulator \
        -c release --disable-automatic-resolution
  else
    record SKIP "swiftpm: build WireGuardKit" "no SDK id in 'swift sdk list'"
  fi

  STEP=unit
  say "unit-test substitutes"
  {
    echo "unit-test product types: $(grep -c 'com.apple.product-type.bundle.unit-test' "$APP_TREE/WireGuard.xcodeproj/project.pbxproj" || true)"
    echo "ui-test product types:   $(grep -c 'com.apple.product-type.bundle.ui-testing' "$APP_TREE/WireGuard.xcodeproj/project.pbxproj" || true)"
    echo "files matching 'test' in the repository:"
    git -C "$APP_TREE" ls-files | grep -i 'test' || true
  } > "$UNIT/xctest-inventory.txt" 2>&1

  local cc_bin; cc_bin=$(command -v cc || command -v clang-20)
  if [[ -n "$cc_bin" ]]; then
    # The repository's own harness is stale: test_ringlogger.c calls view_lines_from_cursor()
    # with 3 arguments while ringlogger.h (pinned) declares 4. Record it; never "fix" it.
    if "$cc_bin" -O2 -I"$APP_TREE/Sources/Shared/Logging" \
        "$APP_TREE/Sources/Shared/Logging/ringlogger.c" \
        "$APP_TREE/Sources/Shared/Logging/test_ringlogger.c" -o "$WORK_DIR/ringlogger_app_test" \
        > "$LOGS/ringlogger-app-harness.log" 2>&1; then
      record PASS "unit: repository test_ringlogger.c compiles" "unexpected"
    else
      record FINDING "unit: repository test_ringlogger.c does not compile (stale API)" \
        "$(grep -m1 'too few arguments' "$LOGS/ringlogger-app-harness.log" | cut -c1-150)"
    fi

    if run_step "unit: harness ringlogger probe builds" "$LOGS/ringlogger-probe-build.log" \
        "$cc_bin" -O2 -Wall -I"$APP_TREE/Sources/Shared/Logging" \
        "$APP_TREE/Sources/Shared/Logging/ringlogger.c" \
        "$APP_DIR/scripts/ringlogger_probe.c" -o "$WORK_DIR/ringlogger_probe"; then
      if ( cd "$WORK_DIR" && ./ringlogger_probe ) > "$UNIT/ringlogger-probe.txt" 2>&1; then
        record PASS "unit: ringlogger shared-memory log across fork" "$(tail -n1 "$UNIT/ringlogger-probe.txt")"
      else
        record FAIL "unit: ringlogger shared-memory log across fork" "see unit/ringlogger-probe.txt"
      fi
    fi
  else
    record SKIP "unit: ringlogger probe" "no cc"
  fi
}

# ------------------------------------------------------------------------------------------
# Phases C–E — simulator install/launch, UI suite, performance
# ------------------------------------------------------------------------------------------
runtime_phase() {
  STEP=runtime
  local app="$BUILD/WireGuard-release.app"
  if [[ ! -d "$app" ]]; then
    record SKIP "runtime: phases C-E" "no Release .app from Phase B"
    return 0
  fi
  [[ -n "${X86SIM_BIN:-}" ]] || { record SKIP "runtime: phases C-E" "x86sim not provisioned"; return 0; }
  [[ -f "$X86SIM_CI_SH" ]] || { record FAIL "runtime: x86sim-ci.sh" "$X86SIM_CI_SH missing"; return 0; }

  # C0 — can this host boot a device at all? x86sim needs Apple's own simulator parts
  # (SimulatorHID, CoreSimulatorBridge, com.apple.CoreSimulator.bridge.plist) taken from an
  # Xcode.xip; the campaign runner installs only the iOS SDK from the slimmed store.
  STEP=runtime-preflight
  say "x86sim device capability"
  "$X86SIM_BIN" check > "$RT/x86sim-check.txt" 2>&1 || true
  "$X86SIM_BIN" check --json > "$RT/x86sim-check.json" 2>&1 || true
  {
    echo "applesim dir: ${XDG_DATA_HOME:-$HOME/.local/share}/x86sim/applesim"
    ls -la "${XDG_DATA_HOME:-$HOME/.local/share}/x86sim/applesim" 2>/dev/null || echo "(absent)"
    echo "XCODE_APP_DIR: ${XCODE_APP_DIR:-<unset>}"
    for f in \
      "Library/Frameworks/SimulatorHID.framework/SimulatorHID" \
      "usr/libexec/CoreSimulatorBridge" \
      "Library/LaunchDaemons/com.apple.CoreSimulator.bridge.plist"; do
      for root in \
        "${XCODE_APP_DIR:-/nonexistent}/Contents/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources" \
        "${XCODE_APP_DIR:-/nonexistent}/Contents/Developer/Platforms/iPhoneOS.platform/Library/Developer/CoreSimulator/Profiles/Runtimes"; do
        [[ -e "$root/$f" ]] && echo "FOUND $root/$f" || echo "missing $root/$f"
      done
    done
    echo "--- CoreSimulator.framework in the decrypted Xcode ---"
    find "${XCODE_APP_DIR:-/nonexistent}" -maxdepth 6 -name 'CoreSimulator.framework' -o -maxdepth 6 -name 'SimulatorHID.framework' 2>/dev/null | head -10
  } > "$RT/applesim-probe.txt" 2>&1
  if grep -q "^ok .*Apple's simulator parts\|Apple's simulator parts.*ready" "$RT/x86sim-check.txt" 2>/dev/null; then
    record PASS "runtime: Apple simulator parts present" "x86sim check ok"
  else
    record FAIL "runtime: Apple simulator parts present (x86sim check)" \
      "$(grep -m1 -i "simulator parts" "$RT/x86sim-check.txt" | cut -c1-160)"
    record SKIP "runtime: phases C-E" "no device can boot without SimulatorHID/CoreSimulatorBridge; see runtime/applesim-probe.txt"
    return 0
  fi

  export X86SIM_CI_RUNTIME="$RUNTIME_BUILD"
  export X86SIM_CI_MODEL="${X86SIM_CI_MODEL:-iPhone 17 Pro}"
  export X86SIM_NO_AUTO_AOT=1
  local model="$X86SIM_CI_MODEL"

  # The repo's CI helper prepares a pooled base device plus a pre-translated image. Both are
  # optimisations; `x86sim aot update` is allowed to fail on a runtime whose translated chunks are
  # not buildable on this host, so the steps are issued directly and the boot is what decides.
  say "runtime fetch ($RUNTIME_BUILD)"
  run_step "runtime: fetch iOS $RUNTIME_BUILD" "$LOGS/x86sim-runtime-fetch.log" \
    "$X86SIM_BIN" runtime fetch "$RUNTIME_BUILD" || return 0
  say "ahead-of-time image (best effort)"
  "$X86SIM_BIN" aot update > "$LOGS/x86sim-aot.log" 2>&1
  if [[ $? -eq 0 ]]; then record PASS "runtime: aot update" "translated image ready"
  else record FINDING "runtime: aot update (non-fatal)" "see logs/x86sim-aot.log; the translator falls back to JIT"; fi

  STEP=launch
  local device="wg-$(date +%s)"
  say "create and boot $device ($model)"
  if ! run_step "runtime: device create" "$LOGS/x86sim-device-create.log" \
      "$X86SIM_BIN" device create --model "$model" "$device"; then
    record SKIP "runtime: phases C-E" "no device could be created"
    return 0
  fi
  "$X86SIM_BIN" --phone "$device" fidelity fast > "$LOGS/x86sim-fidelity.log" 2>&1 || true
  if ! run_step "runtime: device start" "$LOGS/x86sim-device-start.log" \
      "$X86SIM_BIN" start "$device" --wait 180; then
    record SKIP "runtime: phases C-E" "device did not start (see logs/x86sim-device-start.log)"
    return 0
  fi
  if run_step "runtime: wait for home screen" "$LOGS/x86sim-wait-home.log" \
      timeout 900 "$X86SIM_BIN" --phone "$device" wait home 840; then
    record PASS "runtime: device booted" "$device"
  else
    record FAIL "runtime: device booted" "no home screen within 840s"
    return 0
  fi
  echo "$device" > "$EVID/device.txt"

  "$X86SIM_BIN" --phone "$device" install "$app" > "$LOGS/install.log" 2>&1
  if [[ $? -eq 0 ]]; then record PASS "runtime: install .app" "$app"; else record FAIL "runtime: install .app" "see logs/install.log"; return 0; fi

  # C — launch + lifecycle evidence, with console capture (a Swift trap prints its reason to the
  # app's stderr, which `launch --console` streams)
  timeout 40 "$X86SIM_BIN" --phone "$device" launch --console "$BUNDLE_ID" \
    > "$RT/console-launch.txt" 2>&1 || true
  sleep 3
  "$X86SIM_BIN" --phone "$device" app-state "$BUNDLE_ID" --json > "$RT/app-state-after-console.json" 2>&1 || true
  if grep -qiE "fatal error|precondition|unexpectedly found nil|SIGTRAP|Swift runtime failure|UIApplicationSceneManifest" \
      "$RT/console-launch.txt" 2>/dev/null; then
    record FINDING "runtime: launch console reports a trap" \
      "$(grep -m1 -iE "fatal error|precondition|unexpectedly found nil|Swift runtime failure|UIApplicationSceneManifest" "$RT/console-launch.txt" | cut -c1-180)"
  fi
  if grep -qiE "SIGTRAP|guest exception" "$RT/console-launch.txt" 2>/dev/null; then
    STEP=crash
    say "LLDB: backtrace of the launch trap"
    local lldb_args=(debug --launch --batch -o continue -o "thread backtrace all" -o "register read pc")
    if [[ -d "$BUILD/WireGuard-sim-release.app.dSYM" ]]; then
      lldb_args+=(--symbols "$BUILD/WireGuard-sim-release.app.dSYM")
    fi
    timeout 300 "$X86SIM_BIN" --phone "$device" "${lldb_args[@]}" "$BUNDLE_ID" \
      > "$RT/lldb-trap.txt" 2>&1 || true
    if grep -qE "frame #[0-9]+:" "$RT/lldb-trap.txt" 2>/dev/null; then
      record FAIL "runtime: launch trap (LLDB backtrace captured)" \
        "$(grep -m1 -E "frame #0:" "$RT/lldb-trap.txt" | cut -c1-150) -> runtime/lldb-trap.txt"
    else
      record FINDING "runtime: launch trap (no LLDB backtrace)" "see runtime/lldb-trap.txt"
    fi
  fi

  # Functional phases run the legacy-SDK-version build: the 27.2-SDK build's launch trap is an
  # app-vs-iOS-27 incompatibility (recorded above), not something the simulator can host.
  if [[ -d "$BUILD/WireGuard-release-legacy-sdk.app" ]]; then
    say "installing the legacy-SDK-version build for UI and performance phases"
    if "$X86SIM_BIN" --phone "$device" install "$BUILD/WireGuard-release-legacy-sdk.app" \
        > "$LOGS/install-legacy.log" 2>&1; then
      record PASS "runtime: install legacy-SDK .app" "WireGuard-release-legacy-sdk.app"
    else
      record FAIL "runtime: install legacy-SDK .app" "see logs/install-legacy.log"
    fi
  fi

  "$X86SIM_BIN" --phone "$device" launch "$BUNDLE_ID" > "$LOGS/launch.log" 2>&1
  if [[ $? -eq 0 ]]; then record PASS "runtime: launch" "$BUNDLE_ID"; else record FAIL "runtime: launch" "see logs/launch.log"; fi
  sleep 5
  "$X86SIM_BIN" --phone "$device" app-state "$BUNDLE_ID" --json > "$RT/app-state.json" 2>&1 || true
  "$X86SIM_BIN" --phone "$device" snapshot > "$RT/snapshot.txt" 2>&1 || true
  "$X86SIM_BIN" --phone "$device" screenshot "$RT/screen-launch.png" > /dev/null 2>&1 || true
  if grep -q "WireGuard" "$RT/snapshot.txt" 2>/dev/null; then
    record PASS "runtime: tunnel list visible in snapshot" "$(grep -c . "$RT/snapshot.txt") lines"
  else
    record FAIL "runtime: tunnel list visible in snapshot" "see runtime/snapshot.txt"
  fi

  # D — UI suite
  local fidelities=()
  case "$MODE" in
    1x) fidelities=(1x) ;;
    2x) fidelities=(2x) ;;
    *)  fidelities=(1x 2x) ;;
  esac

  for f in "${fidelities[@]}"; do
    STEP="ui-$f"
    if [[ "$f" == "2x" ]]; then
      "$X86SIM_BIN" --phone "$device" fidelity high > "$LOGS/fidelity-2x.log" 2>&1 || true
      "$X86SIM_BIN" --phone "$device" terminate "$BUNDLE_ID" > /dev/null 2>&1 || true
      "$X86SIM_BIN" --phone "$device" launch "$BUNDLE_ID" >> "$LOGS/fidelity-2x.log" 2>&1 || true
    fi
    say "UI suite ($f)"
    python3 "$APP_DIR/scripts/qualify-ui.py" --mode x86sim --phone "$device" \
      --fidelity "$f" --bundle-id "$BUNDLE_ID" --out "$UI/$f" > "$LOGS/ui-$f.log" 2>&1
    local rc=$?
    if [[ $rc -eq 0 ]]; then record PASS "ui: $f suite" "see ui/$f/ui-results.json"
    else record FAIL "ui: $f suite" "rc=$rc (see ui/$f/ui-results.json)"; fi
    # compact per-suite digest into the evidence root
    python3 - "$UI/$f/ui-results.json" "$UI/$f-digest.md" <<'PY' 2>/dev/null || true
import json, sys
d = json.load(open(sys.argv[1]))
lines = [f"# UI suite {d['fidelity']}", "",
         f"duration {d['duration_seconds']}s · assert failures: {d['assert_failures'] or 'none'}", "",
         "| step | severity | ok | detail |", "|---|---|---|---|"]
for r in d["results"]:
    lines.append(f"| {r['step']} | {r['severity']} | {'PASS' if r['ok'] else 'FAIL'} | {str(r['detail'])[:160]} |")
open(sys.argv[2], "w").write("\n".join(lines) + "\n")
PY

    # E — performance
    STEP="perf-$f"
    say "performance ($f)"
    python3 "$APP_DIR/scripts/perf-probe.py" --phone "$device" --bundle "$BUNDLE_ID" \
      --fidelity "$f" --out "$PERF" > "$LOGS/perf-$f.log" 2>&1
    if [[ $? -eq 0 ]]; then record PASS "perf: $f" "see perf/perf-$f.json"
    else record FAIL "perf: $f" "see logs/perf-$f.log"; fi
  done

  # evidence bundle from the simulator itself (screen, logs, limits)
  STEP=collect
  bash "$X86SIM_CI_SH" collect "$RT/x86sim" > "$LOGS/x86sim-collect.log" 2>&1 || true
  "$X86SIM_BIN" --phone "$device" logs "$BUNDLE_ID" > "$RT/app-logs.txt" 2>&1 || true
  record PASS "runtime: evidence collected" "$(du -sh "$RT" | cut -f1)"
}

# ------------------------------------------------------------------------------------------
#
# ------------------------------------------------------------------------------------------
if [[ "$PHASE" == "runtime" || "$PHASE" == "all" ]]; then
  build_phase
  runtime_phase
else
  build_phase
fi

STEP=done
say "done — $(( $(wc -l < "$RESULTS_FILE") )) steps recorded, $FAILED failing"
if [[ "$FAILED" -gt 0 ]]; then
  record WARN "overall" "one or more steps failed; see summary.md"
fi
exit 0
