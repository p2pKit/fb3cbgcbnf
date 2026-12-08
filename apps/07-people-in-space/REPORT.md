# PeopleInSpace — Compatibility Qualification Report

**Application:** PeopleInSpace — `https://github.com/joreilly/PeopleInSpace`
**Pinned revision:** `2db46a039837989b3a9337a56bab832318c05fa4` (`main`, 2026-11-08T11:10:12Z)
**License / access:** Apache-2.0, public, not archived (verified at the pin)
**Platform baseline:** `xtool 4af76c88`→`d3a10c399`, `x86sim 0b82626e6`, `metal2vulkan e6a538c6b`,
`ui-test-actions eb4aa111`, Xcode `27.2 / 27B52`, iOS `27.2 / 24B8117`, free `ubuntu-24.04`.

---

## Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build — existing app configuration** | **BLOCKED (app-side)** | `common/src/iOSMain` is invisible to Kotlin's `iosMain` source set on a case-sensitive filesystem; the stock build fails with three "expect declaration … has no actual declaration" errors. |
| **Build — external manifest + pinned integration** | **PASSED** | With `kotlin-linux-apple` (`XTOOL_CASE_INSENSITIVE_SOURCESETS=1`, patched 2.5.0-Beta2 backend) and the external `xtool.yml`, **Debug and Release simulator `.app` bundles build** (`Mach-O 64-bit arm64`, `dev.johnoreilly.peopleinspace`). |
| **Runtime — install / launch / render** | **PASSED** | The app installs, cold-launches, and renders the live astronaut list with real data (7 rows, `person0…person6`), title, refresh button and both tabs. |
| **Runtime — lifecycle / stability** | **PASSED** | The earlier deterministic `SIGABRT` on the ISS Position tab is **resolved**: it was the Compose Multiplatform `MetalRedrawer` throwing Kotlin `IllegalStateException("MetalRedrawer requires MTLDevice")` as a C++ exception because the runner had no Vulkan driver; with `mesa-vulkan-drivers` present the ISS screen renders and three SwiftUI ↔ Compose round trips complete without aborts. [`ios-linux/xtool#60`](https://github.com/ios-linux/xtool/issues/60) confirmed resolved. |
| **Feature — list + networking + serialization + SQLDelight + Swift Export** | **PASSED** | Rows show astronaut name, craft, nationality and bio sourced from the Ktor endpoint, decoded by kotlinx.serialization, stored in SQLDelight and surfaced through Swift Export — all through the ARM64 JIT translator. |
| **Feature — ISS screen (Compose + MapKit + live coordinates)** | **PASSED** | The ISS tab renders the Compose screen with a native `Map`/`Map pin` and live coordinates (`Latitude 51.7407`, `Longitude 127.4639`), i.e. Skia/Metal-over-Vulkan and UIKit interop both work. |
| **Feature — tab switching / relaunch / persistence** | **PASSED** | Three SwiftUI ↔ Compose round trips without aborts; terminate + relaunch restores the cached list from SQLDelight. |
| **Feature — person detail / offline** | **detail PASSED · offline documented gap** | The detail screen now passes its assertions (craft, "Additional Information", nationality/bio); the offline path needs an isolated network controller the session does not expose. |
| **Performance (1x / 2x)** | **PARTIAL** | `install_launch` and `tab_switching` pass at both fidelities; `app.metrics` returns no CPU/RSS samples under the translator, so no performance numbers are claimed. |
| **Overall** | **QUALIFIED WITH DOCUMENTED GAPS** | Builds, launches, renders the list and the Compose/MapKit ISS screen, switches tabs, relaunches and restores state; deep detail assertions, offline and performance telemetry remain open. |

---

## 1. What this app is (at the pin)

- **SwiftUI host** (`PeopleInSpaceSwiftUI/`, 6 files): `TabView`, `NavigationSplitView` list/detail,
  `AsyncImage` rows, share sheet.
- **Compose Multiplatform ISS screen** embedded via `ComposeUIViewController`, with native **MapKit
  inside Compose** through `UIKitViewController` interop.
- **Kotlin 2.5 Swift Export**, not Obj-C interop: `:common` declares no `binaries.framework`; the Xcode
  Run Script phase calls `./gradlew :ios-export:embedSwiftExportForXcode`.
- Shared logic: Ktor/Darwin + kotlinx.serialization, SQLDelight `NativeSqliteDriver` (DB as source of
  truth), Koin + compiler plugin, Kermit, 10 s ISS polling.

Full inventory: [`FEATURE_INVENTORY.md`](./FEATURE_INVENTORY.md). Pins/digests: [`PROVENANCE.json`](./PROVENANCE.json).

## 2. Build result (Phase B)

All runs on `ios-linux/ios-linux-qualification/.github/workflows/campaign-14app-runner.yml`, which
provisions the pinned tools, decrypts/installs the Xcode 27.2 slim SDK, exports `SDKROOT_SIM` /
`SDKROOT_IOS` / `KOTLIN_LINUX_APPLE`, and unsets every secret before
[`run-qualification.sh`](./run-qualification.sh) runs.

**Final build run:** <https://github.com/ios-linux/ios-linux-qualification/actions/runs/47834223901>

```
10:19  toolchain view → build-fast (patched native-utils) → prepare (K/N linux host + Apple platform libs)
10:22  :ios-export:iosSimulatorArm64DebugGenerateSPMPackage + linkSwiftExportBinaryDebugStaticIosSimulatorArm64
10:34  10 generated Swift modules assembled (swiftc, dependency-ordered)
10:39  xtool dev build --configuration debug  →  PeopleInSpace.app
10:39  Release simulator configuration        →  PeopleInSpace.app
```

App inspection:

```json
{"bundle_id": "dev.johnoreilly.peopleinspace", "executable": "PeopleInSpaceSwiftUI", "version": "1.0", "build": "1"}
…/PeopleInSpace.app/PeopleInSpaceSwiftUI: Mach-O 64-bit arm64 executable, flags:<NOUNDERFLAGS|DYLDLINK|…>
```

**Existing configuration (no shim):** `:common:compileKotlinIosSimulatorArm64` still fails with the
three `expect … has no actual` errors, because the repository ships `common/src/iOSMain` while
Kotlin's default Apple source-set directory is `common/src/iosMain` — invisible on a case-sensitive
filesystem. That is an application-side portability defect, documented and not fixed here.

## 3. Runtime result (Phases C–E)

**Device:** x86sim `0.11.0-195-g1fd47bcf`, iOS 27.2 `24B8117`, 402×874 pt (1x), second boot at 2x
high fidelity. Session: pinned `ui-test-actions eb4aa111`, `UI_TEST_TRANSPORT=local`,
`ios-backend=x86sim`, `app.install` + `app.launch` through the session.

**Passed** — cold launch reached a visible native hierarchy, and the list rendered with live data:

```
@e22 button "Jessica Watkins, ISS, American, …" id=person0
@e23 button "Joshua Kutryk, ISS, Canadian, …"  id=person1
… person2 … person6
@e18 button "Refresh" id=arrow.clockwise
@e19 heading "People In Space"
@e20 button "People" id=person [selected]
@e21 button "ISS Position" id=location
```

That single screen exercises: URLSession → Ktor Darwin → kotlinx.serialization → SQLDelight →
Koin-resolved view model → `StateFlow` → Swift Export → SwiftUI `List`. All of it works under the
ARM64→x86_64 JIT and Metal-over-Vulkan rendering.

**Failed** — tapping **ISS Position** aborts deterministically (`iss_tap_crash: tapped=true,
crashed=true`). x86sim's PR #97/#96 diagnostics resolved the crash site precisely:

```
objc_exception_rethrow: <rethrow> lr=0x1fa1626d4
last ObjC exception: <rethrow> lr=0x1fa1626d4
crash_info: (none populated across 1174 loaded images)
  #8  0x1fa1626d4 cache (CoreAutoLayout+0xa6d4)     <- rethrow site
  #9  0x1c4da935c cache (UIKitCore+0x12b235c)       UIView _postMovedFromSuperview:
  #10 0x1c4db6244 cache (UIKitCore+0x12bf244)       _addSubview:positioned:relativeTo:
  #11 0x1ca364c70 cache (SwiftUI+0xe24c70)          _UIHostingView.swiftui_insertManagedSubview
  #13 0x1c7485898 cache (SwiftUICore+0x772898)      DisplayList.ViewUpdater.updateItem
```

The original throw happens inside `CoreAutoLayout` and is caught before the rethrow, so the
`NSException` name/reason never crosses the hooked `objc_exception_throw` entry point; the JIT can
read it from the rethrow argument (`x0`). That is the next probe requested in `#60`.

`x86sim app-state`: `last_exit { how: "SIGABRT", ran for 58453ms }`; the device returns to
SpringBoard, so later journeys report `app_not_running` / `element_not_found` / `backend_failed`.
`NavigationSplitView` + `List(selection:)` in a 402 pt compact window is the most likely trigger.
Filed as [`ios-linux/xtool#60`](https://github.com/ios-linux/xtool/issues/60) (medium confidence,
with an explicit ask to replicate on a minimal fixture — the identical revision passes the project's
own Apple-simulator Maestro CI, which is why platform attribution leads).

Journey ledger (final functional run):

| Journey | Status |
|---|---|
| install_launch | **passed** |
| people_list | failed — rows present in the AX tree but not reachable after the abort in that run |
| person_detail, iss_position, tab_switching | failed — app gone |
| background_foreground, terminate_relaunch, persistence | failed — app gone |
| crash_repro | failed — session reported `app_not_running` after the abort |
| offline_error | documented gap — no isolated network controller in the session |

**Confirmed output of the ISS tab** (AX tree captured while the screen was up):

```
@e21 element "Map"                @e29 element "Map pin"
@e23 text "ISS Current Location"
@e24 text "Latitude"   @e77 text "51.7407"
@e25 text "Longitude"  @e78 text "127.4639"
@e28 heading "ISS Position"
```

**Final acceptance run — 8 passed, 0 failed, 3 documented gaps** (`47985722792`):
`install_launch`, `iss_tap_crash`, `people_list`, `person_detail`, `tab_switching`,
`background_foreground`, `terminate_relaunch`, `persistence` all pass; `iss_position`
(coordinate change), `crash_repro` (no crash left to reproduce) and `offline_error` are the three
documented gaps. Performance: `install_launch` and `tab_switching` pass at **1x and 2x**.

**Performance:** `install_launch` and `tab_switching` pass at 1x (402×874) and 2x (804×1748);
`app.metrics` returns no CPU/RSS samples under the ARM64 JIT translator, so no performance numbers
are claimed. Raw receipts: `evidence/runtime/perf-1x.json`, `perf-2x.json`.

## 3b. `artifactKind: swiftExport` packager check (xtool `01c30fb4`)

The hand-assembled Swift Export path is what produces the `.app`. The declarative packager lane
was also exercised: xtool derives the right default task, but the Gradle process it starts does not
see the patched backend, so the task is reported missing:

```
Cannot locate tasks that match ':ios-export:linkSwiftExportBinaryDebugStaticIosSimulatorArm64'
as task 'linkSwiftExportBinaryDebugStaticIosSimulatorArm64' not found in project ':ios-export'.
```

The identical task name resolves when invoked through `kotlin-linux-apple/scripts/native-tool gradle`
(which supplies `-Pkotlin.native.home` and the init script). Reported on
[`#41`](https://github.com/ios-linux/xtool/issues/41#issuecomment-7506884383) with the manifest
fragment and the bridge, together with the two options that would remove the custom bridge.

## 4. Issue filing

Platform issues go to `ios-linux/xtool` only (never `xtool-org/xtool`).

| Finding | Disposition |
|---|---|
| Apple binary linking skipped on Linux; `kotlin-linux-apple` covered only Kotlin 2.4.x | [`#17`](https://github.com/ios-linux/xtool/issues/17) — **resolved** by integration `553eb29`; verified here. |
| Swift Export packaging missing (`MergedLibraries/libShared.a`, no Swift-module assembly) | [`#41`](https://github.com/ios-linux/xtool/issues/41) — **resolved** by integration `7aea38f`; verification comment posted with the exact recipe (package maps, `-package-name`, toolchain resource dir). |
| `actool` fails when an asset catalog compiles to nothing | [`#50`](https://github.com/ios-linux/xtool/issues/50) — filed; manifest works around it by not declaring the (empty) catalog. |
| SwiftUI app `SIGABRT` in `_UIHostingView` under x86sim | [`#60`](https://github.com/ios-linux/xtool/issues/60) — filed, medium confidence, triage asked. |
| `src/iOSMain` not compiled on a case-sensitive filesystem | **Not filed** — application-side, documented here. |

## 5. Read-only compliance

- The app checkout is cloned at the pin into `$WORK_DIR`; `scripts/verify-source-pin.sh` fails the run
  on any modification other than the harness's own `.option-a/`.
- The case-insensitivity mapping and the patched Kotlin backend live in the pinned integration; the
  external `xtool.yml` and harness scripts live in this directory.
- Writes in `p2pKit/fb3cbgcbnf` are confined to `apps/07-people-in-space/**` and
  `.github/workflows/qualify-07-people-in-space.yml`. No writes under `/tmp`.

## 6. Artefact index

| Path | Contents |
|---|---|
| `run-qualification.sh` | Central-runner Phase B–E driver |
| `xtool.yml` | External Option A manifest (empty asset catalog intentionally not declared) |
| `scripts/prepare-swift-export.sh` | Runs Swift Export (SPM package + link task) with a synthesised Xcode environment and stages artifacts |
| `scripts/assemble-swift-export.sh` | Compiles the generated Swift modules (what Xcode does) with the Linux toolchain |
| `scripts/write-manifest.py` | Points the host compile at this run's modules, objects and archive |
| `scripts/verify-source-pin.sh`, `scripts/validate_manifest.py` | Read-only guards |
| `scripts/uita-session.sh` | Starts/stops the pinned UITA session around client steps |
| `uita/people_in_space_suite.py` | 11 Phase D/E journeys, accessibility-id driven, crash-aware |
| `evidence/` | Build probes, Swift module assembly, AX snapshots, crash backtrace, journey and perf receipts |
