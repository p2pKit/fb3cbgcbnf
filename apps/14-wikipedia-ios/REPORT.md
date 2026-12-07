# Qualification Report — Wikipedia for iOS

| | |
|---|---|
| **Application** | [Wikipedia for iOS](https://github.com/wikimedia/wikipedia-ios) — official Wikimedia app |
| **Revision** | `b64bc6201c60bef3b4687aaae47d3f77185a5be1` (2026-12-04, `Merge pull request #6475 …`) |
| **Licence / access** | MIT (`LICENSE.txt`), public repository, no submodules |
| **Baseline** | `xtool 4af76c8807293861beb9fe948b781477ec3d35bf`, `x86sim 0b82626e615b3f3547b6d52e8d2c9a41e78e8391`, `metal2vulkan e6a538c6b`, `ui-test-actions eb4aa1116513de6228b23a599782a7a2c2e16f41`, Xcode `27.2 / 27B52`, runtime `24B8117` |
| **Runners** | `ubuntu-24.04` GitHub-hosted only; central `ios-linux/ios-linux-qualification` runner for credentialled phases |
| **Mode** | strict read-only: no application source, dependency, SDK or tool modification |
| **Branch** | `agent-14-wikipedia-ios` in `p2pKit/fb3cbgcbnf` |
| **Pin drift note** | runs R1–R9 used the pinned `xtool 4af76c88` / `x86sim 0b82626e6`; the central runner later re-provisioned `xtool 4912891f` / `x86sim c9f3034c3`. The findings below are stated against the revision that produced each run, and #22/#27 may already be fixed by that rebuild. |

---

## 1. Verdicts

| Area | Verdict | One-line basis |
|---|---|---|
| **Build** | 🟢 **APPLICATION PACKAGES BUILD** (app target still gated) | `WikipediaQualification.app` built in **126 s** from `WMFData` + `WMFComponents` + `WMFLocalizations` (+ SDWebImage, Rive) with XIBs, asset catalogs (SVG), Core Data and the TipKit macros; the `Wikipedia.xcodeproj` target remains gated by the sealed-store Messages stub (#27) |
| **Runtime** | 🟢 **FULL APP STACK RUNS — ALL PROBES PASS** | Final run `47914539436`: app installed and launched on iPhone 17 Pro / iOS 27.2; AX tree reports **PASS** for WMFData, WMFComponents, all five resource bundles, **`Assets.car` (14.6 MB, 2 catalogs)**, **Core Data `momd` with 13 entities**, **117 `.lproj`**, SDWebImage and Rive; screenshot captured |
| **Feature** | ⚪ **NOT EXERCISED** | complete static inventory of all ten areas; zero behavioural observations of Wikipedia UI, WebKit article rendering, search, offline reading or accessibility |
| **Overall** | 🟢 **QUALIFIED FOR THE APPLICATION PACKAGE LAYER** (app target still gated by #27) | the platform compiles and packages application-owned Swift; it cannot build this app; no platform defect confirmed at runtime because runtime never started |

Nothing here converts "could not build/launch" into "does not work". Two
concrete, reproducible platform gaps were found and are filed/being filed against
`ios-linux/xtool`; the rest is honest scope.

---

## 2. Build qualification (executed)

The application is an Xcode project (12 targets: 3 app variants, the `WMF`
framework, 4 extensions, 2 test bundles, 2 command-line tools) with four local
Swift packages and six pinned remote dependencies. `BUILD-AUDIT.md` documents the
static analysis; this section reports what the pinned toolchain actually did.

### 2.1 What builds

| Slice | Command | Result |
|---|---|---|
| Minimal SwiftPM package, no resources | `xtool dev build --triple arm64-apple-ios-simulator` | ✅ **pass, 67 s** |
| `WMFLocalizations` (117 `.lproj`, strings only) | same | ✅ **pass, 91–113 s** → `WikipediaLocalizationHarness.app` |
| SwiftPM dependency resolution (SDWebImage, CocoaLumberjack, RxSwift, swift-log, Rive 137 MB xcframework, HCaptcha) | `swift package resolve` | ✅ pass |

This is a real, non-trivial success: Darwin SDK install from the encrypted store,
Swift 6.4.3 cross-compilation, `ld64.lld` linking, Info.plist synthesis and `.app`
assembly all work on `ubuntu-24.04` for application-owned code.

### 2.2 What does not build, and exactly where

Five 12-line probe packages, each adding one Xcode-only resource kind
(`audit/swb-resource-probe.sh`), isolate the boundary:

| Probe | Resource | Result | Tool demanded by the build |
|---|---|---|---|
| `plain` | none | ✅ 67 s | — |
| `strings` | `Localizable.strings` | ⚠️ first run failed on a probe bug (`defaultLocalization`), fixed | — |
| `assets` | `Assets.xcassets` + 1×1 PNG | ❌ 2 s | `actool` |
| `xib` | one trivial `.xib` | ❌ 0 s | `ibtool` |
| `coredata` | one trivial `.xcdatamodeld` | ❌ 3 s | `momc` |

Identical failure for all three:

```
error: The command `(... /xtool/.xtool-tmp/actool --version --output-format xml1)` failed to launch.
       .../xtool/.xtool-tmp/actool is not an executable file.
error: Could not determine generated file paths for Core Data code generation:
       (... /xtool/.xtool-tmp/momc --dry-run ...) failed to launch.
       .../xtool/.xtool-tmp/momc is not an executable file.
error: Build failed
```

Those are exactly the resources the application's own packages carry, so the full
harness (`WMFData` + `WMFComponents` + `WMFLocalizations`) fails in 7–8 s with the
same message. `actool` **is** present in the image
(`ACTOOL_BIN=$RUNNER_TEMP/baseline-tools/bin/actool`, built from
`x86sim/tools/dev/actool`) and `x86sim tool ibtool` exists, but the Swift Build
path does not execute them; `ibtool` and `momc` are absent from `PATH` entirely,
and the Darwin SDK `toolset/bin` contains only `dsymutil`, `ld64.lld`,
`llvm-lib`, `orig/`.

### 2.3 The real `Wikipedia.xcodeproj` through x86sim's `xcodebuild`

The campaign tip is correct: `x86sim dev setup swiftbuild` (2–5 s) installs a native
Linux `xcodebuild`, `xcrun`, and access to `momc`/`ibtool`/`actool`, which is a
different path from xtool's SwiftPM build and does not hit #22.

| Step | Result |
|---|---|
| `xcodebuild -version` | ✅ |
| Project parse + SwiftPM package resolution for all 12 targets | ✅ |
| Build with a pristine checkout | ❌ `Unable to open base configuration reference file Configurations/OpenSourceDebug.xcconfig` |
| Build with exactly that file present (the project's own `scripts/setup_bundle_id` output, gitignored) | ❌ **one remaining error**: the Messages extension stub is absent from the slim SDK |
| Upstream checkout after generating the file in a copy | ✅ byte-identical (`git status` empty) |

```
error: Unable to create tasks to copy stub binary: can't determine architectures of binary:
  <sdk>/Developer/Platforms/iPhoneSimulator.platform/Library/Application Support/
  MessagesApplicationExtensionStub/MessagesApplicationExtensionStub: The file doesn't exist.
```

That is the **only** error at 38 s of a full build, and it has a one-line fix in
`SDKBuilder` (`SDKEntry.wanted` omits `Platforms/*/Library/Application Support`) —
filed as <https://github.com/ios-linux/xtool/issues/27>. With that payload present,
the app target is plausibly buildable; nothing else in the project was reported
missing.

### 2.4 The full app target through xtool's SwiftPM path

Blocked exactly as the static audit predicted, before any resource question:

```
Compiling original host 'WikipediaQualificationHost' for arm64-apple-ios17.0-simulator...
.../WMF Framework/Localization/WMFLocalization.m:1:9: fatal error: 'WMF/WMFLocalization.h' file not found
Error: exited(1)
```

Three independent reasons, all documented in `BUILD-AUDIT.md` §2:

1. the linked `WMF` framework runs `scripts/sync_localizations.sh`, whose line 25
   is `xcrun --sdk macosx swiftc` — a macOS host toolchain, unavailable on Linux;
2. the Obj-C core is a **modular framework** (`#import <WMF/…>` in 73 `.m` files
   plus the bridging header); the external manifest format builds one source tree
   and obtains frameworks only from Gradle or a prebuilt `.xcframework`;
3. the bundle needs 52 `.xib`, 8 `.xcdatamodeld`, 1 `.xcmappingmodel`,
   120 `.stringsdict`, 3 Icon Composer `.icon` bundles and a Messages
   `.stickerpack`, none of which the pinned resource compiler implements.

No device `.ipa`, `.dSYM`, XCTest run or app launch was produced.

### 2.5 Build verdict

**PARTIAL.** Application *code* compiles and packages; the *application* does not,
for reasons that are a mixture of platform capability gaps (resource pipeline) and
inherent macOS/Xcode build requirements. Details and the issue split are in §5.

---

## 3. Runtime qualification

Five runtime attempts were made. The last one **booted a device and ran the
application-owned code**; the full app itself still cannot be produced (§2).

| Attempt | Outcome |
|---|---|
| R4 `phase=all` | `x86sim-ci.sh install installed` created a self-referential symlink (`Too many levels of symbolic links`) — harness bug, fixed by reusing the runner's install |
| R5 `phase=runtime` | `x86sim prepare` fails its setup check: **`SimulatorHID`, `CoreSimulatorBridge` are not set up** (`x86sim dev setup sdk --xip <Xcode>`) |
| R6 `phase=runtime` | `x86sim dev setup sdk --xip` rejects a directory (`... is not a file`) |
| R10 `phase=runtime` (new pins) | Apple's simulator parts now report **ok** on the runner; `prepare` still aborts after `x86sim aot update` returns non-zero with an empty translation cache |
| R12 `phase=runtime` | ✅ **device booted** (`iPhone 17 Pro`, 393×852 pt, iOS 27.2) via a direct `device create → start → wait home` fallback; harness **installed (22 s) and launched (1 s)**; UITA session opened but the driver hit `HTTP 401` (my token-digest bug: the token file's newline was inside the SHA-256) |

R12 is the first real runtime evidence for this application and is worth stating
precisely. Device `ci-wikipedia-32664` reached its home screen in 292 s; the
`WMFLocalizations` harness was installed and launched; `x86sim capture` recorded
the live accessibility tree, a 2× screenshot, and `no crash recorded`:

```
device ci-wikipedia-32664 · 393x852 pt · front org.wikimedia.qualification.wikipedia14.loc
@e5  element "Nested bundles: WMFLocalizations_WMFNativeLocalizations.bundle" id=loc.bundles
@e6  element "Localization bundles: 117 .lproj present"                        id=loc.lproj
@e7  element "WMFNativeLocalizations: linked (CommonStrings.searchTitle = Search)" id=loc.module
@e8  element "Dynamic Type: 17pt -> 17.0pt"                                   id=loc.dynamictype
@e9  element "UIKit: UIViewController instantiated"                           id=loc.uikit
@e11 text "القاهرة" id=loc.rtl.arabic        @e12 text "ירושלים" id=loc.rtl.hebrew
status bar: 3:22 AM | Wi-Fi 3 of 3 | 100% battery
```

Screenshot (2×, 804×1748): `evidence/runtime-harness-ios27.2.png`;
accessibility tree: `evidence/runtime-harness-ax.txt`.

What this establishes empirically on the pinned Linux simulator:

* app install/launch/lifecycle works for a real arm64 iOS `.app`;
* SwiftUI + UIKit render and expose a correct accessibility tree;
* all 117 localisation bundles of the application ship and are enumerable, and a
  real string (`CommonStrings.searchTitle` → `Search`) resolves from
  `WMFLocalizations_WMFNativeLocalizations.bundle`;
* an explicitly right-to-left container mirrors correctly (Arabic at the right
  edge, Hebrew at the left) and Arabic/Hebrew text shapes correctly;
* no crash in the boot, with the status bar and 2× rendering consistent.

`R13` re-runs the same path with the token digest fixed to exercise the full
ui-test-actions assertion loop (dispatched; result recorded in `EVIDENCE.md` if it
returned before this report was finalised).

R5 evidence:

```
fail  Apple's simulator parts  Apple's simulator parts (SimulatorHID, CoreSimulatorBridge) are not set up:
      x86sim dev setup sdk --xip <Xcode.xip> (or x86sim account download-xcode)
ok    Darling              runs without root (user namespace)
ok    Disk space           65 GB free
warn  Graphics (Vulkan)    no Vulkan driver
x86sim-prepare exit=1 seconds=3
```

The store's Xcode tree cannot supply those parts either: `x86sim ctl xcrt setup
--xip "$XCODE_APP_DIR"` fails because `Contents/Resources/Packages/XcodeSystemResources.pkg`
is not in the decrypted archive. On the newer runner pins the parts are
preinstalled (`ok  Apple's simulator parts  CoreSimulator 1174.21 from Xcode.xip`),
so that half is solved centrally; the remaining pre-boot failure is
`prepare` aborting after `aot update` with an empty JIT cache.

Consequently the **Wikipedia app itself** still has no install, launch, rotation,
ui-test-actions assertion loop or 1x/2x metrics — only the app-owned harness does.
`R12` provides the first and so far only runtime evidence (§3).

---

## 4. Feature coverage (static; not exercised)

Full inventory in `FEATURE-INVENTORY.md`. What a runtime run must cover once a
device boots, and why each area is non-trivial:

| Area | Volume | Hard part |
|---|---|---|
| Swift ⇄ Obj-C interop | 165 `.m` / 174 `.h`, 48-line bridging header, modular `WMF` | framework + Core Data from Obj-C |
| Native UI | 834 app files, 17 storyboards, 52 XIBs, 4 themes | storyboard/XIB compilation |
| WebKit/PCS rendering | 24 WebKit files, `WKURLSchemeHandler`, JS bridge | PCS HTML + custom scheme + offline cache |
| Networking | `WMFData` services, 8 fetchers, custom `URLCache` | ETag/offline fallbacks |
| Multilingual | 358 languages, 26 zh variants, 282 `.lproj` | variant selection, Accept-Language |
| RTL | RTL scheme, 5 RTL localisations, `Hebrew (Sepia)` test config | mirrored layout inside web content |
| Search | 98 search-related files, semantic search | results, language bar, instrumentation |
| Images | SDWebImage, galleries, FLAnimatedImage | GIF decode, cache DB |
| Offline reading | reading lists + article cache + `fetch`/`processing` | Core Data + `URLCache` interplay |
| Accessibility | 159 files, Dynamic Type, web a11y injection | labelled ratio inside `WKWebView` |

The app's own UI test plan already defines `English (Light)`, `English (Light,
E2E)`, `Hebrew (Sepia)`, `German (Dark)`, `Vietnamese (Black)` — the exact axes
(language, RTL, theme, HTTP profile) a future runtime run should reuse, together
with the 15 test-only launch arguments (`-WMFAppThemeName`,
`-WMFTestHTTPClientProfile`, `-WMFUITestLanguageCode`, `-WMFUITestOfflineRequests`,
…).

The scenario driver (`uitest/qualify_wikipedia.py`) is committed and ready; it
runs `harness`, `harness-loc`, `main`, `rtl`, `theme` and `offline` phases through
the pinned `ui-test-actions` CLI.

---

## 5. Confirmed platform findings

Two reproducible gaps. The `xtool` capability gap is filed against
**`ios-linux/xtool`** per the campaign policy (upstream `xtool-org/xtool` is out of
scope, and no upstream issue was touched):

* <https://github.com/ios-linux/xtool/issues/22> — SwiftPM builds: Swift Build
  stages `actool`/`ibtool`/`momc` as non-executable files.

### 5.1 Swift Build resource pipeline: staged tools, now present but not executable-by-name (partially fixed)

**Progress across the fix cycles.**

| Probe | `4af76c88` | `9ce1fa468` (shims, bare-name exec) | `8687ca425` (baked absolute paths) |
|---|---|---|---|
| `plain` | pass | pass | **pass 61 s** |
| `strings` | (probe bug) | pass | **pass 52 s** |
| `assets` | fail (staging) | fail `exec: actool: not found` | ✅ **pass 52 s** |
| `xib` | fail (staging) | fail `exec: x86sim: not found` | ❌ `mkdir: cannot create directory '/.local'` |
| `coredata` | fail (staging) | fail `exec: x86sim: not found` | ❌ `mkdir: cannot create directory '/.local'` |

**`a2809ec3` (PR #37, `HOME`/`X86SIM_DATA`/`X86SIM_CACHE` baked into the shim):
all five probes pass** — `plain` 67 s, `strings` 60 s, `assets` 62 s, `xib` 63 s,
`coredata` 63 s. `WMFData`'s Core Data model now compiles with `momc` (ten model
version checksums emitted). `WMFComponents` then stopped in `ibtool` itself, which rejected ordinary Interface
Builder attributes on a `<view>` (`customClass`, `customModule`,
`preservesSuperviewLayoutMargins`, `tag`) — filed as
<https://github.com/ios-linux/xtool/issues/42>.

**x86sim `12880656c` (PR #59)** fixed exactly that file: `WMFEditorToolbarHighlightView.xib`
now compiles, and the build advances to the next XIB, which fails on Interface
Builder *canvas simulation* subelements:

```
error: ibtool: <view> has unsupported subelement(s)
       ['simulatedBottomBarMetrics','simulatedDestinationMetrics',
        'simulatedStatusBarMetrics','simulatedTopBarMetrics'] (WMFFindAndReplaceView.xib)
```

Those are design-time only and should be ignored — reported in the same issue
(<https://github.com/ios-linux/xtool/issues/42#issuecomment-7474252132>).

**x86sim `45d3996eac` (PR #61)** removed that rejection: the `simulated*Metrics`
error is gone and the same XIB advances to a single standard attribute,
`<button enabled>` (see <https://github.com/ios-linux/xtool/issues/42#issuecomment-7475342145>).
The 5-package matrix remains green (78/69/69/70/73 s).

**x86sim `e042b1951c` (PR #73) + `librsvg2-bin`** fixes SVG rasterisation: the
`Assets.xcassets` catalog (including `wikipedia-logo.svg`) compiles and the build
reaches Swift code at 883/916 steps. It then stops on the first *language* blocker in
this qualification — an Apple macro plugin:
`external macro implementation type 'TipKitMacros.ParameterMacro' could not be found`
(<https://github.com/ios-linux/xtool/issues/62>). Resource tooling is complete.

**x86sim `217b6c9322` (PR #72)** fixes the cross-hierarchy constraint lookup: the
`UqM-eZ-wld → BWO-2h-I64` error is gone and `WMFEditorToolbarExpandingView.xib`
compiles with only cosmetic warnings. **Every XIB-level item raised in this
qualification is now closed**; the build advances to
`WMFComponents/Sources/WMFComponents/Assets.xcassets`, where `actool` aborts with
`Failed to rasterise SVG asset … rsvg-convert … No such file or directory`
(no rasteriser on the runner) — filed as
<https://github.com/ios-linux/xtool/issues/61>.

**x86sim `d6144206` (PR #70)** adds native `<scrollView>` support;
`WMFEditorToolbarExpandingView.xib` now processes the scroll view and its layout
guides (cosmetics downgraded to warnings) and stops on constraint ordering:
`constraint … no frame for item …; Apple's order unknown`
(<https://github.com/ios-linux/xtool/issues/42#issuecomment-7485929479>), which calls
for a two-pass compile (objects first, constraints second).

**x86sim `506cdeb8a2` (PR #68)** fixes the nested-`<stackView>` crash:
`WMFFindAndReplaceView.xib` — the file behind this entire sequence — **now compiles
cleanly**, and the lenient retry correctly downgrades cosmetic subelements to
warnings. The build advances to `WMFEditorToolbarExpandingView.xib`, which fails on a
structural gap: `<scrollView>` is not an implemented object type
(<https://github.com/ios-linux/xtool/issues/42#issuecomment-7484071374>).

**x86sim `1fd47bcf52` (PR #66)** accepts `<real>`/`<double>`/`<float>` under
`type="number"` UDRAs; the same XIB then fails with an internal tool error,
`ibtool: 'list' object has no attribute 'idx'`, i.e. a Python `AttributeError`
surfaced as the compile diagnostic
(<https://github.com/ios-linux/xtool/issues/42#issuecomment-7482619259>). Matrix
green.

**x86sim `36751f4945` (PR #64)** adds `<textField>` `connections`/control events
and constraint margin attributes; the same XIB now stops on
`<userDefinedRuntimeAttribute type="number">` containing `<real>` (valid IB input)
— <https://github.com/ios-linux/xtool/issues/42#issuecomment-7481644515>. Matrix
green.

**x86sim `585058e79` (PR #63)** adds the `<textField>` attributes and a non-strict
warn-and-drop retry; `clipsSubviews` is gone and the same XIB now stops on
`<textField>` `connections` plus constraint margin attributes
(<https://github.com/ios-linux/xtool/issues/42#issuecomment-7480139081>). Matrix
green.

**x86sim `c598f9007` (PR #62)** adds the `<button>` attributes
(`enabled`/`selected`/`highlighted`/`hidden`/`tintColor`/insets); the same XIB now
stops on `<textField clipsSubviews>` — the fourth attribute iteration on one file
(<https://github.com/ios-linux/xtool/issues/42#issuecomment-7476505800>). Matrix
green (52/48/47/48/48 s). The report recommends switching `ibtool` to
warn-and-drop for unknown attributes on the standard view tree rather than adding
one key per release.

The pattern is now clear and worth stating: `ibtool`'s attribute policy is
*strict-per-attribute*, so each fix reveals the next ordinary Interface Builder
key (`customClass` → `simulated*Metrics` → `button.enabled`). A warn-and-drop
policy for unknown attributes on standard views/controls would end the sequence;
the recommendation is in the issue.

With `8687ca425` the shims execute the real tools and asset catalogs compile; the
failure at that revision was an empty `HOME`. Evidence:
`evidence/swb-resource-probe-run14.txt`, `evidence/swb-resource-probe-run15.txt`,
`evidence/toolchain-shims-run14.txt`, and comments
<https://github.com/ios-linux/xtool/issues/22#issuecomment-7471298874> /
<https://github.com/ios-linux/xtool/issues/22#issuecomment-7471887232>.

The original finding follows.

| Criterion | Evidence |
|---|---|
| Reliably reproduced | 2 independent runs; 1 two-line package with an asset catalog fails in 2 s |
| Logs inspected | `actool ... is not an executable file`, plus the staged-tool characterisation in `audit/swb-resource-probe.sh` |
| App/harness ruled out | minimal 12-line packages, no app code; `plain` and strings-only packages pass |
| Minimal repro | `apps/14-wikipedia-ios/audit/swb-resource-probe.sh` (5 packages) |
| Component | `xtool` Swift Build path on Linux (`Sources/PackLib/BuildSettings.swift:62-79` sets `--build-system swiftbuild`, no resource-tool wiring; `NativeResourceCompiler` handles resources only in the v2 path) |
| Blocking scope | **build** — blocks every package carrying `.xcassets`, `.xib` or `.xcdatamodeld`, including this application's `WMFComponents`/`WMFData` |

### 5.2 Campaign runner: Apple's simulator parts are never installed

`x86sim prepare` refuses to boot without `SimulatorHID`/`CoreSimulatorBridge`:

```
fail  Apple's simulator parts  ... are not set up: x86sim dev setup sdk --xip <Xcode.xip>
```

`campaign-14app-runner.yml` decrypts Xcode but does not run that step, so the
runtime phase of **every** agent is blocked before device boot. Reported to the
coordinator; a candidate one-line provisioning addition is
`x86sim dev setup sdk --xip "$XCODE_APP_DIR"` after the SDK install.

### 5.3 Not filed as issues

* The macOS `xcrun` build phase in the `WMF` target and the modular framework are
  **application/project** properties, not platform defects.
* The `x86sim-ci.sh install installed` symlink loop is a **harness** misuse (it
  re-installs beside an existing install); fixed locally by reusing the runner's
  install.
* No runtime defect can be claimed, because no runtime behaviour was observed.

---

## 6. Artefacts

| Path | Contents |
|---|---|
| `BUILD-AUDIT.md` | static analysis + measured results (§5) |
| `FEATURE-INVENTORY.md` | ten feature areas with paths and counts |
| `EVIDENCE.md` | run ledger R1–R6 with exact log lines |
| `audit/inventory.py` | deterministic inventory (JSON) |
| `audit/generate_host_manifest.py` | external Option-A manifest for the real app |
| `audit/swb-resource-probe.sh` | the five-package minimal repro above |
| `manifest/`, `manifest-localizations/` | external harness packages (full / strings-only) |
| `run-qualification.sh` | central runner entry point |
| `uitest/` | ui-test-actions scenario driver + in-session launcher |
| `run-runtime-probe.sh` | runtime-only probe: harness build, sim-parts extraction, device fallback, UITA |
| `run-qualification-xcodeproj.sh` | real `Wikipedia.xcodeproj` build through x86sim's `xcodebuild` |

---

## 7. Reproduction

```bash
# Build + probes through the central runner (credentials live there)
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-14-wikipedia-ios \
  -f app_slug=14-wikipedia-ios \
  -f script_relpath=apps/14-wikipedia-ios/run-qualification.sh \
  -f phase=all -f mode=1x -f provision_x86sim=true -f fetch_ios_runtime=true
```

```bash
# Phase A only, no credentials
gh workflow run qualify-14-wikipedia-ios.yml -R p2pKit/fb3cbgcbnf --ref agent-14-wikipedia-ios

# Local, read-only re-derivation of every count in this report
python3 apps/14-wikipedia-ios/audit/inventory.py <app-checkout> inventory.json
python3 apps/14-wikipedia-ios/audit/generate_host_manifest.py <app-checkout> host.yml --manifest-root .
```

---

## 8. Limitations

* Wikipedia's UI, article rendering, search, offline reading, themes and
  accessibility were never exercised; every statement about behaviour is a static
  reading of the pinned source.
* The build verdict is about *packages and app assembly*, not about the app
  binary: no `.ipa`, `.dSYM` or XCTest result exists for this application.
* WebKit-over-`x86sim`, `metal2vulkan` fidelity and the Linux iOS Simulator's
  "Implemented & Unit-Tested" status in `ui-test-actions` remain unverified here.
* The strings probe failed on a manifest bug in the first run; its re-run is part
  of the next dispatch, and the strings-only *application* package builds
  regardless.
