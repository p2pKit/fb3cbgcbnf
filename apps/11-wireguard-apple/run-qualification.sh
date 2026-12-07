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
# 2. Application checkout (pinned, pristine) + harness manifest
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

STEP=audit
run_step "manifest: static audit" "$LOGS/static-audit.log" \
  python3 "$APP_DIR/scripts/static-audit.py" --app-dir "$APP_TREE" \
  --manifest "$APP_TREE/xtool.yml" --json-out "$EVID/static-audit.json"
cp "$APP_TREE/xtool.yml" "$EVID/xtool.yml" 2>/dev/null || true

# ------------------------------------------------------------------------------------------
# Phase B — bridge + builds
# ------------------------------------------------------------------------------------------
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
  if run_step "build: simulator Debug .app" "$LOGS/build-sim-debug.log" \
      env -C "$APP_TREE" "$XTOOL_BIN" dev build --triple arm64-apple-ios-simulator \
        --configuration debug --receipt "$BUILD/receipt-sim-debug.json"; then
    local app; app=$(find "$APP_TREE/xtool" -maxdepth 2 -name 'WireGuard.app' -type d | head -n1)
    if [[ -n "$app" ]]; then
      record PASS "build: Debug .app produced" "$(du -sh "$app" | cut -f1)"
      cp -a "$app" "$BUILD/WireGuard-debug.app"
    else
      record FAIL "build: Debug .app produced" "no WireGuard.app under xtool/"
    fi
  fi

  say "simulator .app (Release)"
  if run_step "build: simulator Release .app" "$LOGS/build-sim-release.log" \
      env -C "$APP_TREE" "$XTOOL_BIN" dev build --triple arm64-apple-ios-simulator \
        --configuration release --receipt "$BUILD/receipt-sim-release.json"; then
    local app; app=$(find "$APP_TREE/xtool" -maxdepth 2 -name 'WireGuard.app' -type d | head -n1)
    if [[ -n "$app" ]]; then
      record PASS "build: Release .app produced" "$(du -sh "$app" | cut -f1)"
      cp -a "$app" "$BUILD/WireGuard-release.app"
      # end-to-end proof that the Go archive and the generated version header are in the binary
      if strings "$app/WireGuard" | grep -qx '1e2c3e5a'; then
        record PASS "build: Go backend version string in binary" "1e2c3e5a"
      else
        record FAIL "build: Go backend version string in binary" "WIREGUARD_GO_VERSION not found"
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

  STEP=device
  say "Go c-archive (device arm64) + unsigned .ipa"
  run_step "go-bridge: arm64-apple-ios" "$LOGS/go-bridge-device.log" \
    bash "$APP_DIR/scripts/build-go-bridge.sh" --app-tree "$APP_TREE" \
    --triple arm64-apple-ios --sdkroot "$SDKROOT_IOS"
  cp "$APP_TREE/build/go/libwg-go.a" "$BUILD/libwg-go-device.a" 2>/dev/null || true
  cp "$APP_TREE/build/go/receipt-arm64-apple-ios.json" "$BUILD/" 2>/dev/null || true

  if run_step "build: device Release .ipa" "$LOGS/build-device-release.log" \
      env -C "$APP_TREE" "$XTOOL_BIN" dev build --triple arm64-apple-ios \
        --configuration release --ipa --receipt "$BUILD/receipt-device-release.json"; then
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
  swift package --package-path "$APP_TREE" dump-package > "$BUILD/swiftpm-dump.json" 2>"$LOGS/swiftpm-dump.log"
  if [[ -s "$BUILD/swiftpm-dump.json" ]]; then
    record PASS "swiftpm: manifest parses" "$(python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d.get("targets",[])),"targets")' "$BUILD/swiftpm-dump.json")"
  else
    record FAIL "swiftpm: manifest parses" "dump-package failed (see logs/swiftpm-dump.log)"
  fi
  swift sdk list > "$LOGS/swift-sdk-list.log" 2>&1 || true
  local sdk_id; sdk_id=$(grep -Eo 'arm64-apple-ios-simulator[^ ]*' "$LOGS/swift-sdk-list.log" | head -n1)
  if [[ -n "$sdk_id" ]]; then
    run_step "swiftpm: build WireGuardKit ($sdk_id)" "$LOGS/swiftpm-build.log" \
      swift build --package-path "$APP_TREE" --swift-sdk "$sdk_id" -c release --disable-automatic-resolution
  else
    record SKIP "swiftpm: build WireGuardKit" "no arm64-apple-ios-simulator SDK id in 'swift sdk list'"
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
    if run_step "unit: ringlogger C harness builds" "$LOGS/ringlogger-build.log" \
        "$cc_bin" -O2 -Wall -Wextra -I"$APP_TREE/Sources/Shared/Logging" \
        "$APP_TREE/Sources/Shared/Logging/ringlogger.c" \
        "$APP_TREE/Sources/Shared/Logging/test_ringlogger.c" -o "$WORK_DIR/ringlogger_test"; then
      "$WORK_DIR/ringlogger_test" write "qualification-probe" > "$UNIT/ringlogger-write.txt" 2>&1 || true
      "$WORK_DIR/ringlogger_test" fork > "$UNIT/ringlogger-fork.txt" 2>&1 || true
      local n; n=$(wc -l < "$UNIT/ringlogger-fork.txt")
      "$WORK_DIR/ringlogger_test" follow > "$UNIT/ringlogger-follow.txt" 2>&1 &
      local pid=$!; sleep 1; "$WORK_DIR/ringlogger_test" write "second-line" 2>/dev/null || true
      sleep 1; kill "$pid" 2>/dev/null || true
      if grep -q "second-line" "$UNIT/ringlogger-follow.txt" && [[ $n -ge 2000 ]]; then
        record PASS "unit: ringlogger append/follow/fork" "$n fork lines"
      else
        record FAIL "unit: ringlogger append/follow/fork" "fork lines=$n"
      fi
    fi
  else
    record SKIP "unit: ringlogger C harness" "no cc"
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

  export X86SIM_CI_RUNTIME="$RUNTIME_BUILD"
  export X86SIM_CI_FIDELITY=fast
  export X86SIM_CI_MODEL="${X86SIM_CI_MODEL:-iPhone 17 Pro}"
  export X86SIM_NO_AUTO_AOT=1
  say "x86sim prepare (runtime $RUNTIME_BUILD, base device)"
  run_step "runtime: x86sim prepare" "$LOGS/x86sim-prepare.log" bash "$X86SIM_CI_SH" prepare || return 0

  STEP=launch
  say "x86sim boot"
  local boot_out device
  boot_out=$(bash "$X86SIM_CI_SH" boot 1 2>"$LOGS/x86sim-boot.err" | tee "$LOGS/x86sim-boot.out")
  device=$(printf '%s\n' "$boot_out" | tail -n1 | tr -d '\r' | awk -F, '{print $1}')
  if [[ -z "$device" ]]; then
    device=$("$X86SIM_BIN" pool status --pool "${X86SIM_CI_POOL:-ci}" --json 2>/dev/null \
      | python3 -c 'import json,sys; print(",".join(m["phone"] for m in json.load(sys.stdin)["members"] if m.get("ready")))' 2>/dev/null | awk -F, '{print $1}')
  fi
  if [[ -z "$device" ]]; then
    record FAIL "runtime: device boot" "no device name (see logs/x86sim-boot.*)"
    return 0
  fi
  record PASS "runtime: device boot" "$device"
  echo "$device" > "$EVID/device.txt"

  "$X86SIM_BIN" --phone "$device" install "$app" > "$LOGS/install.log" 2>&1
  if [[ $? -eq 0 ]]; then record PASS "runtime: install .app" "$app"; else record FAIL "runtime: install .app" "see logs/install.log"; return 0; fi

  # C — launch + lifecycle evidence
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
