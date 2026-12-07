# 03 — Twafiq: qualification checkpoint

**Date:** 2026-12-07
**Agent:** Qualification Agent 03 (strictly read-only)
**Application pin:** `1785d95b792aae529a5b9036edbe69ac833a11e3`
**Execution repository:** `Apdelrahman1911/twafiq` (private)
**Isolated branch:** `qualify/ios-linux-campaign` @ `3d0d6f1f61f30d8180d06b83535a4ba1c6af3213`
**Pinned baseline:** `xtool 4af76c88…`, `x86sim 0b82626e…`, `metal2vulkan e6a538c6b`, `ui-test-actions eb4aa11…`, Xcode 27.2/27B52, iOS 24B8117

## Phase A — complete

- Read the campaign `BASELINE.md` and all `shared/` provisioners; cloned the app read-only and pinned the exact commit.
- Verified the build system: Gradle 9.4.1 + Kotlin Multiplatform 2.4.10 + Compose Multiplatform 1.11.1; an Xcode project whose only build phase runs `:shared:embedAndSignAppleFrameworkForXcode`; a static Kotlin `Shared.framework`; SwiftUI host with two Swift files; deployment floor 15.0; bundle `me.twafiq.Twafiq`.
- Inventory: 14 Gradle modules, 71 Kotlin files (~27.2k lines), 27 test files / 279 tests, Room 2.8.4 + bundled SQLite 2.6.2, Koin 4.2.2, Navigation 3; no network/backend/permissions/hardware entitlements; no CocoaPods/Carthage/SwiftPM/cinterop.
- Wrote the sanitized [`FEATURE-INVENTORY.md`](./FEATURE-INVENTORY.md), external [`manifests/xtool.yml`](./manifests/xtool.yml), [`TEST-PLAN.md`](./TEST-PLAN.md) and this checkpoint.
- Prepared and pushed the read-only qualification scaffolding on `qualify/ios-linux-campaign` in `Apdelrahman1911/twafiq`:
  - `.github/workflows/qualify-ios-linux-campaign.yml`
  - `.qualification/xtool.yml` (external xtool v2 manifest)
  - `.qualification/gradle-bridge`
  - `.qualification/kotlin-linux-apple/` (pinned Linux Kotlin/Native 2.4.10 overlay)
  - `.qualification/scripts/` (provisioners, SDK receiver, build driver, Mach-O/bundle verifiers, native-test runner)
  - `.qualification/ui/` (ui-test-actions functional suite, simulator and performance drivers)
  - `.qualification/README.md` (prerequisite, modes, confidentiality)
- Added a source-integrity guard: `build-ios.sh` refuses to build unless every app-owned path is byte-identical to the pinned commit; only `.qualification/**` and the workflow may differ.
- Dispatched the workflow on push. The secret-free `preflight` and `host-tests` jobs ran on `ubuntu-24.04`.

## Phase B — blocked on platform credentials

**Verified with the GitHub API:** `Apdelrahman1911/twafiq` has **0 Actions secrets** and **0 Actions variables**.

| Prerequisite | Status |
|---|---|
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` (secret) | **absent** |
| `IOS_LINUX_GHCR_TOKEN` (secret) | **absent** |
| `QUALIFICATION_COMPONENT_REGISTRY_REF` (variable, optional) | absent; the workflow uses the public pinned Xcode digest |

Preflight evidence from run `47726363732`:

```
secret_QUALIFICATION_COMPONENT_AGE_IDENTITY=no
secret_IOS_LINUX_GHCR_TOKEN=no
var_QUALIFICATION_COMPONENT_REGISTRY_REF=no
application_source_unchanged=yes
```

Credential-free GHCR probe from the same run:

```
anonymous_qualification-xtool-ci_manifest_http=401
anonymous_qualification-x86sim-ci_manifest_http=401
```

The pinned images are private; the `IOS_LINUX_GHCR_TOKEN` secret is therefore
mandatory for any build or simulator job.

The pinned branch adds 39 qualification files (`.qualification/**` and one
workflow); no app-owned path differs from `1785d95`.

Because the age identity and GHCR token are absent, the workflow fails closed at
`preflight`; the Apple SDK is never decrypted and the pinned xtool/x86sim images
are never pulled. No `.app`, `.ipa`, `.dSYM`, simulator boot or UI test can be
produced in this state. The exact provisioning commands are in
[`PREREQUISITES.md`](./PREREQUISITES.md).

Run history:

| Run | Purpose | Result |
|---|---|---|
| [47725877656](https://github.com/Apdelrahman1911/twafiq/actions/runs/47725877656) | first probe; Android SDK package audit | preflight pass; host tests stopped at the SDK package step (corrected to `platforms;android-37.2`) |
| [47726363732](https://github.com/Apdelrahman1911/twafiq/actions/runs/47726363732) | secret-free host tests | **pass**: 32 test suites, 290 tests, 0 failures/errors/skipped; debug APK produced |
| [47727442646](https://github.com/Apdelrahman1911/twafiq/actions/runs/47727442646) | final probe on `3d0d6f1` (9m22s) | **pass**: preflight + 32 suites / 290 tests, 0 failures; anonymous GHCR 401 for both images |

The host-test result is **not** an iOS build verdict: it exercises the shared
Kotlin/JVM logic, Android host tests and the Android debug APK on the runner. It
does not decrypt the Apple SDK or build a simulator `.app`.

## Phases C, D, E — not executed

They depend on a built simulator `.app` and therefore on Phase B. The drivers are
prepared and will run unchanged once the two secrets are provisioned:
`run-simulator.sh` (install/launch/lifecycle/AX/functional), `twafiq_suite.py`,
`run-perf.sh` (1x and 2x), and `run-native-tests.sh` (Kotlin/Native common tests).

## Issue filing

No issue filed: no platform defect is confirmed, because no Apple build or
runtime execution was possible. Filing a "secret missing" condition as a platform
defect would fail the rubric (it is a repository-provisioning prerequisite, not a
defect in `xtool`, `x86sim`, `metal2vulkan` or `ui-test-actions`).

## Read-only attestation

No application file was modified. The qualification branch adds only
`.qualification/**` and `.github/workflows/qualify-ios-linux-campaign.yml` on top
of `1785d95`. The workflow's `preflight` job asserts this boundary on every run.
No secret value, private source snippet, private screenshot, accessibility tree
or user data was published to `p2pKit/fb3cbgcbnf`.
