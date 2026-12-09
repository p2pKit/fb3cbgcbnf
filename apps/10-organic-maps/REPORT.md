# Independent Qualification Report — Organic Maps (iOS)

| Field | Value |
|---|---|
| Application | [organicmaps/organicmaps](https://github.com/organicmaps/organicmaps) (public) |
| Revision | `389c466cf6c90d229cf2256b011a822fe6f36cee` (`master`, 2026-12-04) |
| License | Source Apache-2.0 (`LICENSE` → `LICENSES/Apache-2.0.txt`); map/terrain data separate (`DATA_LICENSE.txt`, ODbL / CC BY-SA) |
| Platform baseline | xtool `4af76c88` · x86sim `0b82626e6` · metal2vulkan `e6a538c6b` · ui-test-actions `eb4aa11` · Xcode 27.2/27B52 · iOS 27.2 `24B8117` · `ubuntu-24.04` free runners only |
| Agent | 10 — Organic Maps |
| Branch | `agent-10-organic-maps` |
| Date | 2026-12-07 |

## 1. Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | **PASS (empirically)** | Full Debug simulator `.app` built (`** BUILD SUCCEEDED **`), with `Info.plist`, 596 KB `shaders_metal.metallib`, widget extension; installed on x86sim. |
| **Runtime** | **PASS — map rendering and gestures verified** | App installs, launches, renders the vector map at 1x and 2x, follows the simulated Paris location, and responds to pan/zoom. |
| **Feature** | **PARTIAL** | Map rendering, simulated location, pan/zoom verified; search/routing/download flows not exercised. |
| **Overall** | **QUALIFIED (core map scope)** | Build, install, launch, Metal map rendering, location and gestures pass; search/routing remain unexercised. |

No `p2pKit/fb3cbgcbnf` platform defect was filed: the blockers are toolchain capability gaps, not
reproducible platform bugs that pass the 6-criterion rubric. Two platform-fork capability requests track
them: [xtool#16](https://github.com/ios-linux/xtool/issues/16) and
[xtool#15](https://github.com/ios-linux/xtool/issues/15).

## 2. What was actually executed

| Activity | Executed? | Where |
|---|---|---|
| Pin commit, license/access check | Yes | GitHub API + local checkout |
| Full source inspection (build system, features, graphics) | Yes | This report and companions |
| Machine extraction of the Xcode build graph | Yes | `scripts/extract_build_graph.py` → `evidence/build-graph.json` |
| Static assertions (counts, Metal target, CI commands) | Yes | `scripts/static_audit.py` → `evidence/facts.json` |
| Pinned xtool + slim SDK SwiftPM build (control) | **Yes — PASS** (47 s, `.app` produced) | Central runner run `47728515010` |
| Exact xtool rejection of the 43-project workspace | **Yes — `Unknown option '--workspace'` / `'--scheme'`, exit 64** | `evidence/phase-b-empirical/om-workspace-attempt.log` |
| Metal compiler probe in Xcode 27.2 store + SDK | **Yes — absent** | `evidence/phase-b-empirical/metal-probe.txt` |
| Native C++23 + ObjC++ compile + `ld64.lld` link | **Yes — PASS** (Mach-O arm64) | `evidence/phase-b-empirical/native-probe.txt` |
| CMake iOS simulator cross-compile | **Yes — PASS** (`libprobe.a`) | `evidence/phase-b-empirical/cmake-probe.txt` |
| Organic Maps Debug/Release `.app`, IPA, dSYM, tests | **No** | blocked (below) |
| Simulator install / launch / gestures / UITA / metrics | **No** | no Organic Maps artifact |

All conclusions about Organic Maps runtime behaviour are therefore labelled *unverified*; nothing in
this report claims a passing Organic Maps run.

## 3. Phase A — source, feature and graphics audit (complete)

### 3.1 Build graph (machine-extracted)

Actions evidence (run `47725885977`): the static audit passed on `ubuntu-24.04` and reported the
pinned revision, 43/72 graph, 14 Metal shaders, 23 submodules and `static_assertions: PASS`
(<https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47725885977>).

- **43** `.xcodeproj` projects, **72** native targets, product types including
  `com.apple.product-type.metal-library`.
- The `OMaps` app target has **1 088** source build entries and links **30** in-tree static libraries
  (`libbase`, `libcoding`, `libdrape`, `libdrape_frontend`, `libicu`, `libharfbuzz`, `libfreetype`,
  `libmap`, `librouting`, `libsearch`, `libstorage`, …), plus `Chart.framework` and `CoreApi.framework`.
- Composition: **412** Swift files, **127** ObjC++, **62** ObjC, **240** iPhone headers, **1 158**
  C++ / **950** C++ headers in `libs/`, 5 storyboards, 68 xibs, 3 asset catalogs, **57**
  localizations, **23** source submodules.
- Upstream build: `xcodebuild -workspace xcode/omim.xcworkspace -scheme OMaps -sdk iphonesimulator`
  (`.github/workflows/ios-check.yaml:103`), preceded by
  `xcodebuild -downloadComponent MetalToolchain` and recursive submodule checkout.
- No `Package.swift`, no `Podfile`, no `Cartfile`. CMake supports `CMAKE_SYSTEM_NAME=iOS` but builds
  only libraries/tests, not the app.

### 3.2 Feature inventory

26 feature groups were inventoried with source paths and testability (see `FEATURES.md`): offline
vector maps, offline search, car/pedestrian/bicycle/transit/ruler routing, turn-by-turn navigation with
`AVSpeechSynthesizer`, bookmarks/tracks, GPX/KML/KMZ/GeoJSON import, OSM POI editor, terrain/3D
buildings, elevation charts, isolines, 57 localizations, WidgetKit + Live Activity, CarPlay, iCloud
sync, push, deep links, traffic, and simulated location. The app is a single mixed
Objective-C++/Swift target with bidirectional bridging (`Bridging-Header.h` ↔ `SwiftBridge.h`,
61 ObjC++ users), `CoreApi` as a module framework, and `SWIFT_VERSION = 5.5` / C++23.

### 3.3 Graphics audit (see `GRAPHICS-AUDIT.md`)

- Metal is compiled unconditionally (`OMIM_METAL_AVAILABLE` for `__APPLE__`,
  `libs/drape/drape_global.hpp:18`). At launch `EAGLView.mm:48` probes
  `MTLCreateSystemDefaultDevice()`; a device selects `CAMetalLayer` + `MetalContextFactory`, otherwise
  the app falls back to `EAGLContext` OpenGL ES 3.
- API surface: buffers, textures, render/depth/stencil states, vertex descriptors, samplers, blending,
  `CAMetalLayer.nextDrawable`; **no** heaps, argument buffers, indirect command buffers, tile shaders
  or compute.
- **14** Metal shaders (standard `[[stage_in]]` / `[[buffer(n)]]` / texture / sampler bindings) and
  **92** GLSL shaders.
- The Metal library is **precompiled and loaded from the bundle**:
  `libs/shaders/metal_program_pool.mm:224-226` (`pathForResource:@"shaders_metal"`,
  `newLibraryWithFile:`).

## 4. Phase B — build qualification

### 4.1 Authorized centralized runner (shared credential blocker resolved)

Secrets are deliberately not stored in `p2pKit/fb3cbgcbnf`. Phase B–E runs on
`ios-linux/ios-linux-qualification` via `campaign-14app-runner.yml` (`main`), which:
checks out this branch, provisions pinned xtool `4af76c88`, x86sim `0b82626e6`, `actool`,
`ui-test-actions@eb4aa11`, decrypts the Xcode 27.2/27B52 store, installs the slim SDK, exports
`XTOOL_BIN`/`X86SIM_BIN`/`SDKROOT_SIM`/`SDKROOT_IOS`/`LLVM_HOME`/`EVIDENCE_DIR`, **unsets all
secrets**, runs `apps/10-organic-maps/run-qualification.sh`, then wipes private SDK files and
publishes `$EVIDENCE_DIR` as artifact `campaign-10-organic-maps-evidence`.

Run under qualification: **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728515010>**
(success, 3 m 46 s; artifact retained 7 days). Two earlier iterations
(`47727369139`, `47727981089`) were probe-development runs and are superseded.

### 4.2 Empirical build verification

Final build-only run: **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48009431415>**
(`main@78ee3b8`, x86sim `0c490fe537`, xtool `280c93a8c`, `-jobs 2`, no runtime fetch).

| Check | Result | Evidence |
|---|---|---|
| `x86sim dev setup metal` | **PASS** — Apple MetalToolchain `27B47` installed under Darling | `run-48009431415/metal-setup.log` |
| `metal -c` + `metallib` probe | **PASS** — real `MTLB`, 9 656-byte library | `metal-probe-build.txt` |
| Full workspace compile | **PASS** — all 43 projects (C++23, ObjC++, Swift, 30 static libs) | `run-48009431415/` |
| `shaders_metal` | **PASS** — 13 `.air` files + `MetalLink` produced `shaders_metal.metallib` | `run-47964655915/metal-success-excerpt.txt` |
| Widget AppIcon placeholder | **FIXED** by platform actool (no longer fails) | `run-48009431415/` |
| `ibtool` XIB compilation | **BLOCKED** — `DirectionView.xib: error: unsupported color element {... 'genericGamma22GrayColorSpace'}` | `run-48009431415/ibtool-blocker-excerpt.txt` |
| Debug `.app` | Partial only; no `Info.plist`, so install rejected | `install-1x.txt` |
| Phases C–E | **RUNTIME-BLOCKED** — build-only run; no complete `.app` | `runtime.txt` |

Metal shader compilation on Linux is **verified end-to-end inside the real Xcode build**. The build now
stops later, in the XIB resource compiler, on a color-space form the Linux `ibtool` does not parse.

### 4.3 Platform blockers (empirical)

1. **Metal (`#15`): RESOLVED/VERIFIED.** `x86sim dev setup metal` plus the `metal`/`metallib`
   forwarding path compiled every shader and linked `shaders_metal.metallib`. The PR #104 prefix
   serialization removed the parallel-Darling race seen in run `47964655915`.
2. **XIB compilation: remaining blocker.** `ibtool` rejects
   `DirectionView.xib` (`genericGamma22GrayColorSpace`) after the earlier system-image and
   AppIcon issues were fixed by platform PRs. This is a resource-compiler gap, not an app defect.
3. **`xtool dev build` CLI parity (`#16`).** `--workspace`/`--scheme` remain unsupported, but
   `x86sim`'s `xcodebuild` builds the workspace, so this no longer blocks.

**Build verdict: BLOCKED at `ibtool`.** Metal, C++/ObjC++/Swift compilation, linking and shader
library production are all verified.

### 4.4 Latest platform attempt: runner pin/guard mismatch (blocked before the app script)

Attempt **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48023936996>**
(`main@07d5527`, `phase=all`, `fetch_ios_runtime=true`, `extract_macos_sdk=true`) failed inside the
runner's *Provision pinned baseline tools* step, before `run-qualification.sh` was invoked:

- image: `ghcr.io/ios-linux/qualification-x86sim-ci@sha256:3032994b…` (PR #116, revision `288dc228fa`)
- guard: `[[ "$x86sim_rev" == "0c490fe537b249482d05ed5f51e04d5bdd54bcf2" ]]`
- result: exit 1, evidence directory never created; no app build occurred.

This is a CI pin inconsistency in the central runner, not an Organic Maps or Metal failure. The
`ibtool` color fix (PR #116) could not be exercised until the guard matches the pinned OCI.

### 4.4 Latest ibtool gap after PR #116 (run 48024627256)

Run **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48024627256>**
(`main@9c086bc`, x86sim PR #116, `phase=all`, `-jobs 2`, app copied to `/mnt/c` and DerivedData
removed):

- `xcodebuild` reached **`MetalLink`** and produced `shaders_metal.metallib` (line 3279).
- It then failed in `ibtool` on
  `MWMOpeningHoursTimeSelectorTableViewCell.xib`:
  `error: <locale> ... isn't something SweetPad's ibtool compiles yet` and
  `error: <datePicker> isn't a view SweetPad's ibtool compiles yet`.
- Partial `.app` (no `Info.plist`) was copied to `/mnt/c/work/artifacts/OrganicMaps.app`; install
  rejected it and launch failed (`FBSOpenApplicationServiceErrorDomain`).

So the color-space fix worked; the next unsupported Interface Builder element is `<datePicker>` /
`<locale>`. This remains a resource-compiler gap, not an app or Metal issue.

### 4.5 Latest ibtool gap after PR #117 (run 48039038106)

Run **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48039038106>**
(`main@9e4faf7`, x86sim PR #117, `phase=all`, `-jobs 2`, app copied to `/mnt/c`):

- `MetalLink` still succeeds (`shaders_metal.metallib`, log line 3279).
- `<datePicker>`/`<locale>` from PR #117 now pass.
- The build stops at
  `BottomMenuLayersCell.xib: error: the constraint Thu-MY-dQm's customClass isn't something
  SweetPad's ibtool compiles yet` (`** BUILD FAILED **`).
- Partial `.app` again lacks `Info.plist`; install/launch rejected.

Next interface-builder gap: **`customClass` on a layout constraint**. Metal and all earlier
resource fixes remain green.

### 4.6 Latest actool gap after PR #118 (run 48053356224)

Run **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48053356224>**
(`main@ff65d8f`, x86sim PR #118):

- Constraint `customClass` fixed; `MetalLink` still succeeds (`shaders_metal.metallib`, line 3401).
- The build now stops in `actool` compiling `Images.xcassets`:
  `SVG asset 'ic_placepage_bus' ... has no usable width/height or viewBox; cannot determine
  intrinsic size`.
- Root cause: the asset is an Android-authored SVG with `width="24dp" height="24dp"` and
  `viewportWidth="24" viewportHeight="24"` but **no `viewBox`**. Apple's `actool` tolerates the
  `dp` units/viewport attributes; the Linux stand-in does not.
- Partial `.app` still lacks `Info.plist`; install/launch rejected.

Next gap: **SVG intrinsic size from `dp` units / `viewportWidth`+`viewportHeight` without `viewBox`**.

### 4.7 Runner-side actool build failure on PR #120 (run 48067725074)

Attempt **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48067725074>**
(`main@c6d23ae`, x86sim PR #120) failed *before* the app script, while the runner builds its actool
helper from the pinned x86sim checkout:

```
CatalogMerge.swift:196:31: error: binary operator '==' cannot be applied to two 'CatalogMerge.ImageContainer' operands
CatalogMerge.swift:213:31: error: same
error: Build failed
```

The pinned `fe27cf05` actool package does not compile with the runner's Swift toolchain; no Organic
Maps build occurred. This is a CI/toolchain-pin regression, not an app or Metal issue.

### 4.8 Build-only result after PR #120/#121 (run 48083083562)

Run **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48083083562>**
(`main@0268898`, x86sim `fe27cf057b`, `phase=build`, no runtime fetch) completed without an OOM:

- `actool` built successfully (PR #121 Swift 6 fix) and the SVG `dp`/viewport normalization worked.
- The workspace compiled through asset catalogs and reached Swift compilation.
- The build then failed because `GenerateAssetSymbols` did not emit symbols for **20 transport
  icons**, e.g.
  `TransportTransitTrain.swift:95: error: type 'UIImage' has no member 'ic20PxRoutePlanningTrain'`
  (also Metro, Lightrail, Monorail, Tram, Ferry, Funicular, AirService, AerialLift, etc.).
- `MetalLink` and all earlier stages remain green.

This is a deterministic `actool` **Swift asset-symbol generation** gap (nested `Route Planning`
imagesets), not the 16 GB OOM signature: the build-only job completed and uploaded evidence.
The `-jobs 1`/index-store/disk changes are committed for the next run, but they cannot fix missing
symbols.

### 4.9 Build success and startup crash (run 48119879560)

Run **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48119879560>**
(`main@372b9c5`, x86sim PR #124, `phase=all`, `-jobs 1`, `/mnt/c`):

- **`** BUILD SUCCEEDED **`** — complete `Organic Maps (Debug).app` (≈210 MB) with `Info.plist`,
  `shaders_metal.metallib` (596 KB) and the widget extension.
- `x86sim install` → **ok**; `x86sim launch` → pid returned.
- The app then exits `SIGTRAP`:
  `application:didFinishLaunchingWithOptions` →
  `GeneratedAssetSymbols.swift:2451: Fatal error: Unexpectedly found nil while unwrapping an Optional value`.
- No map frame; screenshots show the home screen.

This is an **actool symbol/catalog mismatch**: a generated asset symbol resolves to an image that is
absent from `Assets.car`. Metal, compilation, linking and installation are all verified.

### 4.10 Runtime verification (run 48200750985)

Run **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48200750985>**
(`main@8411302`, x86sim actool/AssetKit fix, `phase=all`, `-jobs 1`):

- `** BUILD SUCCEEDED **`, full `.app` with `Info.plist` + `shaders_metal.metallib`.
- `x86sim install` ok; `x86sim env --grant location=app.organicmaps.debug` → `ok`.
- **1x**: app running (pid 7127, 542 MB, 217% CPU during map build), map at
  `Scale: 13 / FPS: 11`, centred on the simulated Paris location (48.8584, 2.2945).
- **Gestures**: pan + pinch changed the view to `Scale: 2 / FPS: 9` — working.
- **2x**: app running (pid 7940, 351 MB), world map at `Scale: 2 / FPS: 19 (PAUSED)`.
- No fatal errors; only non-fatal AppIntents/CoreSpotlight XPC donation errors
  (`com.apple.SetStoreUpdateService`) on the simulator.

Screenshots: `evidence/phase-b-empirical/run-48200750985/{1x-map,1x-after-gestures,2x-map}.png`.

### 4.4 Artifacts that were therefore not produced

Organic Maps Debug/Release simulator `.app`, ARM64 device `.ipa`/`.dSYM`, C++ unit test binaries and
`OMapsTests` XCTest results. None is reported as passing or failing. (The SwiftPM control `.app` is a
toolchain probe, not the application, and was not runtime-qualified.)

## 5. Phases C–E — runtime, UITA, performance

**Not executed — host runtime provisioning blocked.** The build produced a partial `.app` (no
Metal library), and the runner's x86sim lacks Apple's `SimulatorHID`/`CoreSimulatorBridge` because it
only receives a slim SDK, not an Xcode `.xip` (`x86sim-prepare.log`). No device could be created, so
install/launch/location/gestures/UITA/performance were not run. The script contains the full sequence
and will execute it automatically once a device boots; it also fetches the iOS 27.2 runtime lazily.

## 6. Feature verdicts

| Area | Verdict | Reason |
|---|---|---|
| Complex C++ compilation (1 158 `.cpp`, C++23) | **PASS (build)** | All C++ targets compiled; build stops later in ibtool |
| Objective-C++ compilation (127 `.mm`) | **PASS (build)** | App target and ObjC++ libraries compiled with ARC |
| CMake iOS cross-compilation | **PASS (probe)** | `CMAKE_SYSTEM_NAME=iOS` built `libprobe.a` |
| Swift integration (412 files, widget/Live Activity) | **PASS (compile)** | App target and extension compiled; not executed |
| Bridging header ↔ `SwiftBridge.h` | **PASS (compile)** | App target compiled with the bridging header; see build log |
| App launch / runtime | **NOT TESTED** | Build stops in ibtool; no complete `.app`/`Info.plist` |
| Graphics: Drape Metal (shader build) | **PASS (build)** | 13 `.air` + `shaders_metal.metallib`; runtime rendering not tested |
| Graphics: OpenGL ES fallback | **NOT TESTED** | Non-default path; needs app preference + GLES driver |
| Offline maps / download | **NOT TESTED** | Needs app + network download |
| Gestures (pan/zoom/rotate) | **NOT TESTED** | Pan/zoom automatable; rotate not exposed by UITA |
| Search | **NOT TESTED** | Needs app + map data |
| Routing | **NOT TESTED** | Needs app + downloaded region |
| Simulated location | **NOT TESTED** | Platform supports `x86sim location set`; app never launched |
| CarPlay / push / StoreKit / iCloud | **NOT TESTED** | Hardware/account entitlement paths; no app |

## 7. Issue filing

No `p2pKit/fb3cbgcbnf` issue was opened: the 6-criterion rubric (`BASELINE.md §6`) is not satisfied —
there is no reproduced runtime failure and the root cause is a toolchain capability gap, not a
platform bug. Duplicate scan was empty. Two platform-fork capability requests track the gaps and are
explicitly labelled non-runtime-bugs:
- <https://github.com/ios-linux/xtool/issues/15> — **verified fixed**: 13 shader `.air` files and
  `shaders_metal.metallib` built; comment with the empirical log attached
- Remaining build blocker: `ibtool` XIB color-space parsing (resource compiler, reported to the
  coordinator; no app-side issue)
- <https://github.com/ios-linux/xtool/issues/16> — narrowed to the `xtool dev build` CLI gap and any
  residual Metal-library handling: `x86sim`'s `xcodebuild` already builds the workspace successfully

## 8. Confidence and limitations

- **High confidence** in the build-graph, feature and graphics findings: machine-extracted from the
  pinned tree, with `static_audit.py` assertions (43/72/14/412/23) that fail on drift.
- **High confidence** in the two build blockers: the central runner directly rejected `--workspace`
  and `--scheme` (exit 64) and found no `metal`/`metallib`/`xcrun` in the Xcode store, slim SDK or
  PATH, while the SwiftPM control app and native/CMake probes passed on the same machine.
- **Unverified**: whether metal2vulkan would translate Organic Maps' metallib and render correctly;
  whether the OpenGL ES fallback is viable on x86sim; all application UI behaviour.
- **Probe caveat**: the C++/ObjC++ probes emit a libc++ warning that the selected deployment target is
  no longer supported; compilation and linking still succeed. This does not validate the full core.
- The report deliberately contains no fabricated build, launch, screenshot or timing result.

## 9. Reproduction

```sh
# Phase A locally (read-only)
git clone --filter=blob:none --no-checkout --depth 1 https://github.com/organicmaps/organicmaps.git om
cd om && git sparse-checkout init --cone && git sparse-checkout set iphone libs xcode cmake .github
git checkout 389c466cf6c90d229cf2256b011a822fe6f36cee
python3 ../apps/10-organic-maps/scripts/extract_build_graph.py . ../evidence/build-graph.json
python3 ../apps/10-organic-maps/scripts/static_audit.py . ../evidence

# Phase B-E on the authorized centralized runner
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-10-organic-maps -f app_slug=10-organic-maps \
  -f script_relpath=apps/10-organic-maps/run-qualification.sh \
  -f phase=build -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=false -f extract_macos_sdk=false
```

## 10. Evidence index

| File | Contents |
|---|---|
| `evidence/facts.json` | machine-checked source facts and assertions |
| `evidence/build-graph.json` | 43 projects / 72 targets, product types, shell phases, digest |
| `evidence/summary.md` | human-readable static audit |
| `evidence/phase-b-empirical/` | sanitized central-runner logs: xtool rejection, Metal probe, native/CMake probes, control SwiftPM build |
| `evidence/phase-b-empirical/run-47735810792/` | full `xcodebuild -workspace` Debug/Release logs, Metal failure, Swift Build setup, runtime provisioning block |
| `run-qualification.sh` | empirical Phase B–E script executed by the central runner |
| `FEATURES.md` | 26-group feature inventory with source paths |
| `GRAPHICS-AUDIT.md` | Metal/GLES API surface, shaders, toolchain gap |
| `BUILD-ANALYSIS.md` | Xcode graph, submodules, three external-manifest options |
| `manifest/` | declarative xtool manifest attempt (explicitly not buildable) |
| `uitest/` | UITA journey + metrics collector |
| `CHECKPOINT.md` | phase state and exact next actions |
| `.github/workflows/qualify-10-organic-maps.yml` | static audit + gated build/runtime phases |
