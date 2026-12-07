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
| **Build** | **BLOCKED — platform capability (empirically confirmed)** | On the pinned central runner: xtool 4af76c88 has no `--workspace`/`--scheme` flags and no Metal compiler; the 43-project app cannot be built. A SwiftPM app and native C++23/ObjC++/CMake probes do build. |
| **Runtime** | **NOT TESTED** | No Organic Maps `.app`/`.ipa` was produced; no install, launch or lifecycle was executed. |
| **Feature** | **NOT EXERCISED** | Feature inventory and a-priori testability recorded; gestures/search/routing/offline maps/simulated location remain unverified. |
| **Overall** | **NOT QUALIFIED — build blocked** | A build is a precondition for every runtime and feature claim; without it no compatibility statement can be made. |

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

| Check | Result | Evidence |
|---|---|---|
| Pinned xtool identity | `xtool ios-linux-4af76c880729`, `--version` exit 0 | `evidence/phase-b-empirical/xtool-help.txt` |
| Control: SwiftPM app via xtool + slim SDK | **PASS** — `ProbeApp.app` produced in 47 s (`Build complete!`) | `evidence/phase-b-empirical/spm-probe.log` |
| Organic Maps workspace intake | **FAIL** — `Error: Unknown option '--workspace'` (exit 64) | `evidence/phase-b-empirical/om-workspace-attempt.log` |
| Organic Maps scheme intake | **FAIL** — `Error: Unknown option '--scheme'` (exit 64) | `evidence/phase-b-empirical/om-scheme-attempt.log` |
| Pinned tree at runtime | `389c466c…`; 43 `project.pbxproj`; 1 088 app source entries; metal-library target present | `evidence/phase-b-empirical/om-workspace-facts.txt` |
| Metal compiler in Xcode 27.2 store | **ABSENT** — no `metal`/`metallib` file anywhere in `$XCODE_APP_DIR` | `evidence/phase-b-empirical/metal-probe.txt` |
| Metal compiler in slim SDK / PATH | **ABSENT** — no `metal`, `metallib`, `xcrun`; no `metal-toolchain` subcommand | same |
| C++23 compile, arm64 iOS simulator | **PASS** (warning: libc++ says selected platform unsupported) | `evidence/phase-b-empirical/native-probe.txt` |
| Objective-C++ ARC compile | **PASS** | same |
| `ld64.lld` link to arm64 Mach-O dylib | **PASS** | same |
| CMake `CMAKE_SYSTEM_NAME=iOS` build | **PASS** — `libprobe.a` from C++23 + ObjC++ | `evidence/phase-b-empirical/cmake-probe.txt` |
| actool | present, reports 27.0 (bundle 25098) | `evidence/phase-b-empirical` (resource-tools) |

The control build is decisive: xtool, the slim SDK, Swift, and the linker work on this runner; the
failure is specific to **Organic Maps' project format and Metal library**, not a general toolchain
breakage.

### 4.3 Platform blockers (confirmed empirically)

1. **No Xcode-project/workspace intake in the pinned revision.**
   - `xtool dev build` exposes only `--configuration/--sign/--ipa/--triple/--receipt/--framework-only`
     and signing options; `--workspace` and `--scheme` are rejected at argument parsing (exit 64).
   - The pinned CLI has no build command that reads `*.xcodeproj`/`*.xcworkspace`; 43 projects and
     72 targets cannot be expressed by a SwiftPM package, and no `Package.swift` exists.
2. **No Metal shader compiler in the pinned revision.**
   - The app emits a `com.apple.product-type.metal-library` product and loads
     `shaders_metal.metallib` at runtime (`libs/shaders/metal_program_pool.mm:224-226`).
   - The decrypted Xcode store contains no `metal`/`metallib`; neither does the slim SDK, and the
     pinned CLI has no `metal-toolchain` command.
   - Upstream CI installs the component explicitly (`xcodebuild -downloadComponent MetalToolchain`),
     which has no Linux equivalent in the pinned build.

**Build verdict: BLOCKED (empirical).** A SwiftPM control app and native C++/ObjC++/CMake probes
pass, but the actual 43-project Organic Maps app cannot be built because both required project and
shader toolchains are absent from the pinned component.

**Branch nuance.** The `pre/2.x` branch (`4f542c6d`, release `2.0.0-beta.2`) contains an unreleased
Xcode/PIF pipeline and a Metal-via-Wine path that the pinned revision lacks. The remaining scope is tracked in the
platform fork:
- <https://github.com/ios-linux/xtool/issues/16> — workspace/multi-target native project builds
- <https://github.com/ios-linux/xtool/issues/15> — reproducible Metal toolchain provisioning

### 4.4 Artifacts that were therefore not produced

Organic Maps Debug/Release simulator `.app`, ARM64 device `.ipa`/`.dSYM`, C++ unit test binaries and
`OMapsTests` XCTest results. None is reported as passing or failing. (The SwiftPM control `.app` is a
toolchain probe, not the application, and was not runtime-qualified.)

## 5. Phases C–E — runtime, UITA, performance

**Not run — no Organic Maps installable artifact.** x86sim was provisioned on the runner, but the
iOS runtime was intentionally not fetched (`fetch_ios_runtime=false`) and only a SwiftPM control
`.app` existed, so no application lifecycle, gesture, UITA journey or performance measurement was
executed. The ready-to-run sequence (gated on a real Organic Maps `.app`) is:

- `x86sim` boot in 1x (`fast`) and 2x (`high`) fidelity with iOS 27.2 `24B8117`;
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
| Complex C++ compilation (1 158 `.cpp`, C++23) | **PASS (probe only)** | C++23 arm64-simulator compile + `ld64.lld` link succeeded; full 23-submodule core not built |
| Objective-C++ compilation (127 `.mm`) | **PASS (probe only)** | ObjC++ ARC + Foundation link succeeded; app translation units not built |
| CMake iOS cross-compilation | **PASS (probe only)** | `CMAKE_SYSTEM_NAME=iOS` configured and built `libprobe.a` (C++23 + ObjC++) |
| Swift integration (412 files, frameworks, widget/Live Activity) | **PARTIAL** | xtool SwiftPM control app built; Organic Maps Swift/ObjC++ app and extensions not built |
| Bridging header ↔ `SwiftBridge.h` | **NOT TESTED** | Requires the Xcode app build |
| Graphics: Drape Metal | **BUILD-BLOCKED (confirmed)** | No `metal`/`metallib` in store/SDK/PATH; runtime translation unverified |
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
- <https://github.com/ios-linux/xtool/issues/16> — Xcode workspace/multi-target native build support
- <https://github.com/ios-linux/xtool/issues/15> — reproducible Metal toolchain provisioning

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
| `run-qualification.sh` | empirical Phase B–E script executed by the central runner |
| `FEATURES.md` | 26-group feature inventory with source paths |
| `GRAPHICS-AUDIT.md` | Metal/GLES API surface, shaders, toolchain gap |
| `BUILD-ANALYSIS.md` | Xcode graph, submodules, three external-manifest options |
| `manifest/` | declarative xtool manifest attempt (explicitly not buildable) |
| `uitest/` | UITA journey + metrics collector |
| `CHECKPOINT.md` | phase state and exact next actions |
| `.github/workflows/qualify-10-organic-maps.yml` | static audit + gated build/runtime phases |
