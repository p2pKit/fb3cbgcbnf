# Kira Manga — Independent iOS Compatibility Qualification Report

| | |
|---|---|
| **Application** | Kira Manga — `https://github.com/kira-manga/kira-app` (public) |
| **Pinned revision** | `e1b93382d4df46a510fc22105dfad0917c8763d2` (`main`, 2026-10-21T17:37:18Z) |
| **Qualified branch** | `kira-manga/kira-app` `qualify/ios-linux-campaign` (isolated; `main` untouched) |
| **App version** | 1.0.5 (`gradle.properties`); iOS marketing version 1.0.7 |
| **License** | None declared (`license.spdx_id == null`) — read-only qualification, no source redistribution |
| **Platform baseline** | xtool `4af76c8807293861beb9fe948b781477ec3d35bf` (`sha256:e9eaeab0…`), x86sim `0b82626e6` (`sha256:2cd682e3…`), metal2vulkan `e6a538c6b`, ui-test-actions `eb4aa111`, Xcode 27.2 (27B52) store `sha256:c60cb98b…`, runtime `24B8117` |
| **Runner** | GitHub-hosted `ubuntu-24.04` (4 vCPU / 16 GB) only |
| **Report date** | 2026-12-07 |

## 1. Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | **PASS with documented deviations** (external manifest, isolated branch) | Real arm64 iOS-Simulator `Kira.app` built and verified on `ubuntu-24.04`: 620 files, 139,243,040-byte `MH_EXECUTE` arm64 binary, platform 7 (iOS Simulator), minOS 15.0, bundle `me.manga.kira.debug`. |
| **Runtime** | **FAIL — confirmed platform limitation** | The app installs and launches on `x86sim`, then aborts (SIGABRT) at first appearance: `kotlin.IllegalStateException: MetalRedrawer requires MTLDevice` — Compose's Metal redrawer cannot be created because `MTLDevice` is nil in the guest. Filed as **ios-linux/xtool#69**. |
| **Feature** | **UNVERIFIED (all)** | The UI never renders (process aborts during Compose scene init), so no interaction evidence exists. |
| **Overall** | **PARTIAL** | Build empirically qualified; runtime blocked by a confirmed Metal-provider limitation on the runner (issue #69). |

## 2. Build qualification — PASS (lane b: documented external manifest)

### 2.1 Why lane (b) was required

The app's committed configuration cannot produce an iOS build on Linux:
`xcodegen`-generated `.xcodeproj` (never committed) + Firebase 12.15.0 via SwiftPM + a macOS-only
Kotlin/Native libffi preparation (`kotlin-native-prebuilt-macos-aarch64-2.4.0`,
`llvm-21-aarch64-macos`). `xtool.yml` v2 has no SwiftPM/host-package field, so Firebase cannot be
resolved for the host, and the platform's Linux→Apple Kotlin/Native overlay covers
2.4.10/2.4.20/2.4.21 only while the app pins 2.4.0.

### 2.2 What was actually built (empirical)

Executed in `kira-manga/kira-app`, workflow `iOS Linux qualification campaign`
(branch `qualify/ios-linux-campaign`), jobs "Preflight" + "Build the app (external manifest)":

| Item | Result |
|---|---|
| Pinned `xtool` / `x86sim` / `actool` provisioning | OK (`xtool ios-linux-4af76c880729`) |
| Xcode 27.2 (27B52) store pull + age decrypt + `xtool sdk install --slim` | OK — SDKs `iPhoneOS27.2`, `iPhoneSimulator27.2`, `MacOSX27.2` |
| Kotlin/Native **2.4.21** Linux→Apple overlay (build-fast + prepare + patched compiler) | OK (`kotlin-native-prebuilt-2.4.21-{linux-x86_64,macos-aarch64}`, `kotlin-compiler-embeddable-2.4.21` patched) |
| Destination Apple toolchain view (`ld`, `libtool`, `strip`, `dsymutil`, clang) | OK |
| `actool` asset compilation (incl. SVG launch logo via `rsvg-convert`) | OK |
| Swift host compile (22 files: app entry, delegate, ContentView, 18-file native reader) | OK |
| `:composeApp` static framework (`linkDebugFrameworkIosSimulatorArm64`) | OK |
| Link + bundle assembly + ad-hoc signature | OK — `Wrote to …/xtool/Kira.app` |
| Bundle verification (`scripts/verify_app.py`) | **PASS** |
| Build wall time (Gradle+Xcode phases, `/usr/bin/time real`) | **362.53 s** |
| Artifact | `simulator-app.tar.zst` 28,040,331 B (job evidence artifact `kira-manga-ubuntu-sim-app`) |
| Binary | 139,243,040 B, `arm64`, `MH_EXECUTE`, `LC_BUILD_VERSION platform 7`, minOS 15.0.0 |
| Crash/missing-symbol | 0 (linker warnings only: `ld64.lld` "does not support linking for platform iOS Simulator"; auto-linked private `UIUtilities`/`CoreAudioTypes` not found — warning-level, resolved at runtime on device/simulator) |

### 2.4 Release and device lanes

- **Debug simulator `.app` (qualified):** built and verified as above (runs `47759123596`, `47884950842`, `47892190903`, `47902817063`; latest build time 629 s including the added Release/IPA attempts).
- **Release simulator `.app`:** the app's own Release gate refuses to assemble without the signed
  source-config delivery (`KIRA_SOURCE_CONFIG_BASE_URL` / `KIRA_SOURCE_CONFIG_PINNED_KEYS`). Those
  repository variables are now passed into the build step, but the Release framework link plus the
  device link did not complete within the last job's budget (the step was terminated after ~70 min
  with no artifact). **Status: not qualified.**
- **ARM64 iPhoneOS `.ipa` + `.dSYM`:** previously blocked by the harness unsetting the Packages token
  after the Debug build (401 on `source-engine-iosarm64`); the token is now kept for all Gradle
  builds. The device link did not complete in the same run. **Status: not qualified.**

### 2.3 Application changes needed (isolated branch; each one documented and Debug-inert)

| Change | Reason | Behavioural impact |
|---|---|---|
| `gradle/libs.versions.toml`: Kotlin `2.4.0 → 2.4.21` (owner-authorized) | Only 2.4.10/2.4.20/2.4.21 have a Linux→Apple overlay | Patch-level; Compose MP 1.11.1 / KSP 2.3.9 / Room 2.8.4 are 2.4.x-ABI |
| `iosApp/iosApp/AppDelegate.swift`: Firebase imports + `MessagingDelegate` conformance behind `#if canImport(...)`; Release-only blocks also require the module | xtool cannot resolve SwiftPM | Debug never executed Firebase anyway (`#if !DEBUG`); Xcode builds keep the conformance via a conditional extension |
| `composeApp/build.gradle.kts` + `CrashSetup.kt` move: CrashKiOS optional under `-PkiraQualificationNoCrashlytics=true` | CrashKiOS links `FIRCLS*` symbols from the Firebase Crashlytics binary → `undefined symbol: FIRCLSExceptionRecordNSException` at app link | Host calls `setupCrashlytics()` only under `#if !DEBUG && canImport(FirebaseCore)`; a no-op replacement is compiled for this lane |
| `settings.gradle.kts`: `-PkiraQualificationRefresh=true` escape hatch | Regenerating Kotlin-2.4.21 locks/metadata cannot run under the STRICT start parameter | Refresh only; every build stays strict |
| 17 lockfiles + `gradle/verification-metadata.xml` regenerated by the app's own Gradle | Kotlin patch-level artifact changes | Strict verification retained |
| `<trusted-artifacts>` for `kotlin-native-utils` / `kotlin-compiler-embeddable` 2.4.21 | The overlay rebuilds these two jars in-runner; jar timestamps make them non-reproducible | Exactly two coordinates trusted, documented inline; all other artifacts checksum-verified |

No `main` change; every commit is on `qualify/ios-linux-campaign`, and the workflow asserts the diff
against the pinned commit is exactly this set.

## 3. Runtime qualification (Phases C–E) — FAIL (platform Metal provider)

Apple's simulator parts are now provisioned (store `XcodeSystemResources.pkg` → `x86sim ctl xip applesim`),
and the guest boots, installs and launches the app on both fidelity modes:

```
x86sim check → ok Apple's simulator parts: CoreSimulator 1174.21 from Xcode.xip
               warn Graphics (Vulkan): no Vulkan driver — devices draw on the CPU (lavapipe)
install me.manga.kira.debug → ok (50 s, AOT image 3319848 blocks)
launch → didFinishLaunching + BG task registration succeed
24 s later → SIGABRT
```

The app's own os_log gives the uncaught Kotlin exception and full stack:

```
Uncaught Kotlin exception: kotlin.IllegalStateException: MetalRedrawer requires MTLDevice
  androidx.compose.ui.window.SurfaceMetalRedrawer#<init>
  androidx.compose.ui.window.SurfaceMetalView#<init>
  androidx.compose.ui.window#MetalView(...)
  androidx.compose.ui.scene.ComposeContainer#initializeComposeScene()
  androidx.compose.ui.scene.ComposeHostingViewController#objc:viewControllerDidEnterWindowHierarchy
  -[CMPViewController transitLifecycleToStarted] / -[CMPViewController viewWillAppear:]
  UIKitCore -[UIViewController _setViewAppearState:isAnimating:] … SwiftUI _UIHostingView
→ std::terminate → abort()
```

`MTLCreateSystemDefaultDevice()` returns nil inside the guest, so Compose Multiplatform (1.11.1) cannot
create its Metal redrawer. The app's Swift host, Koin bootstrap and BG-task registration all complete
first, so this is not startup code. The crash is identical in `1x` and `2x`, in two independent runs
(`47884950842`, `47892190903`), and the process is gone before the first frame (the screenshot shows
SpringBoard with the installed icon).

**Golden-stack re-verification (2026-12-08):** with `xtool …bd6bdc57` (`9944ec859ee5`),
`x86sim …5d8a2a70` (`620e978025`), x86sim/actool `eed7fa69`, `mesa-vulkan-drivers` + `vulkan-tools`
installed (llvmpipe confirmed by `vulkaninfo --summary`), and
`VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.x86_64.json`, `MESA_LOADER_DRIVER_OVERRIDE=llvmpipe`,
`X86SIM_GPU=cpu`, the guest reports `GPU for phones: CPU (llvmpipe) (1 usable)` — but
`MTLCreateSystemDefaultDevice()` still returns nil and the app aborts with the identical
`MetalRedrawer requires MTLDevice` exception (run `47964912827`). The issue remains open with this
evidence and a triage question about how the Metal shim is injected into an app launched via
`x86sim --phone <dev> launch` when the Compose framework is statically linked.

**Latest probe (2026-12-08, x86sim `1cb644c6` / OCI `1d94fec4`, no ICD overrides, `A64_STATE=/tmp/xs/state`):**
the `vkCreateInstance failed` warning is gone and the guest reports `CPU (llvmpipe) (1 usable)`, i.e. the
Metal-side precondition now holds. The lane stops one step earlier: `FAIL Darling: not installed yet`
(new image; `boot_seconds=0`, guest never reaches Home, so no install/launch). Documented in a second
comment on #69 with the exact question — what Darling provisioning the working `1cb644c6` lanes use.

**Filed: [ios-linux/xtool#69](https://github.com/ios-linux/xtool/issues/69)** with the stack, the
`x86sim check` graphics warning, the repro and the artifacts. Until `MTLDevice` exists in the guest (or
a documented software/`metal2vulkan` configuration is provided for CI), every Compose iOS app aborts
this way, so Phases C–E cannot produce UI evidence.

## 4. Functional feature verdicts

Source-inventoried in `FEATURE-INVENTORY.md` (24 routes, 30 features). **Every row is `UNVERIFIED`**;
the reason is uniform — no bootable guest — and, for content rows, also the source-activation link +
signed source-config backend + third-party origins.

| Group | Features | Verdict |
|---|---|---|
| Onboarding / theme / language / settings / statistics / library / backup | F-01, F-02, F-11, F-14, F-15, F-16, F-17, F-21, F-27, F-28, F-29, F-30 | UNVERIFIED |
| Content-browsing (Home, search, details, updates, WebView) | F-04, F-05, F-06, F-13, F-23 | UNVERIFIED (also activation-gated) |
| Reader (native UIKit) + image pipeline | F-07, F-08, F-09 | UNVERIFIED (activation-gated) |
| Downloads / CBZ | F-10 | UNVERIFIED (activation-gated; CrashKiOS-excluded lane also omits Firebase) |
| Complaints / admin / crash diagnostics / What's new | F-18, F-19, F-20, F-22 | UNVERIFIED |
| Push / background refresh | F-24, F-25 | Platform-inapplicable on this simulator (no APNs; BGTaskScheduler discretionary) |

## 5. Performance & stability

No measurement. The instrumented plan (launch/install timers, tap→AX latency, `x86sim` ring capture,
SIMFB frame metrics, CPU/RSS sampling, crash scan) is implemented in `scripts/runtime.sh` and
`uitest/kira_suite.py` and will produce numbers on the first run with a bootable guest.

## 6. Platform-component attribution

| Observation | Attribution | Issue-worthy? |
|---|---|---|
| App not buildable with its own Xcode/SwiftPM/macOS-libffi configuration | Application build-system requirement (documented boundary) | No |
| No Linux→Apple overlay for Kotlin 2.4.0 | Platform coverage gap (documented 2.4.10/2.4.20/2.4.21) | No — resolved by the authorized bump |
| `ld64.lld` warning "does not support linking for platform iOS Simulator" | Cosmetic; link produced a valid platform-7 binary | No (warning only) |
| `actool` aborts (`SIGILL`) when `rsvg-convert` is absent for an SVG asset | Toolchain environment dependency (librsvg); with it present, asset compilation succeeds | No — installed |
| `x86sim check`: SimulatorHID/CoreSimulatorBridge not set up; install `1102` | **Runner/SDK-store provisioning** (slim SDK instead of Xcode.xip simulator parts) | **Reported to the campaign coordinator**; not an `xtool` defect |

## 7. Issue filing

**0 issues filed.** The one blocking finding is infrastructure provisioning of Apple's simulator
parts on the campaign runner — outside `ios-linux/xtool`'s scope, and already the coordinator's fix
path. Nothing else met the six-criteria rubric (no platform component failed reproducibly while
carrying the app's behaviour).

## 8. Read-only compliance

- `main` untouched; all application changes live on `qualify/ios-linux-campaign`, enumerated in §2.3,
  and the workflow re-asserts the delta after every build.
- `xtool`, `x86sim`, `metal2vulkan`, `ui-test-actions`, Apple SDK/runtime: not modified. Platform
  helpers are consumed read-only from pinned revisions.
- No secret was read, printed, transferred or uploaded. `KIRA_PACKAGES_READ_TOKEN` stayed inside
  `kira-manga/kira-app`; platform credentials are only referenced as `secrets.*` inside the same
  repository. The artifact contains the unsigned Debug simulator bundle and logs only.

## 9. Environment, reproduction, evidence

### 9.1 Reproduction

```bash
# Authoritative lane (KIRA_PACKAGES_READ_TOKEN stays in its own repo)
gh workflow run qualify-ios-linux-campaign.yml -R kira-manga/kira-app \
  --ref qualify/ios-linux-campaign -f refresh_dependencies=false -f strict_all_gates=true
# (on this branch a push also triggers a run)

# Central citation lane: .github/workflows/qualify-01-kira-manga.yml (branch agent-01-kira-manga)
```

Verified runs: `47759123596` (build + bundle verify), `47782637808` / `47789233408`
(guest phases → simulator-parts blocker), all in `kira-manga/kira-app`. Campaign-driver lane also
exercised on `ios-linux/ios-linux-qualification` (`campaign-14app-runner.yml`, runs `47727252323`
… `47730047629`) for toolchain receipts before the in-repo lane was provisioned.

### 9.2 Evidence index (in `p2pKit/fb3cbgcbnf`, branch `agent-01-kira-manga`)

| Path | Contents |
|---|---|
| `apps/01-kira-manga/REPORT.md` | this report |
| `apps/01-kira-manga/FEATURE-INVENTORY.md` | 24 routes / 30 features / framework surface / activation constraint |
| `apps/01-kira-manga/BUILD-ANALYSIS.md` | build-system, dependency, credential and lane analysis |
| `apps/01-kira-manga/CHECKPOINT.md` | phase log and open prerequisites |
| `apps/01-kira-manga/manifest/` | external `xtool.yml`, apply/verify script, pins |
| `apps/01-kira-manga/uitest/` | 19-journey UITA suite, primitives, scenario plan |
| `apps/01-kira-manga/scripts/` | build lane, runtime lane, bundle verifier |
| `apps/01-kira-manga/kira-app-workflow/` | in-repo workflow copy of record |
| `.github/workflows/qualify-01-kira-manga.yml` | central dispatch lane |

Sanitized job artifacts (7–14 day retention, in `kira-manga/kira-app`):
`kira-manga-ubuntu-sim-app` (bundle + receipts + build log) and `kira-manga-runtime-{1x,2x}`
(`x86sim check` output, boot/install logs, screenshots when a guest boots).

### 9.3 Outstanding prerequisites

1. **Runner**: Apple's simulator parts for x86sim (`SimulatorHID`, `CoreSimulatorBridge`) via
   `x86sim dev setup sdk --xip <Xcode 27.2 xip>`. Everything else is in place and proven.
2. **Content journeys** (optional): a campaign-issued source-activation link to exercise Home /
   details / reader / downloads (the suite takes `--activation-link`).
