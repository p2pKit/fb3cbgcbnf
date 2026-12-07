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
| **Build qualification** | **BLOCKED — prerequisite not provisioned** | Phase A complete and the pinned build pipeline is prepared, but the repository has no platform credentials, so the encrypted Apple SDK cannot be decrypted and no `.app`/`.ipa` was produced. |
| **Runtime / install / launch** | **NOT EXECUTED** | Depends on a built simulator app. |
| **Functional UI** | **NOT EXECUTED** | Depends on a built simulator app. |
| **Performance / stability** | **NOT EXECUTED** | Depends on a built simulator app. |
| **Overall** | **BLOCKED / INCOMPLETE** | Not a platform failure; an environment prerequisite is missing in the private repository. |

**Blocking prerequisite (private repository only):** add the Actions secrets
`QUALIFICATION_COMPONENT_AGE_IDENTITY` and `IOS_LINUX_GHCR_TOKEN` to
`Apdelrahman1911/twafiq`. The optional variable
`QUALIFICATION_COMPONENT_REGISTRY_REF` may override the pinned Xcode digest.
This is a repository-provisioning prerequisite, not a platform defect.

No platform defect is claimed. Nothing was filed in
`p2pKit/fb3cbgcbnf/issues`, because none of the six confirmation criteria can be
met without an Apple build and runtime execution.

## 1. What Phase A established

- **Build system:** Gradle `9.4.1` wrapper (SHA-256 pinned) with Kotlin
  Multiplatform `2.4.10`, Compose Multiplatform `1.11.1`, Material 3, Koin
  `4.2.2`, Navigation 3, Room `2.8.4` + bundled SQLite `2.6.2`, kotlinx
  coroutines/datetime/serialization.
- **iOS host:** one Xcode project whose only custom phase runs
  `:shared:embedAndSignAppleFrameworkForXcode`; two Swift files embed the Compose
  `UIViewController`; a **static** Kotlin framework named `Shared`; deployment
  floor 15.0; device family 1,2; bundle `me.twafiq.Twafiq`; Arabic display name
  and localization; `PrivacyInfo.xcprivacy`; app icon and accent color.
- **No platform-hostile dependencies:** no CocoaPods, Carthage, SwiftPM,
  `.xcframework`, cinterop `.def`, custom native build script, network client,
  backend, account system, permissions, push, StoreKit, widgets/extensions,
  App Intents, camera/BLE/NFC/Face ID. The iOS surface is the standard KMP +
  Compose path the pinned toolchain targets.
- **Inventory:** 14 Gradle modules, 71 Kotlin files (~27.2k lines), 27 test files
  and 279 source `@Test` annotations (22 `commonTest`, 5 `jvmTest`); the
  JVM/Android-host run executed 290 tests (32 suites).

See [`FEATURE-INVENTORY.md`](./FEATURE-INVENTORY.md) for the sanitized map.

## 2. What was prepared for the build

The isolated branch adds only qualification scaffolding; no app file changes:

| Artifact | Purpose |
|---|---|
| `.qualification/xtool.yml` | External `xtool` v2 manifest reproducing the Xcode target: bundle ID, deployment 15.0, Arabic Info.plist keys, orientations, icon, privacy manifest, Swift sources, `:shared` static framework, Compose resources |
| `.qualification/gradle-bridge` | Routes `xtool`'s Gradle calls through the pinned Linux Kotlin/Native overlay |
| `.qualification/kotlin-linux-apple/` | Kotlin `2.4.10` Linux-host overlay (Apple destination + Xcode SDK/linker provider), SHA-256 pinned |
| `.qualification/scripts/build-ios.sh` | Decrypts the Xcode store, installs the slim SDK, stages the overlay, builds Debug/Release simulator `.app` and arm64 iPhoneOS Release `.ipa`/`.dSYM`, verifies the bundle and Mach-O |
| `.qualification/scripts/verify-bundle.py` | Asserts bundle ID, display name, localization, deployment floor, device family, static framework (not embedded), privacy manifest, asset catalog, platform and minimum OS |
| `.qualification/scripts/run-native-tests.sh` | Runs the linked Kotlin/Native common tests in the guest |
| `.qualification/ui/run-simulator.sh` | Install, cold/warm launch, kill/relaunch, background/foreground, AX tree, `ax-audit`, functional suite |
| `.qualification/ui/twafiq_suite.py` | 16 independent functional cases covering every shipped screen and flow; a failure never stops the rest |
| `.qualification/ui/run-perf.sh` | Install, 5 cold + 5 warm launches, FPS, tap latency, CPU/RAM, 10 stability cycles |
| `.github/workflows/qualify-ios-linux-campaign.yml` | `probe` / `build` / `full` modes; pinned actions and images; secret presence booleans only |

The isolated branch head used for the final probe is
`3d0d6f1f61f30d8180d06b83535a4ba1c6af3213`. The build driver refuses to run
unless every app-owned path is byte-identical to the pinned commit (`git diff --quiet $APP_SOURCE_COMMIT -- . ':(exclude).qualification' ':(exclude).github/workflows/qualify-ios-linux-campaign.yml'`).
The manifest is copied to `xtool.yml` only inside the disposable checkout.

## 2a. Partial, secret-free evidence (not an iOS build)

The `ubuntu-24.04` probe runs in the private repository established:

- **Host tests passed:** 32 test suites / 290 tests, 0 failures, 0 errors,
  0 skipped; the Android debug APK was assembled. This exercises the shared
  Kotlin/JVM logic, Android host tests and Gradle configuration with the app's
  real dependency graph.
- **Preflight passed:** the source-integrity guard confirms the application is
  byte-identical to `1785d95`; both secret checks are `no`; a credential-free
  GHCR request returns **401** for the pinned xtool and x86sim images, proving
  the `IOS_LINUX_GHCR_TOKEN` requirement.

This is **not** an iOS build or runtime result: no Apple SDK was decrypted and no
simulator `.app` was produced. It only rules out gross Gradle/JVM regressions in
the app's shared code on the runner.

Run links: [47726363732](https://github.com/Apdelrahman1911/twafiq/actions/runs/47726363732)
(host tests) and [47727442646](https://github.com/Apdelrahman1911/twafiq/actions/runs/47727442646)
(final probe on `3d0d6f1`, also **pass** with the same 32 suites / 290 tests).

## 3. Phase B result

**Blocked.** `Apdelrahman1911/twafiq` has **0 Actions secrets and 0 Actions
variables** (GitHub API). The exact prerequisites are:

1. `QUALIFICATION_COMPONENT_AGE_IDENTITY` — secret; age identity for the
   encrypted Xcode 27.2 OCI component.
2. `IOS_LINUX_GHCR_TOKEN` — secret; `read:packages` on `ios-linux` for
   `qualification-xtool-ci`, `qualification-x86sim-ci`, and
   `qualification-xcode-*`.
3. `QUALIFICATION_COMPONENT_REGISTRY_REF` — optional variable; the workflow
   falls back to the public pinned digest
   `ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`.

Without (1) and (2) the workflow stops at `preflight` before any SDK decryption
or image pull. This is a repository-provisioning prerequisite, not a defect in
the platform components. Provisioning commands are in
[`PREREQUISITES.md`](./PREREQUISITES.md).

## 4. Phases C, D, E

Not executed. The drivers are complete and will run unchanged once a simulator
`.app` exists. They cover:

- **C:** install, cold launch, warm launch, terminate/relaunch,
  background/foreground, AX tree, `ax-audit`, persistence of the Room database
  and backup files.
- **D:** navigation; people create/search/filter/edit/notes/status/archive;
  matching recommendations/detail/case creation/stage/participants/notes;
  settings matching mode/threshold/fields/options; backup/restore; light/dark.
- **E:** install time, 5 cold + 5 warm launch-to-ready samples, FPS, tab latency,
  CPU/RAM, 10-cycle stability, at `1x` and `2x`.

## 4a. iOS target confirmed

Twafiq **does** contain a first-class iOS target: a Kotlin Multiplatform
`iosArm64`/`iosSimulatorArm64` framework (`Shared`, static) consumed by an Xcode
app target through `embedAndSignAppleFrameworkForXcode`, with a SwiftUI host.
It is therefore in the class of applications that require the private-repo
platform credentials; it is not a non-iOS project like Sleet.

Per the campaign confidentiality policy, no build of this private source was
attempted in `ios-linux/ios-linux-qualification` or any other public repository.
The in-repo workflow is the only execution path.

## 5. Platform findings

None confirmed. No issue filed. The missing secrets are not a platform defect and
cannot satisfy the rubric (reliable reproduction, component identification,
comparison against the baseline).

## 6. Read-only and confidentiality attestation

- No application source, `iosApp/`, Gradle file, dependency, `xtool`, `x86sim`,
  `metal2vulkan`, `ui-test-actions`, or Apple SDK/runtime was modified.
- The branch differs from `1785d95` only by `.qualification/**` and the
  qualification workflow; `preflight` asserts this on every run.
- No secret value is read, printed, logged, or uploaded; the workflow reports
  `yes`/`no` presence only.
- Private screenshots, accessibility trees, UI labels, source snippets and data
  remain in `Apdelrahman1911/twafiq` job artifacts. This public report contains
  only sanitized structural and verdict information.

## 7. Reproduction

```bash
gh workflow run qualify-ios-linux-campaign.yml -R Apdelrahman1911/twafiq \
  --ref qualify/ios-linux-campaign -f mode=full
```

After the two secrets are provisioned, this produces: Debug/Release simulator
`.app` + dSYM, unsigned arm64 iPhoneOS Release `.ipa` + dSYM, Kotlin/Native test
results, install/launch/lifecycle/AX evidence, the 16-case functional report, and
1x/2x performance metrics.

## 8. Evidence index

| Evidence | Location |
|---|---|
| Source pin and revision record | workflow run `preflight` artifact `twafiq-preflight` |
| Read-only boundary proof | `preflight` step + artifact |
| Credential presence booleans | `preflight` artifact `credentials.txt` |
| Secret-free host tests | `host-tests` artifact `twafiq-host-tests` |
| Build receipt / bundle verification | `twafiq-*-export` artifacts (when unblocked) |
| Functional / performance reports | `twafiq-evidence-1x`, `twafiq-evidence-2x` (when unblocked) |
| Private branch | `Apdelrahman1911/twafiq@qualify/ios-linux-campaign` |

Run links are recorded in [`CHECKPOINT.md`](./CHECKPOINT.md) and updated after
each dispatch.
