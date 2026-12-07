# PeopleInSpace — Compatibility Qualification Report

**Application:** PeopleInSpace — `https://github.com/joreilly/PeopleInSpace`
**Pinned revision:** `2db46a039837989b3a9337a56bab832318c05fa4` (`main`, 2026-11-08T11:10:12Z)
**License / access:** Apache-2.0, public, not archived (verified at the pin)
**Qualification agent:** 07
**Platform baseline:** `xtool 4af76c88`, `x86sim 0b82626e6`, `metal2vulkan e6a538c6b`,
`ui-test-actions eb4aa111`, Xcode `27.2 / 27B52`, simulator runtime `24B8117`,
free GitHub-hosted `ubuntu-24.04` only.

---

## Verdicts

| Dimension | Verdict | One-line basis |
|---|---|---|
| **Build (existing app configuration)** | **BLOCKED** | As-shipped, the app cannot be compiled for an Apple target on a case-sensitive Linux filesystem: `common/src/iOSMain` is invisible to Kotlin's `iosMain` source set, and Kotlin/Native disables Apple **binary linking** on `linux-x86_64`. |
| **Build (external manifest + patched backend)** | **BLOCKED at packaging** | With `kotlin-linux-apple` for Kotlin 2.5.0-Beta2 and case-insensitive source mapping, compilation **and** `linkSwiftExportBinaryDebugStaticIosSimulatorArm64` succeed (`libSwiftExportBinary.a` is produced). The remaining gap is Swift Export **packaging**: nothing assembles the generated Swift modules for the host, and `embedSwiftExportForXcode` expects an unproduced `MergedLibraries/.../libShared.a`. No `.app` is produced. |
| **Runtime (install / launch / lifecycle)** | **NOT EXECUTED** | No simulator `.app` exists, so there is nothing to install. No platform claim is made. |
| **Feature (list, detail, ISS/map, tabs, offline)** | **NOT EXECUTED on iOS** | Same reason. The shared Kotlin/Compose layer *was* exercised on Linux/JVM: 13 tests, 0 failures. |
| **Overall** | **BLOCKED — capability gap for Kotlin 2.5.0-Beta2 on a Linux host, plus an app-side filesystem portability defect** | Two independent, reproduced causes; neither is an `xtool` / `x86sim` defect. |

The platform gaps are tracked as
[`ios-linux/xtool#17`](https://github.com/ios-linux/xtool/issues/17) (Kotlin 2.5 Apple
linking — **fixed** by the integration at `553eb29`) and
[`ios-linux/xtool#41`](https://github.com/ios-linux/xtool/issues/41) (Swift Export packaging
on Linux — open). The app-side case-sensitivity defect is not a platform issue and is
documented here instead (see [Issue filing](#issue-filing)).

---

## 1. What this app is (at the pin)

One iOS application, not two:

- **SwiftUI host** — `PeopleInSpaceSwiftUI/` (6 Swift files): `TabView`, `NavigationSplitView`
  list/detail, `AsyncImage` rows, share sheet.
- **Compose Multiplatform screen inside it** — the ISS screen is a shared Compose UI hosted
  through `ComposeUIViewController` (`common/src/iOSMain/.../ui/SharedViewControllers.kt`),
  with a native `MapKit` view inside Compose via `UIKitViewController` interop.
- **Swift Export, not Objective-C interop** — `:common` declares no `binaries.framework`;
  the Xcode Run Script phase runs `./gradlew :ios-export:embedSwiftExportForXcode`
  (`export { swift { xcodeIntegration { … } } }`, Kotlin 2.5.0-Beta2, iOS 18 floor).
- Shared logic: Ktor 3.6.1 (Darwin engine) + kotlinx.serialization, SQLDelight 2.4.1
  (`NativeSqliteDriver`, DB as source of truth), Koin 4.2.2 + compiler plugin, Kermit,
  10 s ISS polling.

Full detail, with source paths and the exact library/tool versions, is in
[`FEATURE_INVENTORY.md`](./FEATURE_INVENTORY.md). Pins and file digests are in
[`PROVENANCE.json`](./PROVENANCE.json).

---

## 2. Method and environment

All execution was on the authorized central runner
`ios-linux/ios-linux-qualification/.github/workflows/campaign-14app-runner.yml`, which
provisions the pinned tools, decrypts the Xcode 27.2 (`27B52`) slim SDK, installs it with
`xtool sdk install --slim`, exports `SDKROOT_SIM` / `SDKROOT_IOS` / `KOTLIN_LINUX_APPLE` /
`UITA_DIR`, and unsets every secret **before** invoking
[`run-qualification.sh`](./run-qualification.sh). Nothing ran locally: no local build, test
or simulator, and no macOS lane.

Supporting secret-free evidence also comes from the in-repo workflow
[`.github/workflows/qualify-07-people-in-space.yml`](../../.github/workflows/qualify-07-people-in-space.yml).

| Run | Lane | Result |
|---|---|---|
| [`47727389184`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727389184) | central runner, `phase=build` | build **blocked** (cause 1 reproduced) |
| [`47728529671`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728529671) | central runner, diagnostic | Apple compile **succeeds** with the source set surfaced; Swift Export stops at the Xcode-env gate |
| [`47729481141`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729481141) | central runner, characterisation lane | Swift Export codegen succeeds, Apple **binary link SKIPPED** → no library, no app |
| [`47726265286`](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726265286) | in-repo workflow | pin/license/manifest validated; `:common:jvmTest` 13/13 pass |
| [`47726734052`](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726734052) | in-repo workflow | real `:common:compileKotlinIosSimulatorArm64` attempted; 3 "no actual" errors |
| [`47730517984`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730517984) | central runner, final committed script | identical blocked result — reproducible |
| [`47734113005`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47734113005) | patched backend, first attempt | link executes; fails on Xcode-only Swift Import ld dump |
| [`47735714344`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47735714344) | with Swift Import disabled | **link task succeeds**, `libSwiftExportBinary.a` produced |
| [`47737637808`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47737637808) | direct link task | link succeeds; staging rejects the archive name |
| [`47739807717`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47739807717) | archive staged | host compile fails: `no such module 'Common'` |
| [`47742365215`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47742365215) | export tree captured | generated Swift module layout recorded |
| [`47744742366`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47744742366) | `swiftc` assembly | `SwiftShims` — missing SDK Swift resource dir |
| [`47747505753`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47747505753) | assembly with resource dir | `KotlinRuntime` module-map resolution |
| [`47749569464`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47749569464) | module directories staged | `KotlinRuntimeSupportBridge` / `KotlinCoroutineSupport` missing |
| [`47751412165`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47751412165) | module maps wired | same packaging gap, fully characterised |

An additional in-repo run (`47730502995`) started its build lane after platform secrets were
provisioned in `p2pKit/fb3cbgcbnf` mid-session, and failed in *tooling setup*:
`official ORAS CLI releases does not contain version 1.4.0`. That lane is superseded by the
central runner and is now opt-in; it produced no build evidence and is not counted either way.

Sanitized receipts are in
`/root/.t3/scratch/2026-12-04-make-a-new-folder-in-4d03bfca/campaign/agent-07-people-in-space/evidence/`
(`central-build/`, `central-diag/`, `central-lane2/`, `run-47726265286/`).

---

## 3. Build qualification

### 3.1 Verdict on the app's existing configuration: BLOCKED

`./gradlew --no-configuration-cache :common:compileKotlinIosSimulatorArm64` on
`ubuntu-24.04` fails with exactly three errors, all of the same class:

```
e: common/src/nonWindowsMain/kotlin/dev/johnoreilly/common/di/Koin.kt:62:10
   The 'expect' declaration 'dev.johnoreilly.common.di.ContextWrapper'
   from '<nonWindowsMain> for Native' has no 'actual' declaration …
e: …/di/Koin.kt:65:10  'dev.johnoreilly.common.di.NativeModule' … has no 'actual' declaration
e: common/src/nonWindowsMain/kotlin/dev/johnoreilly/common/ui/ISSMapView.kt:8:10
   The 'expect' declaration 'dev.johnoreilly.common.ui.ISSMapView' … has no 'actual' declaration
```

Root cause, verified directly on the runner:

```
$ ls common/src
androidMain commonMain commonTest iOSMain jvmMain mingwX64Main nonWindowsMain nonWindowsTest wasmJsMain
iosMain=absent
iOSMain=present
host_fs_case_sensitive=yes
```

Kotlin's default Apple source-set directory is `src/iosMain`. This repository ships
`src/iOSMain`, which resolves only on a case-insensitive filesystem — macOS's default APFS
behaviour. On a case-sensitive Linux checkout the five Apple `actual` declarations are not
part of the compilation, so every `expect` is unresolved.

This is an **application-side portability defect**, not an `xtool`/`x86sim` defect, and it
blocks *any* Linux-hosted Kotlin/Native Apple build of this revision regardless of toolchain
quality. Under the read-only policy it is not fixed here (renaming a source directory is an
application change); the qualification records it and continues with a labelled
characterisation lane so the platform itself can still be assessed.

Two secondary observations from the same build, both benign and not defects:

- `:ios-export:tasks --all` fails with `Gradle#projectsEvaluated(…) cannot be executed in the
  current context` (KGP 2.5.0-Beta2 + `org.gradle.configureondemand=true` + `tasks --all`).
  It is a task-listing artefact; ordinary task graphs configure fine.
- `kotlin-native-nuget 0.10.0` warns that Kotlin 2.5.0-Beta2 is newer than it was tested
  with (2.4.20).

### 3.2 Characterisation lane (external shim, not a qualified build): BLOCKED AT LINK

A one-line Gradle **init script** outside the repository adds `common/src/iOSMain/kotlin` to
the `iosMain` source set — reproducing exactly what macOS sees through case-insensitivity.
No application file is touched; the manifest and scripts live in this directory.

Results, in order:

1. `:common:compileKotlinIosSimulatorArm64` → **BUILD SUCCESSFUL in 15 s.**
   So Kotlin/Native *can* compile this app's Apple klibs on `linux-x86_64` with the stock
   compiler; the case-sensitivity defect was the only compile blocker.
2. `:ios-export:embedSwiftExportForXcode` without an Xcode environment →
   `Please run the embedSwiftExportForXcode task from Xcode ('SDK_NAME', 'CONFIGURATION',
   'TARGET_BUILD_DIR', 'ARCHS' and 'FRAMEWORKS_FOLDER_PATH' not provided)` — expected; this
   task is Xcode-driven by design.
3. With a synthesised Xcode environment (`scripts/prepare-swift-export.sh`), Swift Export
   runs the whole code graph successfully — `iosSimulatorArm64SwiftExport`,
   `compileSwiftExportMainKotlinIosSimulatorArm64` — and then stops:

```
> Task :ios-export:linkSwiftExportBinaryDebugStaticIosSimulatorArm64 SKIPPED
> Task :ios-export:mergeIosSimulatorDebugSwiftExportLibraries SKIPPED
> Task :ios-export:copyDebugSPMIntermediates FAILED

Input file does not exist … property 'library' specifies file
  'ios-export/build/MergedLibraries/iosSimulator/Debug/libShared.a' which doesn't exist
```

**Apple binary linking is disabled on a Linux host** by the Kotlin Gradle plugin. Kotlin
klib compilation is cross-host capable; producing an Apple binary is not. This is the
documented Kotlin/Native restriction, and the workspace's `kotlin-linux-apple` integration
is the mechanism that lifts it — by patching `native-utils` so the Apple target's *binary*
enablement, linker and sysroot are wired to a Linux tool view.

That integration supports **Kotlin 2.4.10, 2.4.20 and 2.4.21 only**
(`scripts/build-fast.sh`), and `scripts/prepare.sh` rejects non-`x.y.z` versions outright.
PeopleInSpace pins **2.5.0-Beta2**:

```
$ grep -E '^\s+2\.[0-9]+\.[0-9]+\) commit=' $KOTLIN_LINUX_APPLE/scripts/build-fast.sh
  2.4.10) commit=5687445832cd835b4509b9fbc264cdf1a8201093
  2.4.20) commit=890ac1d94fdb80eb85f0eeb5be5e4352df987b2f
  2.4.21) commit=9180ce6a7a7d3627f88b424717583f28ddca052d
```

There is therefore no patched `native-utils` (and no matching toolchain view) for this app's
compiler release, and the app cannot reach a `.app`, an `.ipa` or an `.dSYM` on this platform
at this revision.

### 3.3 What was *not* executed

Debug/Release simulator `.app`, ARM64 device `.ipa` + `.dSYM`, and
`:common:iosSimulatorArm64Test` were **not** produced: every path to them ends at the skipped
Apple binary link. The KMP iOS unit-test task is additionally annotated by the pinned KGP:
`Task 'iosSimulatorArm64Test' for target 'ios_simulator_arm64' cannot run on the current host
(linux-x86_64). Reason: simulator tests require macOS`.

---

## 4. Runtime qualification (Phase C) — NOT EXECUTED

No `.app` was built, so `x86sim` was booted only as part of runner provisioning; nothing was
installed, launched, inspected through the accessibility tree, backgrounded, relaunched or
checked for persistence. **No claim is made about SwiftUI, Compose Multiplatform, Skia/Metal,
MapKit or SQLDelight behaviour on `x86sim` for this application.**

The runtime lane is fully authored and ready to run the moment an `.app` exists:
`runtime-sim` and `performance` in the in-repo workflow boot `x86sim-ci.sh` in 1x/2x, open
the pinned `ui-test-actions` session with `ios-backend=x86sim`, install the app through
`app.install`, and drive [`uita/people_in_space_suite.py`](./uita/people_in_space_suite.py).

## 5. Functional UI qualification (Phase D) — NOT EXECUTED on iOS

The suite is written and syntax/schema-validated (`--self-test`: 10 journeys, valid report),
covering astronaut list (`personN` accessibility ids), detail view, ISS tab with
coordinate-change detection across the 10 s poll, tab switching, background/foreground,
terminate/relaunch, SQLDelight cache persistence and an offline/error path. It could not be
executed without an app bundle.

Adjacent evidence that the *shared* layer is sound on Linux: the app's own
`:common:jvmTest` passed with its unmodified configuration —

```
UiStateFlowsTest            tests=5 skipped=0 failures=0 errors=0
ComposeMultiplatformUiTests tests=3 skipped=0 failures=0 errors=0
ISSPositionUiTests          tests=5 skipped=0 failures=0 errors=0
```

This exercises the view-model state machine, the Compose UI test harness and the coordinate
formatting on the JVM. It says nothing about iOS rendering or Darwin networking.

## 6. Performance and stability (Phase E) — NOT EXECUTED

No app to measure: no cold/warm launch timings, no FPS/frame cadence, no CPU/RSS sampling, no
1x/2x comparison, no stability soak.

---

## 7. Issue filing

Platform issues go to **`ios-linux/xtool`** only — never to `xtool-org/xtool`. Application
repositories are never used for qualification findings.

| Finding | Disposition |
|---|---|
| Apple Swift Export static-binary linking skipped on Linux; `kotlin-linux-apple` covered only Kotlin 2.4.x | Filed: [`ios-linux/xtool#17`](https://github.com/ios-linux/xtool/issues/17). **Resolved** in the integration at `553eb29`: the link task now executes and produces `libSwiftExportBinary.a`. |
| Swift Export **packaging** missing on Linux: `embedSwiftExportForXcode` expects `MergedLibraries/<platform>/<config>/libShared.a` that no task produces, and no step assembles the generated Swift modules (`Common`, `KotlinRuntimeSupport`, `KotlinCoroutineSupport`) for the host | Filed: [`ios-linux/xtool#41`](https://github.com/ios-linux/xtool/issues/41) — with the exact task graph, artifact paths and the three `swiftc`/module-map requirements discovered while reproducing. Duplicate check against all open `ios-linux/xtool` issues at filing time. |
| `src/iOSMain` not compiled on Linux | **Not filed.** Application-side: a directory name that only resolves on a case-insensitive filesystem. Reproducible with any Kotlin version, independent of `xtool`, `x86sim`, `metal2vulkan` and `ui-test-actions`. It is documented in this report and in the app-side note on the issue. |
| `:ios-export:tasks --all` + configure-on-demand failure | **Not filed.** Harness/task-listing artefact of KGP + `tasks --all`; ordinary task graphs are unaffected. |
| `kotlin-native-nuget 0.10.0` "newer than tested" warning | **Not filed.** Informational plugin warning; no failure observed. |

---

## 8. What would unblock this application

1. **App-side:** rename `common/src/iOSMain` → `common/src/iosMain` (upstream change). This is
   a one-directory rename that is a no-op on macOS and a fix everywhere else.
2. **Platform-side:** extend `integrations/kotlin-linux-apple` to Kotlin 2.5.0-Beta2 —
   a patched `native-utils` built from the matching upstream commit, plus the
   `public-tool-inputs/kotlin-2.5.0-Beta2.sha256` release manifest and a relaxed
   `KOTLIN_VERSION` pattern for pre-release versions.
3. **Then:** the authored lanes take over unchanged —
   `scripts/prepare-swift-export.sh` (Swift Export staging), `xtool.yml` (SwiftUI host,
   `-lsqlite3`, MapKit, iOS 18 floor), `xtool dev build --ipa`, `runtime-sim`
   (1x install/launch/lifecycle) and `performance` (1x vs 2x).

## 8. Re-run readiness

`run-qualification.sh` is ready to re-execute unattended. The moment a 2.5.x-capable
`kotlin-linux-apple` lands, the same dispatch command exercises the previously skipped link:

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-07-people-in-space -f app_slug=07-people-in-space \
  -f script_relpath=apps/07-people-in-space/run-qualification.sh \
  -f phase=build -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=true -f extract_macos_sdk=false
```

- The script already imports the patched backend through `XTOOL_NATIVE_TOOL` when
  `$KOTLIN_LINUX_APPLY/build-fast.sh` advertises the pinned Kotlin version, and falls back to
  the stock wrapper otherwise; no edit is needed to switch once support exists.
- If the link succeeds, `lane2` moves from `failed` to `swift-export-produced` → `app-produced`,
  the report's build verdict is re-derived from the new receipts, and `phase=all` with
  `fetch_ios_runtime=true` then runs install/launch/lifecycle and the 1x/2x performance lanes.
- The existing-configuration verdict stays separate: it only changes if the application
  renames `common/src/iOSMain` → `common/src/iosMain`.

---

## 9. Read-only compliance

- The application checkout is cloned into `$WORK_DIR` at the pinned commit and never edited;
  `scripts/verify-source-pin.sh` fails the run on any modification other than the harness's
  own `.option-a/` directory.
- `xtool`, `x86sim`, `metal2vulkan`, `ui-test-actions` and the Apple SDK/runtime were used
  exactly as pinned; nothing was patched or reconfigured.
- The characterisation lane's init script lives outside the application tree and is labelled
  throughout as non-qualifying.
- All writes in `p2pKit/fb3cbgcbnf` are confined to `apps/07-people-in-space/**` and
  `.github/workflows/qualify-07-people-in-space.yml`. No file was written under `/tmp`.

## 10. Artefact index

| Path | Contents |
|---|---|
| `run-qualification.sh` | Central-runner Phase B–E script (verdict + characterisation lane + runtime stub) |
| `xtool.yml` | External Option A manifest for the SwiftUI host (Swift Export inputs via `extraSwiftFlags`/`extraLinkerFlags`) |
| `scripts/prepare-swift-export.sh` | Runs `embedSwiftExportForXcode` with a synthesised Xcode environment, discovers and stages the Swift modules + static archive |
| `scripts/verify-source-pin.sh` | Read-only guard: pinned commit, clean tree, unchanged build-system assumptions |
| `scripts/validate_manifest.py` | Manifest ↔ pinned-tree cross-check |
| `scripts/uita-session.sh` | Starts/stops the pinned UITA session around client steps |
| `scripts/summarize.py` | Aggregates sanitized receipts |
| `uita/people_in_space_suite.py` | Phase D journeys (10) with JSON report |
| `FEATURE_INVENTORY.md`, `CHECKPOINT.md`, `PROVENANCE.json` | Source of truth for scope, phase state and pins |
