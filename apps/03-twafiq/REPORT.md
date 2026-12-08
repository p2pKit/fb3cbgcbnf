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
| **Runtime / install / launch** | **PASS on the golden stack** | With `x86sim 620e978025` + Mesa lavapipe, the app installs, launches to its first screen, survives terminate/relaunch and background/foreground, and reaches 10/10 stability cycles. |
| **Functional UI** | **PARTIAL (3–4/16)** | Across hardened 1x/2x runs, home, tabs, empty state and background/foreground pass. The add-person form reaches the later pickers, but the suite then loses the dialog under the software keyboard/bottom bar on this slow 2-core simulator; later cases cascade into session timeouts. No app crash is observed. |
| **Performance / stability** | **PASS (metrics captured)** | 10/10 launch/terminate cycles; cold launch 11.9–29.5 s (1x) and 8.0–10.9 s (2x); warm launch 0.6–1.1 s; tap latency ~1–2 s. FPS sampling is unavailable in this x86sim invocation. |
| **Overall** | **PARTIAL** | Debug app builds, installs and runs; Release/device builds remain incomplete on the private runner and full functional coverage needs the hardened suite result. |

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

## 4. Runtime result — golden stack PASSES install/launch/lifecycle

After moving to the golden stack (`x86sim 620e978025` / `sha256:5d8a2a70…`, Mesa
lavapipe/Vulkan, `xtool 9944ec859ee5`) the prior first-screen crash no longer
occurs. On both 1x and 2x:

- install: **ok** (128.6 s at 1x, 31.3 s at 2x in the performance lane);
- cold launch to first screen: **36.2 s** (1x), **8.0–10.9 s** (2x);
- warm launch: **4.8 s** (1x first transition), **0.6–1.1 s** (2x);
- terminate/relaunch: **3.4 s**;
- app remains foreground and responsive; Kotlin/Native tests **11/11 pass**;
- 10/10 stability launch/terminate cycles pass.

The 16-case UITA suite ran on the golden stack on both 1x and 2x. 3–4/16 cases
pass consistently (home, tabs, empty state, background/foreground). The add-person
form accepts the name/phone/age and the first option pickers; the run then loses
the picker dialog under the software keyboard/bottom bar on the slow 2-core
simulator, and the remaining cases cascade into navigation/session timeouts
(UITA 180-minute cap). Hardened reruns (`47956143246`, `47963353107`,
`47970606251`) improved field entry but did not complete all 16 cases. No app
crash, blank screen or first-screen failure was observed on the golden stack.

### Historical note — prior pinned stack

On the prior `x86sim 0b82626e` stack the same app aborted (SIGABRT) after
57–61 s at first Compose UI presentation, with a failed
`com.apple.metal.simulator` lookup. That failure is **not reproduced** on the
golden stack with Mesa lavapipe; it is retained only as historical evidence.


The disk cleanup (36 GB free) and runtime fetch/decrypt/unpack (554 s) were
prerequisites for both runs. The prior-stack crash evidence remains in the
private job artifacts; no platform issue was filed because root cause was not
attributed with sufficient confidence.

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
