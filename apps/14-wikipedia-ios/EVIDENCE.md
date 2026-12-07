# Evidence ledger — Wikipedia for iOS

Every entry is a GitHub Actions run; artefact names are stable so results can be
re-downloaded. All runs are on `ubuntu-24.04` free hosted runners.

## R1 — Phase A inventory (self-contained workflow)

| Field | Value |
|---|---|
| Workflow | `p2pKit/fb3cbgcbnf` → `Qualify 14 — Wikipedia for iOS` |
| Run | [47726772799](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726772799) |
| Result | success (Phase A 12 s; platform jobs skipped, secrets absent) |
| Artefact | `qualify-14-phase-a` — `inventory.json`, `host-manifest-preview.yml` |
| Confirms | pinned SHA equals `b64bc6201c60bef3b4687aaae47d3f77185a5be1`; app tree clean; inventory numbers |

## R2 — central runner, first attempt

| Field | Value |
|---|---|
| Workflow | `ios-linux/ios-linux-qualification` → `Campaign 14-App Independent Qualification Runner` |
| Run | [47727451876](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727451876) |
| Inputs | `phase=build, mode=both, provision_x86sim=true, fetch_ios_runtime=false` |
| Result | job success (script completed); build did not produce an `.app` |
| Artefact | `campaign-14-wikipedia-ios-evidence` |
| Findings | (a) `xtool dev build` rejected an **executable** product: `Error: No library products were found in the package`; (b) the external app manifest probe failed in 0 s at the modular Obj-C boundary |

Key log lines (R2):

```
===== external app manifest probe =====
[host-manifest-build] exit=1 seconds=0
Compiling original host 'WikipediaQualificationHost' for arm64-apple-ios17.0-simulator...
.../WMF Framework/Localization/WMFLocalization.m:1:9: fatal error: 'WMF/WMFLocalization.h' file not found
    1 | #import <WMF/WMFLocalization.h>
Error: exited(1)
```

That is the empirical confirmation of `BUILD-AUDIT.md` §2.2: the `WMF` framework
must exist as a module before the app can compile, and the external manifest
format has no way to build it from sources.

Also from R2: SwiftPM dependency resolution on the Linux host works, including the
137 MB binary `RiveRuntime.xcframework`:

```
[99/100] Downloading https://github.com/rive-app/rive-ios/releases/download/6.29.0/RiveRuntime.xcframework.zip (137 MB / 137 MB)
Downloaded ... (8.82s)
```

## R3 — central runner, library product + evidence capture

| Field | Value |
|---|---|
| Run | [47728375496](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728375496) |
| Inputs | `phase=build, mode=both` |
| Result | job success; no `.app` |
| Artefact | `campaign-14-wikipedia-ios-evidence` |
| Findings | Swift Build's resource pipeline on Linux cannot stage `ibtool` / `actool` / `momc`; the package build fails before compiling any app code |

Key log lines (R3, from `harness-debug.log`):

```
error: The command `(... env -i ... <...>/harness/xtool/.xtool-tmp/ibtool --version --output-format xml1)` failed to launch.
       <...>/harness/xtool/.xtool-tmp/ibtool is not an executable file.
error: The command `(... <...>/harness/xtool/.xtool-tmp/actool --version --output-format xml1)` failed to launch.
       <...>/harness/xtool/.xtool-tmp/actool is not an executable file.
error: Could not determine generated file paths for Core Data code generation:
       (... <...>/harness/xtool/.xtool-tmp/momc --dry-run ...) failed to launch.
       <...>/harness/xtool/.xtool-tmp/momc is not an executable file.
error: Build failed
```

The three failing tools correspond exactly to the three Xcode-only resource kinds
carried by the application's own packages: `WMFComponents/Resources` (asset
catalog and XIBs) and `WMFData/Resources/WMFData.xcdatamodeld`.

## R4 — isolation run (localization-only harness + resource probes)

| Field | Value |
|---|---|
| Run | [47729626229](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729626229) |
| Inputs | `phase=all, mode=both, provision_x86sim=true, fetch_ios_runtime=true` |
| Purpose | (1) build an `.app` from application-owned code with **strings-only** resources, (2) run five minimal packages that add one Xcode-only resource kind each, (3) if an `.app` exists, install/launch it and drive `ui-test-actions` |
| Results | recorded in the artefact and summarised in `REPORT.md` §2 |

Probe design (`audit/swb-resource-probe.sh`), each package is 12 lines of Swift:

| Probe | Adds | Expected tool |
|---|---|---|
| `plain` | nothing | — |
| `strings` | `Localizable.strings` | `plutil`-equivalent |
| `assets` | `Assets.xcassets` + 1x1 PNG | `actool` |
| `xib` | one trivial `.xib` | `ibtool` |
| `coredata` | one trivial `.xcdatamodeld` | `momc` |

The comparison between `plain`/`strings` and `assets`/`xib`/`coredata` is what
attributes the R3 failure to the resource pipeline rather than to Swift
compilation or the Darwin SDK.

Observed in R4:

```
plain     exit=0 seconds=67
strings   exit=1 seconds=0    (probe bug: manifest needs defaultLocalization)
assets    exit=1 seconds=2    actool  ... is not an executable file
xib       exit=1 seconds=0    ibtool  ... is not an executable file
coredata  exit=1 seconds=3    momc    ... is not an executable file
```

`harness-loc-debug exit=0 seconds=113` produced
`WikipediaLocalizationHarness.app`, so the strings-only slice of the
application's own code builds on the pinned toolchain.

Runtime in R4 was blocked before boot:

```
x86sim-prepare exit=126  Too many levels of symbolic links (.../x86sim-ci/bin/x86sim)
```

caused by re-running `x86sim-ci.sh install installed` when the runner had
already installed the same tree.

## R5 — runtime attempt after reusing the runner's install

| Field | Value |
|---|---|
| Run | [47731373931](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47731373931) |
| Inputs | `phase=runtime, mode=both, fetch_ios_runtime=true` |
| Result | job success; no device booted |
| Artefact | `campaign-14-wikipedia-ios-evidence` |
| Findings | strings-only harness rebuilt (91 s); `x86sim prepare` fails its setup check because Apple's simulator parts are absent |

```
fail  Apple's simulator parts  Apple's simulator parts (SimulatorHID, CoreSimulatorBridge) are not set up:
      x86sim dev setup sdk --xip <Xcode.xip>
ok    Darling              runs without root (user namespace)
x86sim-aot: nothing to pre-translate yet
x86sim-prepare exit=1 seconds=3
```

Also recorded (platform identity): `Swift 6.4.3`, `xtool ios-linux-4af76c880729`,
`clang 20.1.2`, SDK triples `arm64-apple-ios`, `arm64-apple-ios-simulator`,
`x86_64-apple-ios-simulator`; `ibtool` and `momc` absent from `PATH`, `actool`
present at `ACTOOL_BIN`; the Darwin SDK `toolset/bin` carries only
`dsymutil`, `ld64.lld`, `llvm-lib`, `orig/`.

## R6 — runtime attempt with Apple's simulator parts installed

| Field | Value |
|---|---|
| Run | [47733173827](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47733173827) |
| Inputs | `phase=runtime, mode=1x, fetch_ios_runtime=true` |
| Change | runs `x86sim dev setup sdk --xip "$XCODE_APP_DIR"` before `prepare` |
| Result | see `REPORT.md` §3 |

## R7 — real `Wikipedia.xcodeproj` via x86sim's native `xcodebuild`

| Field | Value |
|---|---|
| Run | [47734831554](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47734831554) |
| Script | `apps/14-wikipedia-ios/run-qualification-xcodeproj.sh` |
| Toolchain | `x86sim dev setup swiftbuild` (3 s) → `xcodebuild -version` ok, `xcrun` shim on PATH |
| Result | **project parsed, dependency planning completed, build failed at 32 s** with three causes |
| Artefact | `campaign-14-wikipedia-ios-evidence` |

```
error: Unable to open base configuration reference file
       .../app-src/Configurations/OpenSourceDebug.xcconfig
error: Unable to create tasks to copy stub binary: can't determine architectures of binary:
       <sdk>/Developer/Platforms/iPhoneSimulator.platform/Library/Application Support/
       MessagesApplicationExtensionStub/MessagesApplicationExtensionStub: The file doesn't exist.
** BUILD FAILED **
```

This is a major step beyond the SwiftPM harness: x86sim's `xcodebuild` accepted the real
`Wikipedia.xcodeproj`, resolved the four local packages, planned every target and even
emitted `momc` invocations for the Core Data models. The two errors are:

1. **application prerequisite** — `Configurations/OpenSourceDebug.xcconfig` is generated by the
   project's own `scripts/setup_bundle_id` and is listed in `.gitignore`, so a pristine checkout
   does not contain it;
2. **platform SDK packaging gap** — Apple's Messages extension stub is missing from the slim
   Darwin SDK (`Platforms/*/Library/Application Support` is excluded) →
   <https://github.com/ios-linux/xtool/issues/27>.

## R8 — same path, with the project's generated xcconfig present

| Field | Value |
|---|---|
| Run | [47735890054](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47735890054) |
| Change | builds from a copy of the checkout containing exactly the file `scripts/setup_bundle_id` writes; upstream checkout verified clean afterwards |
| Result | recorded below / in `REPORT.md` §2 |

## Filed platform issues

| Issue | Title |
|---|---|
| [ios-linux/xtool#22](https://github.com/ios-linux/xtool/issues/22) | SwiftPM builds: Swift Build stages `actool`/`ibtool`/`momc` as non-executable files |
| [ios-linux/xtool#27](https://github.com/ios-linux/xtool/issues/27) | Slim SDK omits `Platforms/*/Library/Application Support`, breaking Messages sticker-pack targets |

## R10 — runtime probe (new runner pins)

| Field | Value |
|---|---|
| Run | [47737980138](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47737980138) |
| Pins | `x86sim 0.11.0-179-gc9f3034c`, `xtool 4912891f` (runner re-provisioned) |
| Results | strings-only harness rebuilt in 79 s; Apple's simulator parts reported **ok** (`CoreSimulator 1174.21`); `prepare` still aborts after `aot update` returns non-zero on an empty JIT cache |

```
harness-loc exit=0 seconds=79
xcrt-setup exit=1 seconds=0     # store's Xcode.app has no XcodeSystemResources.pkg
x86sim-prepare exit=1 seconds=3 # "setup needed: true", then aot update, then abort
x86sim-boot exit=1 seconds=0
```

`xcrt` output, for the coordinator:

```
reading .../Xcode.app (the archive is streamed until the parts asked for)
.../Xcode.app/Contents/Resources/Packages/XcodeSystemResources.pkg: No such file or directory
```

So the campaign's decrypted Xcode tree cannot supply the simulator parts; the
new runner nevertheless reports them installed, which means it now preinstalls
them itself. The remaining runtime blocker is `prepare`'s abort on `aot update`
with an empty translation cache; `run-runtime-probe.sh` now falls back to
creating and starting a device directly.

## R11 — real project rebuild under the new pins

| Field | Value |
|---|---|
| Run | [47739052978](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47739052978) |
| Result | identical single error: `MessagesApplicationExtensionStub ... The file doesn't exist` |
| Meaning | #27 reproduces on `xtool 4912891f` / `x86sim c9f3034c3`; the SDK fix is still outstanding |

## R12 — first device boot and app execution

| Field | Value |
|---|---|
| Run | [47740222850](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47740222850) |
| Script | `run-runtime-probe.sh` |
| Device | `ci-wikipedia-32664`, iPhone 17 Pro, iOS 27.2, 393×852 pt |
| Timeline | harness build 80 s · `prepare` abort 3 s (AOT cache) · direct `device-wait-home` 292 s · install 22 s · launch 1 s |
| Result | app on screen, accessibility tree captured, **no crash**; UITA session opened but the driver got `HTTP 401` (token newline inside the digest — fixed for R13) |

Accessibility tree recorded by `x86sim capture` (copied to
`evidence/runtime-harness-ax.txt`):

```
@e5  element "Nested bundles: WMFLocalizations_WMFNativeLocalizations.bundle" id=loc.bundles
@e6  element "Localization bundles: 117 .lproj present"                        id=loc.lproj
@e7  element "WMFNativeLocalizations: linked (CommonStrings.searchTitle = Search)" id=loc.module
@e8  element "Dynamic Type: 17pt -> 17.0pt"                                   id=loc.dynamictype
@e9  element "UIKit: UIViewController instantiated"                           id=loc.uikit
@e10 element "Bundle: org.wikimedia.qualification.wikipedia14.loc"            id=loc.appversion
@e11 text "القاهرة" id=loc.rtl.arabic
@e12 text "ירושלים" id=loc.rtl.hebrew
```

Screenshot: `evidence/runtime-harness-ios27.2.png` (804×1748, 2×).
App log: `no crash recorded for WikipediaLocalizationHarness`.

## R13 — UITA assertion loop with the token digest fixed

| Field | Value |
|---|---|
| Script | `run-runtime-probe.sh` (token written without a newline) |
| Purpose | drive `tree.snapshot` / `element.*` against the running harness and assert the probe rows from the ui-test-actions side |
| Result | dispatched; if it returned before this report was finalised, its `uita/report-harness-loc.md` is in the run artefact |

## R14 — re-verification of xtool `9ce1fa468` (PR #31) on the rebuilt runner

| Field | Value |
|---|---|
| Run | [47742934957](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47742934957) |
| Toolchain | `xtool ios-linux-9ce1fa468bcb`, x86sim PR #51, runner `ce30d53` |
| Script | `run-verify-22.sh` |
| Headline | shims install and are `0755`; `plain`/`strings` pass; `assets`/`xib`/`coredata` still fail because the shims `exec` bare names |

```
plain     exit=0 seconds=78
strings   exit=0 seconds=69
assets    exit=1  .../Developer/usr/bin/actool: 19: exec: actool: not found
xib       exit=1  (same class)
coredata  exit=1  .../Developer/usr/bin/momc: 6: exec: x86sim: not found

harness-full exit=1 seconds=35
  error: DataModelCompile .../WMFData.xcdatamodeld failed with a nonzero exit code
```

Shim inventory (from the installed slim SDK):

```
-rwxr-xr-x 490 actool      -rwxr-xr-x 115 ibtool
-rwxr-xr-x 109 momc        -rwxr-xr-x 136 xcstringstool
```

Runtime in the same run: device `ci-wikipedia-32957` booted (321 s), localisation
harness installed (34 s) and launched; UITA session authenticated
(`device.release acknowledged`) but `tree.snapshot` returned no node list, so the
assertions came from `x86sim capture` instead (see R12).

Verification was published on
<https://github.com/ios-linux/xtool/issues/22#issuecomment-7471298874>.

## R15 — re-verification of xtool `8687ca425` (PR #35, baked absolute shims)

| Field | Value |
|---|---|
| Run | [47748908699](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47748908699) |
| Toolchain | `xtool ios-linux-8687ca425…`, runner `29689d7`, build-only (`QUAL_PHASE=build`) |
| Headline | `assets` now **passes**; `xib`/`coredata` execute and fail on an empty `HOME` |

```
plain     exit=0 seconds=61
strings   exit=0 seconds=52
assets    exit=0 seconds=52      # actool fixed
xib       exit=1  mkdir: cannot create directory '/.local': Permission denied
coredata  exit=1  mkdir: cannot create directory '/.local': Permission denied

harness-full exit=1 seconds=28
  error: DataModelCompile .../WMFData.xcdatamodeld failed with a nonzero exit code
```

Verification published on
<https://github.com/ios-linux/xtool/issues/22#issuecomment-7471887232>.

## R16 — verification of xtool `a2809ec3` (PR #37, HOME/X86SIM_DATA baked)

| Field | Value |
|---|---|
| Run | [47755023116](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47755023116) |
| Toolchain | `xtool a2809ec34277a56f4bf455ec7fcde9853f814f34`, `x86sim afeb2c074` |
| Result | **all five resource probes pass**; `WMFData` Core Data compiles; `WMFComponents` stops in `ibtool` |

```
plain     exit=0 seconds=67
strings   exit=0 seconds=60
assets    exit=0 seconds=62
xib       exit=0 seconds=63
coredata  exit=0 seconds=63

harness-full exit=1 seconds=33
  error: ibtool: <view> has unsupported attribute(s)
         ['customClass','customModule','preservesSuperviewLayoutMargins','tag']
  error: CompileXIB .../WMFEditorToolbarHighlightView.xib failed with a nonzero exit code
```

`WMFData` model compilation succeeded (checksums for all ten model versions were
printed by `momc`). Verification published on
<https://github.com/ios-linux/xtool/issues/22#issuecomment-7472806911>; the new
`ibtool` gap is <https://github.com/ios-linux/xtool/issues/42>.

## R17 — verification of x86sim `12880656c` (PR #59, XIB attribute support)

| Field | Value |
|---|---|
| Run | [47763823841](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47763823841) |
| Toolchain | `x86sim 12880656cd4b`, `xtool d3a10c399`, runner `2aa80ec` |
| Matrix | all five probes pass: `plain` 45 s · `strings` 39 s · `assets` 39 s · `xib` 39 s · `coredata` 40 s |
| Build | `WMFEditorToolbarHighlightView.xib` now compiles; build advances to `WMFFindAndReplaceView.xib`, which fails on `simulated*Metrics` subelements |
| Runtime | device booted (197 s), harness installed (20 s) and launched; UITA `tree.snapshot` returned no node list, so evidence comes from `x86sim capture` |

```
error: ibtool: <view> has unsupported subelement(s)
       ['simulatedBottomBarMetrics','simulatedDestinationMetrics',
        'simulatedStatusBarMetrics','simulatedTopBarMetrics']
       (WMFFindAndReplaceView.xib object #2)
```

Published on
<https://github.com/ios-linux/xtool/issues/42#issuecomment-7474252132>.

## R18 — verification of x86sim `45d3996eac` (PR #61, simulated*Metrics)

| Field | Value |
|---|---|
| Run | [47770562210](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47770562210) |
| Toolchain | x86sim PR #61 (`45d3996eac`, OCI `sha256:64da8a60…`), runner `3c91310` |
| Matrix | all five probes pass: 78 / 69 / 69 / 70 / 73 s |
| Build | `simulated*Metrics` rejection gone; `WMFFindAndReplaceView.xib` now fails on `<button>` attribute `enabled` |
| Runtime | device booted (347 s), harness installed (38 s) and launched; UITA snapshot still returns no node list |

```
error: ibtool: <button> has unsupported attribute(s) ['enabled']
       (WMFFindAndReplaceView.xib object #2)
```

Published on
<https://github.com/ios-linux/xtool/issues/42#issuecomment-7475342145>.

## R25 — PR #72 dispatch blocked by a runner pin mismatch

| Field | Value |
|---|---|
| Run | [47857031656](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47857031656) |
| Runner | `ios-linux/ios-linux-qualification@24f73290` |
| Result | failed in **Provision pinned baseline tools (xtool 138ac0b76, x86sim d61442063)** before the qualification script ran |

`X86SIM_IMAGE` is the PR #72 digest
`sha256:ec1d0f305442458f0f35a43f9b923a131eb63470047ddbfb4e70387dcbce9a24`, but the
workflow's x86sim `ref:` (line ~95) and the revision assertion (line ~181) still
name `d614420630…` (PR #70), so the image-annotation check fails and the job stops.

Reported on <https://github.com/ios-linux/xtool/issues/42#issuecomment-7487480533>.
Last green verification remains R24 (PR #70), where the only remaining error was the
cross-hierarchy constraint that PR #72 targets.

## R29 — runner pin drift again (no verification possible)

Run [47913458903](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47913458903)
failed in **Provision pinned baseline tools (xtool 9944ec859, x86sim d4bf17790)**
before the script ran — the same class of mismatch as R25. Not a Wikipedia finding;
the corrected probe scoping from R28 is committed and will be exercised on the next
consistent pin.

## R28 — full application stack builds and runs

| Field | Value |
|---|---|
| Run | [47907883501](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47907883501) |
| Toolchain | xtool `f2b975aa7388` (OpenAppleMacros 1.5.0-x86sim.1), x86sim `be371ece51f2`, refreshed Xcode store |
| Build | **`harness-full exit=0 seconds=126`** → `WikipediaQualification.app` |
| Runtime | device `ci-wikipedia-33009` booted 188 s · install 23 s · launch 1 s |

Bundle contents (proof the resource pipeline produced real artefacts):

```
WikipediaQualification.app/WMFData_WMFData.bundle/WMFData.momd
WikipediaQualification.app/WMFComponents_WMFComponents.bundle/Assets.car
WikipediaQualification.app/WMFLocalizations_WMFNativeLocalizations.bundle
WikipediaQualification.app/SDWebImage_SDWebImage.bundle
WikipediaQualification.app/WMFData_WMFDataMocks.bundle
```

Live accessibility tree from the running app
(`evidence/runtime-full-stack-ax.txt`):

```
@e3  WMFData module: PASS — linked and imported
@e4  WMFComponents module: PASS — linked and imported
@e5  Nested resource bundles: PASS — SDWebImage, WMFComponents, WMFData, WMFDataMocks, WMFLocalizations
@e6  Compiled asset catalog: FAIL — Assets.car missing from the app bundle   (probe scope bug)
@e7  Core Data compiled model: PASS — WMFData.momd loaded, 13 entities
@e8  Localization bundles: PASS — 117 .lproj present
@e10 Rive runtime: PASS — RiveRuntime.RiveViewModel resolved
```

The two `FAIL` rows are probe-scope bugs of mine, now fixed: `Assets.car` lives in
`WMFComponents_WMFComponents.bundle` (the bundle listing proves it exists), and the
SDWebImage probe now also accepts the package bundle when no class is loaded yet.

Screenshot: `evidence/runtime-full-stack-ios27.2.png`.

## R30 — final confirmation: all five probes and all runtime probes PASS

| Field | Value |
|---|---|
| Run | [47914539436](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47914539436) |
| Runner | `8513ec8` (xtool `9944ec859`, x86sim `99af556b3`, PR #87 `actool`, `libheif-plugin-libde265`) |
| Matrix | `plain` 53 s · `strings` 47 s · `assets` 47 s · `xib` 48 s · `coredata` 47 s — **all pass** |
| Build | `harness-full exit=0 seconds=150` → `WikipediaQualification.app` |
| Runtime | device `ci-wikipedia-33043` booted 200 s · install 22 s · launch 1 s |

Live accessibility tree, every probe green
(`evidence/runtime-full-stack-ax-run30.txt`):

```
WMFData module: PASS — linked and imported
WMFComponents module: PASS — linked and imported
Nested resource bundles: PASS — SDWebImage, WMFComponents, WMFData, WMFDataMocks, WMFLocalizations
Compiled asset catalog: PASS — WMFComponents_WMFComponents.bundle/Assets.car (14596255 bytes, 2 catalog(s))
Core Data compiled model: PASS — WMFData.momd loaded, 13 entities
Localization bundles: PASS — 117 .lproj present
SDWebImage: PASS — linked; SDWebImage_SDWebImage.bundle present
```

Screenshot: `evidence/runtime-full-stack-ios27.2.png`; bundle listing:
`evidence/full-stack-bundle-contents.txt`.

`ui-test-actions` still reports `tree.snapshot returned no nodes list` for this device;
the assertions above are read from `x86sim capture`'s accessibility tree, which is
complete.
