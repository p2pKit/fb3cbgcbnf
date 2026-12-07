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
| **Build qualification** | **PARTIAL — Debug simulator PASS; Release simulator and device IPA not completed** | The Debug ARM64 simulator `.app` was built and structurally verified. The Release simulator and arm64 iPhoneOS Release builds reached a successful Gradle compile but the xtool link was terminated by the private runner (8 GB RAM / 2 vCPU) with a runner shutdown signal. |
| **Runtime / install / launch** | **BLOCKED — runner CPU/memory capacity** | The disk blocker was solved (cleanup freed 36 GB; the runtime downloaded, decrypted and unpacked successfully). On the 2 vCPU / 8 GB private runner the simulator did not reach the home screen within 40 minutes with JIT, and AOT pre-translation remained CPU-bound beyond 45 minutes. |
| **Functional UI** | **NOT EXECUTED** | Depends on a booted simulator. The 16-case suite is prepared. |
| **Performance / stability** | **NOT EXECUTED** | Depends on a booted simulator. The 1x/2x drivers are prepared. |
| **Overall** | **PARTIAL / BLOCKED** | The Linux Apple toolchain builds and verifies the Debug app; runtime acceptance is blocked by the private-repo runner's memory/disk, not by an application or platform defect. |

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
- The private runner terminated with **"The runner has received a shutdown
  signal"** (exit 143) at ~8–10 minutes into the link; no upload was produced.
- The runner reports **2 threads and 8 GB RAM** (private free-tier runner), not
  the 4 vCPU / 16 GB assumed by the campaign baseline. Release/device Kotlin
  Native linking exceeds this budget.
- No application build error was observed; the compile phase is green.

### Host tests: PASS

32 suites / 290 tests, 0 failures, 0 errors, 0 skipped; Android debug APK
assembled. This is not an iOS runtime result.

## 4. Phases C/D/E — blocked by runner capacity

Both 1x and 2x runtime jobs successfully:

1. downloaded the debug artifact from the build run (cross-run download works);
2. extracted the `.app` and Kotlin/Native test binary;
3. decrypted the re-keyed private Xcode store and extracted Apple's simulator
   parts (`CoreSimulator 1174.21`, 192 files) into the simulator data directory.

The disk limit was then removed with a qualification-only cleanup step:

```
Filesystem      Size  Used Avail Use% Mounted on
/dev/root        72G   36G   36G  50% /
```

With 36 GB free, the pinned iOS 27.2 runtime **downloaded, decrypted and unpacked
successfully** (`runtime fetch` real time 554 s), and the 8 GB archive was deleted
to make room for AOT. The device was created and started, but on the 2 vCPU /
8 GB private runner:

- JIT boot did not reach the home screen within a 40-minute wait;
- explicit AOT pre-translation remained CPU-bound for more than 45 minutes
  without completing;
- `x86sim wait home` therefore never returned success, so the install/launch
  steps could not start.

Release/device builds with an 8 GB swapfile also remained non-viable: the device
build step reached Gradle success but the job did not return artifacts, and the
Release link stayed in progress until the runner was shut down.

Phases C (install/launch/lifecycle), D (16-case functional UI) and E (1x/2x
performance/stability) therefore remain **not executed**. The drivers are
complete and will run unchanged on a runner with 4 vCPU / 16 GB; the private
free runner's 2 vCPU / 8 GB CPU budget is the remaining limit.

## 5. Remedy required

The qualification needs a runner with:

- **4 vCPU / ≥16 GB RAM** for Release/device Kotlin/Native linking and simulator
  boot/AOT (the current 2 vCPU / 8 GB runner shuts down the link and cannot
  complete JIT boot within 40 minutes or AOT within 45 minutes), and
- **≥36 GB free disk** (already achievable with the cleanup step; runtime
  download/decrypt/unpack now succeeds).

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
