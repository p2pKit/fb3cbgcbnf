#!/usr/bin/env bash
# Firefox for iOS — fast re-verification of ios-linux/xtool fixes #24, #25, #26
# (and an archive-gated check for #27) against xtool 9ce1fa468 / x86sim 69199475a.
#
# Read-only with respect to the application: Firefox is cloned into $WORK_DIR and
# every repro is generated there. Nothing in the app, the toolchain or the SDK is
# modified. Writes only into $EVIDENCE_DIR (uploaded as campaign-08-…-evidence).

set -uo pipefail

FF_REPO="mozilla-mobile/firefox-ios"
FF_REV="8b3f186d830e52ffa9f2582f00f427d9dff06450"
SIM_TRIPLE="arm64-apple-ios-simulator"

: "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${APP_DIR:?}"
FF="$WORK_DIR/firefox-ios"
R="$WORK_DIR/verify"
MINI="$R/mini"
START=$(date +%s)
mkdir -p "$EVIDENCE_DIR" "$R"
exec > >(tee -a "$EVIDENCE_DIR/verify.console.log") 2>&1

section() { printf '\n===== %s =====\n' "$*"; }
note()    { printf -- '-- %s\n' "$*"; }
elapsed() { echo $(( $(date +%s) - START )); }

TIMEBIN=""
[ -x /usr/bin/time ] && TIMEBIN=/usr/bin/time

rc_of() { tail -3 "$EVIDENCE_DIR/$1.log" 2>/dev/null | sed -n 's/^exit_code=//p' | tail -1; }

attempt() {  # attempt <id> <timeout> <workdir> <cmd...>
  local id=$1 limit=$2 wd=$3; shift 3
  local log="$EVIDENCE_DIR/$id.log" tlog="$EVIDENCE_DIR/$id.time" t0 t1 wall rc
  section "$id (timeout ${limit}s)"
  note "workdir=$wd"
  note "command=$*"
  : > "$log"; : > "$tlog"
  t0=$(date +%s%N)
  if [ -n "$TIMEBIN" ]; then
    ( cd "$wd" || exit 111
      "$TIMEBIN" -v -o "$tlog.gnu" timeout --signal=TERM --kill-after=30 "$limit" "$@" >> "$log" 2>&1
      echo "exit_code=$?" >> "$log" )
  else
    ( cd "$wd" || exit 111
      timeout --signal=TERM --kill-after=30 "$limit" "$@" >> "$log" 2>&1
      echo "exit_code=$?" >> "$log" )
  fi
  t1=$(date +%s%N)
  wall=$(awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.2f",(b-a)/1000000000}')
  rc=$(rc_of "$id")
  if [ -f "$tlog.gnu" ]; then
    grep -E 'Maximum resident set size' "$tlog.gnu" | sed 's/.*: *//' | awk '{printf "peak_rss_mib=%.1f\n",$1/1024}' >> "$tlog"
    rm -f "$tlog.gnu"
  fi
  { echo "wall_seconds=$wall"; echo "exit_code=$rc"; } >> "$tlog"
  note "$id rc=${rc:-unknown} wall=${wall}s"
  return 0
}

# --------------------------------------------------------------------------- #
section "environment ($(date -u +%FT%TZ))"
{
  echo "xtool_ref=${XTOOL_REF:-unset}"
  echo "xtool_rev=${XTOOL_REV:-unset}"
  echo "x86sim_ref=${SIM_REF:-unset}"
  echo "x86sim_rev=${SIM_REV:-unset}"
  echo "runner=$(uname -srm) cpus=$(nproc) mem_mib=$(awk '/MemTotal/{printf "%d",$2/1024}' /proc/meminfo)"
  echo "swift=$(swift --version 2>&1 | head -2 | tr '\n' ' ')"
  echo "sdk_bundle=${SWIFT_SDK_BUNDLE:-unset}"
  echo "toolset-swb.json: $(cat "${SWIFT_SDK_BUNDLE:-/nonexistent}/toolset-swb.json" 2>/dev/null | tr -d '\n')"
  echo "bitcode_strip shim: $(ls -l "${SWIFT_SDK_BUNDLE:-/nonexistent}/toolset/bin/bitcode_strip" 2>/dev/null || echo absent)"
  echo "xtool wrapper:"; cat "${XTOOL_BIN:-/nonexistent}" 2>/dev/null | head -12
  echo "git transport env: LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-<unset>}"
  echo "xtool --version: $(xtool --version 2>&1 | head -2 | tr '\n' ' ')"
  echo "disk: $(df -h / | awk 'NR==2{print $4" free"}')"
} | tee "$EVIDENCE_DIR/00-environment.txt"

# Swift Build resolves the iOS platform through these (xtool sets them too).
export XCODE_EXTRA_PLATFORM_FOLDERS="${SWIFT_SDK_BUNDLE}/Developer/Platforms"
export PATH="${SWIFT_SDK_BUNDLE}/toolset/bin:${PATH}"
note "XCODE_EXTRA_PLATFORM_FOLDERS=$XCODE_EXTRA_PLATFORM_FOLDERS"

# --------------------------------------------------------------------------- #
section "clone Firefox for iOS @ ${FF_REV}"
if [ ! -d "$FF/.git" ]; then
  mkdir -p "$WORK_DIR"
  git clone --depth 1 --single-branch --branch main "https://github.com/${FF_REPO}.git" "$FF" 2>&1 | tail -2
  if [ "$(git -C "$FF" rev-parse HEAD)" != "$FF_REV" ]; then
    git -C "$FF" fetch --depth 1 origin "$FF_REV" 2>&1 | tail -1
    git -C "$FF" -c advice.detachedHead=false checkout -q "$FF_REV"
  fi
fi
note "checked_out=$(git -C "$FF" rev-parse HEAD)"
{ echo "checked_out=$(git -C "$FF" rev-parse HEAD)"; echo "expected=$FF_REV"; } > "$EVIDENCE_DIR/01-checkout.txt"

# --------------------------------------------------------------------------- #
# #24 — remote SwiftPM dependency fetched through xtool itself
# --------------------------------------------------------------------------- #
section "#24 xtool→SwiftPM→git HTTPS (remote dependency)"
GP="$R/gitprobe"
mkdir -p "$GP/Sources/GitProbe"
cat > "$GP/Package.swift" <<'PKG'
// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "GitProbe",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "GitProbeLib", targets: ["GitProbe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "GitProbe",
            dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")],
            path: "Sources/GitProbe"
        ),
    ]
)
PKG
cat > "$GP/Sources/GitProbe/GitProbe.swift" <<'SRC'
import ArgumentParser

public struct GitProbe {
    public init() {}
    public func message() -> String { "git transport ok" }
}
SRC

attempt "02-issue24-xtool-dev-build" 900 "$GP" xtool dev build -c debug --triple "$SIM_TRIPLE"
{
  echo "# #24 — git HTTPS clone through xtool"
  echo
  echo "rc=$(rc_of 02-issue24-xtool-dev-build)"
  echo
  echo "## clone/fetch lines"
  grep -nE "Fetching|Cloning|Downloading|Cloned" "$EVIDENCE_DIR/02-issue24-xtool-dev-build.log" | head -10
  echo
  echo "## nghttp2 / symbol errors (expect none)"
  grep -nE "nghttp2|symbol lookup|remote helper" "$EVIDENCE_DIR/02-issue24-xtool-dev-build.log" | head -5 || echo "(none)"
  echo
  echo "## produced bundle"
  find "$GP/.build" "$R" -maxdepth 6 -name 'GitProbe.app' -type d 2>/dev/null | head -3
  echo
  echo "## tail"
  tail -12 "$EVIDENCE_DIR/02-issue24-xtool-dev-build.log"
} > "$EVIDENCE_DIR/02-issue24-summary.md"
cat "$EVIDENCE_DIR/02-issue24-summary.md"

# also: xtool dev build at the Firefox root (Danger package, remote dep)
attempt "03-issue24-firefox-root" 600 "$FF" xtool dev build -c debug --triple "$SIM_TRIPLE"
{
  echo "# Firefox root Package.swift (Danger) through xtool"
  echo
  echo "rc=$(rc_of 03-issue24-firefox-root)"
  grep -nE "Fetching https://github.com/danger|nghttp2|remote helper|error:" "$EVIDENCE_DIR/03-issue24-firefox-root.log" | head -10
  echo
  tail -8 "$EVIDENCE_DIR/03-issue24-firefox-root.log"
} > "$EVIDENCE_DIR/03-issue24-firefox-root.md"
cat "$EVIDENCE_DIR/03-issue24-firefox-root.md"

# --------------------------------------------------------------------------- #
# #25 — test bundles
# --------------------------------------------------------------------------- #
section "#25 minimal test-bundle repro"
mkdir -p "$MINI/Sources/Mini" "$MINI/Tests/MiniTests"
cat > "$MINI/Package.swift" <<'PKG'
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
PKG
cat > "$MINI/Sources/Mini/Mini.swift" <<'SRC'
public struct Mini {
    public init() {}
    public func answer() -> Int { 42 }
}
SRC
cat > "$MINI/Tests/MiniTests/MiniTests.swift" <<'SRC'
import XCTest
@testable import Mini

final class MiniTests: XCTestCase {
    func testAnswer() { XCTAssertEqual(Mini().answer(), 42) }
}
SRC
attempt "04-issue25-mini-tests" 900 "$MINI" \
  swift build --triple "$SIM_TRIPLE" --toolset "$SWIFT_SDK_BUNDLE/toolset-swb.json" -c debug --build-tests
{
  echo "# #25 — minimal test bundle"
  echo
  echo "rc=$(rc_of 04-issue25-mini-tests)"
  echo
  echo "xctest bundles:"
  find "$MINI/.build" -name '*.xctest' -maxdepth 8 -type d 2>/dev/null | head -5
  echo
  echo "strip-bitcode errors (expect none):"
  grep -nE "strip-bitcode|CopySwiftLibs" "$EVIDENCE_DIR/04-issue25-mini-tests.log" | head -5 || echo "(none)"
  echo
  tail -8 "$EVIDENCE_DIR/04-issue25-mini-tests.log"
} > "$EVIDENCE_DIR/04-issue25-mini.md"
cat "$EVIDENCE_DIR/04-issue25-mini.md"

# --------------------------------------------------------------------------- #
# #22 v3 — resource tool shims (actool / ibtool / momc)
# --------------------------------------------------------------------------- #
section "#22 resource tools (xcassets / xib / xcdatamodeld)"
RES="$R/resources"
mkdir -p "$RES/Sources/ResProbe/Assets.xcassets" \
         "$RES/Sources/ResProbe/Models.xcdatamodeld/Models.xcdatamodel"
cat > "$RES/Package.swift" <<'PKG'
// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "ResProbe",
    platforms: [.iOS(.v15)],
    products: [.library(name: "ResProbe", targets: ["ResProbe"])],
    targets: [
        .target(
            name: "ResProbe",
            path: "Sources/ResProbe",
            resources: [
                .process("Assets.xcassets"),
                .process("Probe.xib"),
                .process("Models.xcdatamodeld"),
            ]
        ),
    ]
)
PKG
cat > "$RES/Sources/ResProbe/ResProbe.swift" <<'SRC'
public struct ResProbe { public init() {} }
SRC
cat > "$RES/Sources/ResProbe/Assets.xcassets/Contents.json" <<'JSON'
{ "info" : { "author" : "xcode", "version" : 1 } }
JSON
cat > "$RES/Sources/ResProbe/Probe.xib" <<'XIB'
<?xml version="1.0" encoding="UTF-8"?>
<document type="com.apple.InterfaceBuilder3.CocoaTouch.XIB" version="3.0" toolsVersion="21507" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES">
    <dependencies>
        <deployment identifier="iOS"/>
        <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="21505"/>
    </dependencies>
    <objects>
        <placeholder placeholderIdentifier="IBFilesOwner" id="-1" userLabel="File's Owner"/>
        <placeholder placeholderIdentifier="IBFirstResponder" id="-2" customClass="UIResponder"/>
        <view contentMode="scaleToFill" id="iN0-l3-epB">
            <rect key="frame" x="0.0" y="0.0" width="320" height="480"/>
            <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
        </view>
    </objects>
</document>
XIB
cat > "$RES/Sources/ResProbe/Models.xcdatamodeld/Models.xcdatamodel/contents" <<'MODEL'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<model type="com.apple.IDECoreDataModeler.DataModel" documentVersion="1.0" lastSavedToolsVersion="21507" systemVersion="22A380" minimumToolsVersion="Automatic" sourceLanguage="Swift" userDefinedModelVersionIdentifier="">
    <elements/>
</model>
MODEL
attempt "04b-issue22-resources" 900 "$RES" \
  swift build --triple "$SIM_TRIPLE" --toolset "$SWIFT_SDK_BUNDLE/toolset-swb.json" -c debug --target ResProbe
{
  echo "# #22 v3 — resource tools"
  echo
  echo "rc=$(rc_of 04b-issue22-resources)"
  echo
  echo "## resource steps seen"
  grep -nE "CompileAssetCatalog|CompileXIB|CompileStoryboard|CompileCoreDataModel|momc|ibtool|actool" \
    "$EVIDENCE_DIR/04b-issue22-resources.log" | head -12
  echo
  echo "## resource-tool errors (expect none)"
  grep -nE "not found|not an executable|failed to launch|error:" "$EVIDENCE_DIR/04b-issue22-resources.log" | head -8 || echo "(none)"
  echo
  echo "## produced bundles"
  find "$RES/.build" -maxdepth 8 \( -name '*.bundle' -o -name '*.momd' -o -name '*.nib' \) 2>/dev/null | head -10
  echo
  tail -8 "$EVIDENCE_DIR/04b-issue22-resources.log"
} > "$EVIDENCE_DIR/04b-issue22.md"
cat "$EVIDENCE_DIR/04b-issue22.md"

section "#25 BrowserKit --build-tests (Firefox's own package)"
attempt "05-issue25-browserkit-tests" 2400 "$FF/BrowserKit" \
  swift build --triple "$SIM_TRIPLE" --toolset "$SWIFT_SDK_BUNDLE/toolset-swb.json" -c debug --build-tests
{
  echo "# #25 — BrowserKit test bundles"
  echo
  echo "rc=$(rc_of 05-issue25-browserkit-tests)"
  echo
  echo "xctest bundles:"
  find "$FF/BrowserKit/.build" -name '*.xctest' -maxdepth 9 -type d 2>/dev/null | sed 's|.*/||' | sort | head -20
  echo "count=$(find "$FF/BrowserKit/.build" -name '*.xctest' -maxdepth 9 -type d 2>/dev/null | wc -l)"
  echo
  echo "strip-bitcode errors (expect none):"
  grep -nE "strip-bitcode|CopySwiftLibs" "$EVIDENCE_DIR/05-issue25-browserkit-tests.log" | head -5 || echo "(none)"
  echo
  tail -10 "$EVIDENCE_DIR/05-issue25-browserkit-tests.log"
} > "$EVIDENCE_DIR/05-issue25-browserkit.md"
cat "$EVIDENCE_DIR/05-issue25-browserkit.md"

# --------------------------------------------------------------------------- #
# #26 — minimal Obj-C v2 host build
# --------------------------------------------------------------------------- #
section "#26 one-file Objective-C v2 host build"
OBJ="$R/objc"
mkdir -p "$OBJ"
cat > "$OBJ/main.m" <<'M'
#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool { NSLog(@"repro ok"); }
    return 0;
}
M
cat > "$OBJ/xtool.yml" <<'YML'
version: 2
bundleID: com.example.reproobjc
product: ReproObjC
host:
  moduleName: ReproObjC
  executableName: ReproObjC
  deploymentTarget: "15.0"
  sources:
    - main.m
  linkedFrameworks:
    - Foundation
YML
attempt "06-issue26-objc-host" 600 "$OBJ" xtool dev build -c debug --triple "$SIM_TRIPLE"
{
  echo "# #26 — Objective-C v2 host build"
  echo
  echo "rc=$(rc_of 06-issue26-objc-host)"
  echo
  echo "module-map errors (expect none):"
  grep -nE "found_incompatible_headers|_DarwinFoundation|could not build module" "$EVIDENCE_DIR/06-issue26-objc-host.log" | head -5 || echo "(none)"
  echo
  echo "produced:"
  find "$OBJ"/.build "$OBJ" -maxdepth 6 -name 'ReproObjC.app' -type d 2>/dev/null | head -3
  APPOBJ=$(find "$OBJ" -maxdepth 6 -name 'ReproObjC.app' -type d -print -quit 2>/dev/null)
  if [ -n "$APPOBJ" ] && [ -f "$APPOBJ/ReproObjC" ]; then
    file "$APPOBJ/ReproObjC"
    llvm-objdump --macho --private-headers "$APPOBJ/ReproObjC" 2>/dev/null | grep -m3 -E "LC_BUILD_VERSION|platform|minos" || true
  fi
  echo
  tail -10 "$EVIDENCE_DIR/06-issue26-objc-host.log"
} > "$EVIDENCE_DIR/06-issue26-objc.md"
cat "$EVIDENCE_DIR/06-issue26-objc.md"

# --------------------------------------------------------------------------- #
# regression — engine still cross-compiles with the new toolchain
# --------------------------------------------------------------------------- #
section "regression: BrowserKit/WebEngine"
attempt "07-regression-webengine" 1200 "$FF/BrowserKit" \
  swift build --triple "$SIM_TRIPLE" --toolset "$SWIFT_SDK_BUNDLE/toolset-swb.json" -c debug --target WebEngine
{
  echo "rc=$(rc_of 07-regression-webengine)"
  tail -3 "$EVIDENCE_DIR/07-regression-webengine.log"
} > "$EVIDENCE_DIR/07-regression.md"
cat "$EVIDENCE_DIR/07-regression.md"

# --------------------------------------------------------------------------- #
# #27 — archive-gated: native xcodebuild on the real project
# --------------------------------------------------------------------------- #
if command -v xcodebuild >/dev/null 2>&1 || x86sim dev setup swiftbuild >/dev/null 2>&1; then
  export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
fi
if command -v xcodebuild >/dev/null 2>&1; then
  section "#27 xcodebuild on Client.xcodeproj (expect archive-gated stub failure)"
  attempt "08-issue27-client-xcodebuild" 900 "$FF" \
    xcodebuild -project firefox-ios/Client.xcodeproj -scheme Fennec \
      -configuration Debug -sdk iphonesimulator \
      -destination "generic/platform=iOS Simulator" \
      ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
      CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= \
      ENABLE_DEBUG_DYLIB=NO COMPILER_INDEX_STORE_ENABLE=NO build
  {
    echo "# #27 — Messages sticker stub (archive-gated)"
    echo
    echo "xcodebuild: $(xcodebuild -version 2>&1 | head -2 | tr '\n' ' ')"
    echo "rc=$(rc_of 08-issue27-client-xcodebuild)"
    echo
    echo "stub / planning errors:"
    grep -nE "MessagesApplicationExtensionStub|copy stub binary|BUILD FAILED|error:" \
      "$EVIDENCE_DIR/08-issue27-client-xcodebuild.log" | head -8
    echo
    tail -6 "$EVIDENCE_DIR/08-issue27-client-xcodebuild.log"
  } > "$EVIDENCE_DIR/08-issue27.md"
  cat "$EVIDENCE_DIR/08-issue27.md"
else
  echo "xcodebuild unavailable" > "$EVIDENCE_DIR/08-issue27.md"
fi

# --------------------------------------------------------------------------- #
section "verdict"
python3 - "$EVIDENCE_DIR" <<'PY'
import json, re, sys
from pathlib import Path
ev = Path(sys.argv[1])

def field(name, key):
    f = ev / f"{name}.time"
    if not f.exists():
        return None
    m = re.search(rf"^{key}=([0-9.]+)$", f.read_text(errors="replace"), re.M)
    return float(m.group(1)) if m else None

ids = ["02-issue24-xtool-dev-build", "03-issue24-firefox-root",
       "04-issue25-mini-tests", "04b-issue22-resources", "05-issue25-browserkit-tests",
       "06-issue26-objc-host", "07-regression-webengine",
       "08-issue27-client-xcodebuild"]
v = {"attempts": {}}
for i in ids:
    v["attempts"][i] = {
        "exit_code": None if field(i, "exit_code") is None else int(field(i, "exit_code")),
        "wall_seconds": field(i, "wall_seconds"),
        "peak_rss_mib": field(i, "peak_rss_mib"),
    }

def ok(i):
    a = v["attempts"].get(i, {}).get("exit_code")
    return a == 0

def fetched(attempt_id):
    log = ev / f"{attempt_id}.log"
    if not log.exists():
        return False, False
    text = log.read_text(errors="replace")
    ok_fetch = bool(re.search(r"Fetched https://github\.com/\S+ \([0-9.]+s\)", text)) or \
               bool(re.search(r"Working copy of https://github\.com/\S+ resolved at", text))
    broken = "nghttp2" in text or "remote helper 'https' aborted" in text
    return ok_fetch, broken

fetch_probe, broken_probe = fetched("02-issue24-xtool-dev-build")
fetch_root, broken_root = fetched("03-issue24-firefox-root")
if (fetch_probe and fetch_root) and not (broken_probe or broken_root):
    v["issue24_git_transport"] = "verified"
elif broken_probe or broken_root:
    v["issue24_git_transport"] = "still broken (nghttp2)"
else:
    v["issue24_git_transport"] = "not verified"
v["issue25_mini_tests"] = "verified" if ok("04-issue25-mini-tests") else "not verified"
v["issue22_resource_tools"] = "verified" if ok("04b-issue22-resources") else "not verified"
v["issue25_browserkit_tests"] = "verified" if ok("05-issue25-browserkit-tests") else "not verified"
v["issue26_objc_host"] = "verified" if ok("06-issue26-objc-host") else "not verified"
v["webengine_regression"] = "pass" if ok("07-regression-webengine") else "fail"
v["issue27_stub"] = "still archive-gated" if not ok("08-issue27-client-xcodebuild") else "unblocked"
(ev / "verdict.json").write_text(json.dumps(v, indent=2))
print(json.dumps(v, indent=2))
PY

{
  echo "# Re-verification of ios-linux/xtool #24, #25, #26 (+#27 archive gate)"
  echo
  echo "| Attempt | Exit | Wall (s) | Peak RSS (MiB) |"
  echo "| --- | --- | --- | --- |"
  python3 - "$EVIDENCE_DIR" <<'PY'
import json, sys
from pathlib import Path
v = json.loads((Path(sys.argv[1]) / "verdict.json").read_text())
for k, a in v["attempts"].items():
    print(f"| {k} | {a['exit_code']} | {a['wall_seconds']} | {a['peak_rss_mib']} |")
print()
for k in ("issue24_git_transport","issue25_mini_tests","issue22_resource_tools","issue25_browserkit_tests",
          "issue26_objc_host","webengine_regression","issue27_stub"):
    print(f"- **{k}**: {v[k]}")
PY
} > "$EVIDENCE_DIR/summary.md"
cat "$EVIDENCE_DIR/summary.md"

echo
echo "elapsed=$(elapsed)s"
ls -la "$EVIDENCE_DIR" | head -30
exit 0
