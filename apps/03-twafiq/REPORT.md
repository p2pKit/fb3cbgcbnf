# 03 — Twafiq: iOS Linux compatibility qualification report

**Application:** Twafiq (Arabic-first, offline matchmaking management)
**Repository:** `Apdelrahman1911/twafiq` (private)
**Pinned revision:** `1785d95b792aae529a5b9036edbe69ac833a11e3`
**Qualification branch:** `qualify/ios-linux-campaign`
**Execution:** GitHub Actions `ubuntu-24.04` only; no macOS fallback; no local builds.
The private app is **not** run in the public centralized campaign runner; all source-touching execution stays in `Apdelrahman1911/twafiq`.
**Pinned platform:** `xtool 4af76c8807293861beb9fe948b781477ec3d35bf` · `x86sim 0b82626e615b3f3547b6d52e8d2c9a41e78e8391` · `metal2vulkan e6a538c6b` · `ui-test-actions eb4aa1116513de6228b23a599782a7a2c2e16f41` · Xcode `27.2 / 27B52` · iOS Simulator `24B8117`
**Date:** 2026-12-07

## Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build qualification** | **PARTIAL — Debug simulator PASS; Release simulator and device IPA not completed** | The Debug ARM64 simulator `.app` was built and structurally verified. Release simulator and arm64 iPhoneOS Release reached a successful Gradle compile, but the private 2 vCPU / 8 GB runner shut down during the xtool link even with a 16 GiB swapfile. |
| **Runtime / install / launch** | **FAIL on the prior pinned stack; new-stack re-run pending** | On the prior pinned stack the app installed and launched on both 1x and 2x, then aborted (SIGABRT) after 57–61 s without presenting its first screen. A re-qualification on the `main@9081a38` platform stack was started but was still in simulator boot at handoff. |
| **Functional UI** | **NOT EXECUTED** | The app UI never appeared; the 16-case suite could not start. |
| **Performance / stability** | **NOT MEANINGFUL** | Cold/warm launch-to-ready timed out; 10/10 stability cycles failed; no FPS samples. |
| **Overall** | **FAIL / INCOMPLETE** | The Debug app builds and installs, and the Kotlin/Native tests pass, but the app crashes at first Compose UI presentation on the pinned simulator. Release/device builds also remain incomplete on the private runner. |

No platform defect is claimed. Nothing was filed in
`p2pKit/fb3cbgcbnf/issues` or `ios-linux/xtool/issues`, because the blockers are
runner-resource limits, not reproducible defects in `xtool`, `x86sim`,
`metal2vulkan`, or `ui-test-actions`.

## 1. Phase A — complete

- **Build system:** Gradle `9.4.1` wrapper (SHA-256 pinned) with Kotlin
  Multiplatform `2.4.10`, Compose Multiplatform `1.11.1`, Material 3, Koin
  `4.2.2`, Navigation 3, Room `2.8.4` + bundled SQLite `2.6.2`, kotlinx
  coroutines/datetime/serialization.
- **iOS host:** one Xcode project whose only custom phase runs
  `:shared:embedAndSignAppleFrameworkForXcode`; two Swift files embed the Compose
  `UIViewController`; a **static** Kotlin framework named `Shared`; deployment
  floor 15.0; device family 1,2; bundle identifier and localized display name
  redacted here; `PrivacyInfo.xcprivacy`; app icon and accent color.
- **No platform-hostile dependencies:** no CocoaPods, Carthage, SwiftPM,
  `.xcframework`, cinterop `.def`, custom native build script, network client,
  backend, account system, permissions, push, StoreKit, widgets/extensions,
  App Intents, camera/BLE/NFC/Face ID. The iOS surface is the standard KMP +
  Compose path the pinned toolchain targets.
- **Inventory:** 14 Gradle modules, 71 Kotlin files (~27.2k lines), 27 test files
  and 279 source `@Test` annotations; the JVM/Android-host run executed 290 tests.

See [`FEATURE-INVENTORY.md`](./FEATURE-INVENTORY.md).

## 2. Prepared qualification pipeline

The isolated branch adds only qualification scaffolding; no app file changes:

| Artifact | Purpose |
|---|---|
| `.qualification/xtool.yml` | External `xtool` v2 manifest reproducing the Xcode target: bundle/deployment/Info.plist/orientations/icon/privacy manifest/Swift sources, `:shared` static framework, Compose resources |
| `.qualification/gradle-bridge` | Routes `xtool`'s Gradle calls through the pinned Linux Kotlin/Native 2.4.10 overlay |
| `.qualification/kotlin-linux-apple/` | Linux-host Apple-destination / Xcode SDK + linker provider, SHA-256 pinned |
| `.qualification/scripts/build-ios.sh` | Decrypts the Xcode store, installs the slim SDK, stages the overlay, builds Debug/Release simulator `.app` and arm64 iPhoneOS Release `.ipa`/`.dSYM`, verifies bundle and Mach-O |
| `.qualification/ui/run-simulator.sh` + `twafiq_suite.py` | Install, cold/warm launch, kill/relaunch, background/foreground, AX tree, 16 independent functional cases |
| `.qualification/ui/run-perf.sh` | Install, 5 cold + 5 warm launches, FPS, tap latency, CPU/RAM, 10 stability cycles at 1x and 2x |
| `.qualification/scripts/run-native-tests.sh` | Kotlin/Native common tests in the guest |
| `.github/workflows/qualify-ios-linux-campaign.yml` | `probe` / `build` / `full` / `runtime` modes; pinned actions/images; secret presence booleans only |

Source-integrity guard: the build refuses to run unless every app-owned path is
byte-identical to the pinned commit (only `.qualification/**` and the workflow may
differ). Branch head used: `9baa511`.

## 3. Phase B — build results

### Debug simulator: PASS

- ARM64 iOS-simulator `.app` built and exported: **74 MB** app, 22.3 MB tar,
  11.8 MB dSYM, 15.8 MB Kotlin/Native test executable.
- Build time **401.5 s**, peak RSS **4.85 GB**.
- Bundle verification: **all PASS** — thin arm64 Mach-O, `LC_BUILD_VERSION`
  platform 7 (iOS Simulator), minimum iOS 15.0, correct executable, deployment
  floor, iPhone+iPad family, localizations, privacy manifest, icon/asset catalog,
  Compose resources present, and the Kotlin `Shared` framework correctly **not**
  embedded (static linkage confirmed by the receipt).
- Kotlin/Native common-test executable linked successfully (23 tasks,
  1 m 51 s) after disabling the unused SwiftPM import link dump.

### Release simulator and arm64 iPhoneOS Release: NOT COMPLETED

- Both jobs reached `BUILD SUCCESSFUL` for the Gradle pre-link compile
  (`74 actionable tasks`) and then entered the xtool link.
- A 16 GiB swapfile was added and unused preinstalled SDKs were removed before
  linking. The runner still terminated with **"The runner has received a
  shutdown signal"** (exit 143) 6–10 minutes into the link; no artifact upload was
  produced.
- The runner reports **2 threads and 8 GB RAM** (private free-tier runner), not
  the 4 vCPU / 16 GB assumed by the campaign baseline. Physical RAM, not just
  swap capacity, is the limiting factor for Release/device Kotlin/Native linking.
- No application build error was observed; the compile phase is green.

### Host tests: PASS

32 suites / 290 tests, 0 failures, 0 errors, 0 skipped; Android debug APK
assembled. This is not an iOS runtime result.

## 4. Runtime result — reproducible launch crash (prior pinned stack)

> **New-stack re-run:** the workflow now carries the golden stack
> (`xtool 9944ec859ee5`, `x86sim 620e9780253…/sha256:5d8a2a70…`, `actool` checkout
> `eed7fa69…`) plus Mesa lavapipe/Vulkan (`mesa-vulkan-drivers`, `vulkan-tools`).
> Run `47940523171` was dispatched; on the private 2 vCPU runner it was still in
> simulator boot after ~45 minutes at handoff, so no new-stack runtime verdict is
> claimed. The evidence below is from the prior pinned stack.

The qualification-only cleanup freed the disk (72 GB root: 36 GB free) and the
pinned iOS 27.2 runtime downloaded, decrypted and unpacked successfully. The
Apple simulator parts were extracted, the device booted, and the Debug app was
installed on both 1x and 2x.

| Step | 1x | 2x |
|---|---|---|
| Install | 68.5 s, `ok` | 102.4 s, `ok` |
| Cold launch | pid assigned; ready never reached | pid assigned; ready never reached |
| App process | **SIGABRT after 57.4 s** | **SIGABRT after 61.5 s** |
| Accessibility tree | SpringBoard only | SpringBoard only |
| Kotlin/Native tests | **11/11 pass** | not applicable |
| Stability cycles | 0/10 | 0/10 |

Crash evidence (sanitized): the abort occurs during SwiftUI/UIKit layout while
inserting the hosted Compose view controller
(`UIViewController _setViewAppearState:`, `_UIHostingView` managed subview),
with `libc++abi` `std::terminate` / `__cxa_throw` in the backtrace. Immediately
before the abort the os_log records a failed bootstrap lookup for
`com.apple.metal.simulator` (`xpc_error=3`). No Kotlin exception or app-level
error is logged. The app's own Kotlin/Native test executable passes in the same
guest.

This is a reproducible runtime failure of the app's first Compose UI
presentation on the pinned simulator, not a disk or capacity issue. Root cause
was **not** attributed with sufficient confidence to `x86sim`/`metal2vulkan`
versus Compose/iOS-27.2 interop, so no platform issue was filed. A macOS
reference or a minimal Compose fixture on the same runtime would be required to
separate the components.

Phases C (full lifecycle), D (16-case functional UI) and E (performance) could
not proceed because the app UI never appeared. The drivers remain ready.

## 5. Remedy required

The qualification needs a runner with:

- **4 vCPU / ≥16 GB physical RAM** for Release/device Kotlin/Native linking (the
  current 2 vCPU / 8 GB runner still shuts down the link even with a 16 GiB
  swapfile), and
- **≥36 GB free disk** (already achieved; runtime download/decrypt/unpack now
  succeeds).

For the runtime failure, a macOS reference or a minimal Compose fixture on the
same pinned runtime is the next diagnostic step; it is not a runner-capacity
issue.

A standard public-repo `ubuntu-24.04` runner (4 vCPU / 16 GB) satisfies both; this
private repository's free runner does not. The private source cannot be moved to
a public runner, so either a larger private runner or an explicitly approved
private-execution lane is required. This is an environment prerequisite, not an
application or platform defect.

## 6. Read-only and confidentiality attestation

- No application source, `iosApp/`, Gradle file, dependency, `xtool`, `x86sim`,
  `metal2vulkan`, `ui-test-actions`, or Apple SDK/runtime was modified.
- The branch differs from `1785d95` only by `.qualification/**` and the
  qualification workflows; `preflight` asserts this on every run.
- No secret value is read, printed, logged, or uploaded; the workflow reports
  `yes`/`no` presence only.
- Private screenshots, accessibility trees, UI labels, source snippets, bundle
  identifiers and data remain in `Apdelrahman1911/twafiq` job artifacts. This
  public report contains only sanitized structural and verdict information.

## 7. Evidence index

| Evidence | Location |
|---|---|
| Source pin and read-only proof | private `preflight` artifact |
| Credential presence booleans | private `preflight` artifact |
| Host tests (290/290) | private `twafiq-host-tests` artifact |
| Debug simulator `.app`, dSYM, receipt, bundle verification | private `twafiq-debug-export` + `twafiq-build-evidence-debug` |
| Runtime artifact download and applesim extraction | private runtime job logs |
| Disk capacity and AEA ENOSPC | private runtime job logs + `evidence/disk.txt` |
| Build-only run | https://github.com/Apdelrahman1911/twafiq/actions/runs/47744449743 |
| Full-run debug build | https://github.com/Apdelrahman1911/twafiq/actions/runs/47738026466 |
| Runtime attempts (blocked) | https://github.com/Apdelrahman1911/twafiq/actions/runs/47743645522 · https://github.com/Apdelrahman1911/twafiq/actions/runs/47746297333 |
| Private branch | `Apdelrahman1911/twafiq@qualify/ios-linux-campaign` |
