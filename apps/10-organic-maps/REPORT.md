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
| **Build** | **BLOCKED — external prerequisite and platform capability** | Repository secrets absent (verified twice). Independently, the app requires Apple's Metal shader compiler and an Xcode-workspace build; the pinned toolchain provides neither. |
| **Runtime** | **NOT TESTED** | No `.app`/`.ipa` was produced; no install, launch or lifecycle was executed. |
| **Feature** | **NOT EXERCISED** | Feature inventory and a-priori testability recorded; gestures/search/routing/offline maps/simulated location remain unverified. |
| **Overall** | **NOT QUALIFIED — build blocked** | A build is a precondition for every runtime and feature claim; without it no compatibility statement can be made. |

No platform defect was filed: the blockers are missing campaign secrets plus documented toolchain
capability gaps, not reproducible platform bugs that pass the 6-criterion rubric.

## 2. What was actually executed

| Activity | Executed? | Where |
|---|---|---|
| Pin commit, license/access check | Yes | GitHub API + local checkout |
| Full source inspection (build system, features, graphics) | Yes | This report and companions |
| Machine extraction of the Xcode build graph | Yes | `scripts/extract_build_graph.py` → `evidence/build-graph.json` |
| Static assertions (counts, Metal target, CI commands) | Yes | `scripts/static_audit.py` → `evidence/facts.json` |
| Secret presence checks | Yes, twice | `gh secret list`, `gh api …/actions/secrets` |
| Anonymous GHCR access probe | Yes (403) | `curl` token endpoint |
| xtool 4af76c88 source capability audit | Yes | pinned source checkout |
| x86sim 0b82626e6 Metal/docs audit | Yes | pinned source checkout |
| Debug/Release simulator build, IPA, dSYM, tests | **No** | blocked (below) |
| Simulator install / launch / gestures / UITA / metrics | **No** | no artifact |

All conclusions about runtime behaviour are therefore labelled *unverified*; nothing in this report
claims a passing run.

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

### 4.1 Campaign prerequisite (the immediate blocker)

```
$ gh secret list -R p2pKit/fb3cbgcbnf
(no output)
$ gh api repos/p2pKit/fb3cbgcbnf/actions/secrets
{"total_count":0,"secrets":[]}
$ gh variable list -R p2pKit/fb3cbgcbnf
QUALIFICATION_COMPONENT_REGISTRY_REF  ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642…  ...
```

The two required secrets are **not provisioned**:

| Secret | Purpose | State |
|---|---|---|
| `IOS_LINUX_GHCR_TOKEN` | `read:packages` on `ios-linux` for the pinned xtool / x86sim / Xcode OCI images | **missing** |
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` | age identity that decrypts the Xcode 27.2 store | **missing** |

This is corroborated by an anonymous pull probe: `ghcr.io/v2/ios-linux/qualification-xtool-ci`
returned **HTTP 403** for the pinned digest. Without these secrets the pinned baseline cannot even be
provisioned, so no build command can run. The workflow (`build-qualification`) records this state and
does not pretend otherwise. Actions run `47725885977` shows the Phase B job confirming
`IOS_LINUX_GHCR_TOKEN=missing` and `QUALIFICATION_COMPONENT_AGE_IDENTITY=missing` while the Phase A
job passed (<https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47725885977>).

### 4.2 Independent platform blockers (would persist after secrets are added)

Even with credentials, the pinned baseline cannot build this app:

1. **Apple Metal compiler is required and absent.**
   - The app's `xcode/shaders/shaders.xcodeproj` contains target `shaders_metal` with product type
     `com.apple.product-type.metal-library`; the `OMaps` target embeds `shaders_metal.metallib`.
   - Upstream CI installs it explicitly (`xcodebuild -downloadComponent MetalToolchain`,
     `xcrun metal -v`).
   - Pinned xtool has **zero** occurrences of `metal`/`metallib` in sources or docs.
   - `xtool sdk install --slim` copies only `…/usr/lib/{swift,swift_static,clang}` from the Xcode
     toolchain (`Sources/XToolSupport/SDKBuilder.swift`, `SDKEntry.wanted`); `…/usr/bin` — where
     `metal`/`metallib` live — is excluded.
   - Metal is closed source; even a full Xcode payload provides macOS binaries with no Linux execution
     path. No in-repo precompiled metallib or GLES-only target exists.
2. **No Xcode-project build intake.**
   - 43 projects / 72 targets cannot be expressed by `xtool dev build`, which builds a SwiftPM package
     (`Sources/XToolSupport/DevCommand.swift`). The pinned CLI exposes only
     `setup/auth/sdk/new/dev/ds/devices/install/uninstall/launch`.
   - A SwiftPM wrapper cannot express a single mixed ObjC++/Swift app target with one bridging header,
     30 interdependent Xcode static libraries, a generated `SwiftBridge.h`, and a Metal-library
     product. A wrapper that compiled a stub would not be Organic Maps and was rejected rather than
     faked.
   - CMake cross-compilation builds the C++ core only; it produces no app shell, Swift UI, resources,
     extensions or metallib, and the Xcode app does not consume CMake output.

**Build verdict: BLOCKED.** Not a defect in Organic Maps and not a defect proven in the platform —
a capability/prerequisite gap. The workflow encodes this as exit code 78 (EX_CONFIG) with the
classification written to the job summary.

**Upstream status (important nuance).** The `pre/2.x` development branch
(`4f542c6d5a90f672366a0080a9f42d34b556a596`, release `2.0.0-beta.2`) does contain an unreleased
Xcode/PIF build pipeline and a Metal-via-Wine toolchain (PR #471), which the pinned revision does
not. The gaps are therefore tracked as capability requests against the pinned qualification
component and the remaining unverified scope:
- <https://github.com/xtool-org/xtool/issues/495> — workspace/multi-target native project builds
- <https://github.com/xtool-org/xtool/issues/494> — reproducible Metal toolchain provisioning

### 4.3 Artifacts that were therefore not produced

Debug/Release simulator `.app`, ARM64 device `.ipa`/`.dSYM`, C++ unit test binaries and `OMapsTests`
XCTest results. None is reported as passing or failing.

## 5. Phases C–E — runtime, UITA, performance

**Not run — no installable artifact.** The workflow nevertheless contains the complete intended
sequence, gated on `app_built == 'true'`:

- provision pinned xtool/x86sim, fetch iOS 27.2 `24B8117`, boot 1x (`fast`) and 2x (`high`) devices;
- `x86sim install` / `launch` / `terminate` / relaunch, `app-state`, `logs`, screenshots;
- `x86sim location set 48.8584,2.2945` (documented parity with `simctl location`);
- pan/pinch via `x86sim swipe`/`pinch`, plus the UITA journey
  (`uitest/qualify_organic_maps.py`) covering launch, first map frame, pan, pinch, search ("Vienna"),
  routing and final screenshot;
- `uitest/measure_modes.py` for 1x/2x evidence, which reports `insufficient-evidence` instead of
  fabricated FPS/launch numbers.

## 6. Feature verdicts

| Area | Verdict | Reason |
|---|---|---|
| Complex C++ compilation (1 158 `.cpp`, C++23, 23 submodules) | **NOT TESTED** | No build executed; CMake iOS support exists but does not build the app |
| Objective-C++ interop (127 `.mm`, bridging header ↔ `SwiftBridge.h`) | **NOT TESTED** | Requires the Xcode app build |
| Swift integration (412 files, frameworks, widget/Live Activity) | **NOT TESTED** | Requires the Xcode app build + extensions |
| Graphics: Drape Metal | **BUILD-BLOCKED** | Requires Apple `metal`/`metallib`; runtime translation unverified |
| Graphics: OpenGL ES fallback | **NOT TESTED** | Non-default path; needs app preference + GLES driver |
| Offline maps / download | **NOT TESTED** | Needs app + network download |
| Gestures (pan/zoom/rotate) | **NOT TESTED** | Pan/zoom automatable; rotate not exposed by UITA |
| Search | **NOT TESTED** | Needs app + map data |
| Routing | **NOT TESTED** | Needs app + downloaded region |
| Simulated location | **NOT TESTED** | Platform supports `x86sim location set`; app never launched |
| CarPlay / push / StoreKit / iCloud | **NOT TESTED** | Hardware/account entitlement paths; no app |

## 7. Issue filing

No issue was opened. The 6-criterion rubric (`BASELINE.md §6`) is not satisfied: there is no
reproduced runtime failure, no application-side error ruled out, and the root cause is a missing
campaign secret plus documented toolchain capability gaps. `gh issue list -R p2pKit/fb3cbgcbnf`
was empty at inspection time (duplicate check recorded by the workflow for future runs).

## 8. Confidence and limitations

- **High confidence** in the build-graph, feature and graphics findings: they are machine-extracted
  from the pinned tree, and `static_audit.py` asserts the counts (43/72/14/412/23) and fails on drift.
- **High confidence** that the Metal compiler is absent from the pinned xtool: zero references in the
  pinned source and an explicit slim-SDK allow-list that excludes `usr/bin`.
- **Unverified**: whether metal2vulkan would translate Organic Maps' metallib and render correctly;
  whether the OpenGL ES fallback is viable on x86sim; all UI behaviour.
- The report deliberately contains no fabricated build, launch, screenshot or timing result.

## 9. Reproduction

```sh
# Phase A locally (read-only)
git clone --filter=blob:none --no-checkout --depth 1 https://github.com/organicmaps/organicmaps.git om
cd om && git sparse-checkout init --cone && git sparse-checkout set iphone libs xcode cmake .github
git checkout 389c466cf6c90d229cf2256b011a822fe6f36cee
python3 ../apps/10-organic-maps/scripts/extract_build_graph.py . ../evidence/build-graph.json
python3 ../apps/10-organic-maps/scripts/static_audit.py . ../evidence

# Phase B-E in GitHub Actions
gh workflow run qualify-10-organic-maps.yml --ref agent-10-organic-maps
```

## 10. Evidence index

| File | Contents |
|---|---|
| `evidence/facts.json` | machine-checked source facts and assertions |
| `evidence/build-graph.json` | 43 projects / 72 targets, product types, shell phases, digest |
| `evidence/summary.md` | human-readable static audit |
| `FEATURES.md` | 26-group feature inventory with source paths |
| `GRAPHICS-AUDIT.md` | Metal/GLES API surface, shaders, toolchain gap |
| `BUILD-ANALYSIS.md` | Xcode graph, submodules, three external-manifest options |
| `manifest/` | declarative xtool manifest attempt (explicitly not buildable) |
| `uitest/` | UITA journey + metrics collector |
| `CHECKPOINT.md` | phase state and exact next actions |
| `.github/workflows/qualify-10-organic-maps.yml` | static audit (runnable now) + gated build/runtime phases |
