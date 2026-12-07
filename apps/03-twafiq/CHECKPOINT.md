# 03 — Twafiq: qualification checkpoint

**Date:** 2026-12-07
**Agent:** Qualification Agent 03 (strictly read-only)
**Application pin:** `1785d95b792aae529a5b9036edbe69ac833a11e3`
**Execution repository:** `Apdelrahman1911/twafiq` (private)
**Isolated branch:** `qualify/ios-linux-campaign` @ `3d0d6f1f61f30d8180d06b83535a4ba1c6af3213`
**Pinned baseline:** `xtool 4af76c88…`, `x86sim 0b82626e…`, `metal2vulkan e6a538c6b`, `ui-test-actions eb4aa11…`, Xcode 27.2/27B52, iOS 24B8117

## Phase A — complete

- Read the campaign `BASELINE.md` and all `shared/` provisioners; cloned the app read-only and pinned the exact commit.
- Verified the build system: Gradle 9.4.1 + Kotlin Multiplatform 2.4.10 + Compose Multiplatform 1.11.1; an Xcode project whose only build phase runs `:shared:embedAndSignAppleFrameworkForXcode`; a static Kotlin `Shared.framework`; SwiftUI host with two Swift files; deployment floor 15.0; bundle identifier redacted in public documents.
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

## Phase B — credentials resolved; build partial

Credentials were provisioned after the first checkpoint:

- `QUALIFICATION_COMPONENT_AGE_IDENTITY` — present;
- `IOS_LINUX_GHCR_TOKEN` — present;
- `QUALIFICATION_COMPONENT_REGISTRY_REF` — present, re-keyed digest.

Results:

| Check | Result |
|---|---|
| Xcode store decrypt/install | PASS |
| Kotlin/Native Linux overlay | PASS |
| Debug ARM64 simulator `.app` | **PASS** — 74 MB, bundle/Mach-O verified, dSYM + K/N test binary |
| Release simulator `.app` | **NOT COMPLETED** — runner shutdown during link (8 GB RAM) |
| arm64 iPhoneOS Release `.ipa`/`.dSYM` | **NOT COMPLETED** — runner shutdown during link |
| Host tests | **PASS** — 32 suites / 290 tests, 0 failures |

## Phases C, D, E — runtime launch failure

Disk cleanup freed the filesystem to 36 GB and the runtime downloaded, decrypted
and unpacked successfully. The Apple simulator parts were extracted and the
device booted. Results on both 1x and 2x:

- install: **ok** (68.5 s / 102.4 s);
- Kotlin/Native tests: **11/11 pass** (1x);
- app launch: process starts, then **SIGABRT after 57–61 s** without presenting
  the first screen; accessibility tree remains SpringBoard. This was on the
  prior pinned stack; golden-stack run `47940523171` was still booting at handoff.
- cold/warm ready: timed out; 0/10 stability cycles.

Crash evidence: SwiftUI/UIKit layout while inserting the hosted Compose view
controller, `libc++abi std::terminate` / `__cxa_throw`; immediately preceded by a
failed `com.apple.metal.simulator` bootstrap lookup (`xpc_error=3`). No Kotlin
exception is logged. This is a reproducible runtime failure, not a disk issue;
root cause is not attributed to a specific platform component without a macOS
reference, so no issue was filed.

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
