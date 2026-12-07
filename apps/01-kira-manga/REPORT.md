# Kira Manga — Independent iOS Compatibility Qualification Report

| | |
|---|---|
| **Application** | Kira Manga — `https://github.com/kira-manga/kira-app` (public, `ADMIN` access) |
| **Revision qualified** | `e1b93382d4df46a510fc22105dfad0917c8763d2` (`main`, 2026-10-21T17:37:18Z) |
| **App version** | 1.0.5 (`gradle.properties`); iOS marketing version 1.0.7 (`iosApp/project.yml`) |
| **License** | **None declared** (`license.spdx_id == null`). Read-only qualification; no source or binary redistribution beyond ephemeral CI artifacts. |
| **Platform baseline** | xtool `4af76c8807293861beb9fe948b781477ec3d35bf` (`ghcr.io/ios-linux/qualification-xtool-ci@sha256:e9eaeab0…`), x86sim `0b82626e615b3f3547b6d52e8d2c9a41e78e8391` (`…@sha256:2cd682e3…`), metal2vulkan `e6a538c6b`, ui-test-actions `eb4aa1116513de6228b23a599782a7a2c2e16f41`, Xcode 27.2 store `…@sha256:af4642ca…`, runtime `24B8117` |
| **Runner** | `ubuntu-24.04` GitHub-hosted only (4 vCPU / 16 GB) — zero local builds, zero macOS |
| **Report date** | 2026-12-07 |
| **Overall verdict** | **BLOCKED** |

## 1. Verdicts

| Dimension | Verdict | One-line reason |
|---|---|---|
| **Build** | **BLOCKED** | Two independent blockers: (1) campaign platform credentials are not provisioned in any reachable repository, so the pinned toolchain and Xcode SDK store cannot be obtained; (2) the shipping iOS host is Xcode/xcodegen-defined with Firebase 12.15.0 via SwiftPM, which `xtool.yml` v2's host compiler cannot resolve, and the app pins Kotlin 2.4.0 for which the platform has no Linux→Apple Kotlin/Native overlay. |
| **Runtime** | **BLOCKED** | No `.app` exists to install; therefore no install, launch, AX-tree, lifecycle, persistence or rendering evidence. |
| **Feature** | **UNVERIFIED (all)** | No executable surface. 30 feature rows inventoried from source; 0 measured. Content features additionally require a source-activation link, a live source-config backend and third-party origins. |
| **Overall** | **BLOCKED** | Honest classification (c) "blocked by unsupported build system/requirements", plus an external credential prerequisite. Not a platform defect; no issue filed. |

Nothing in this report is inferred from documentation alone where source contradicted it, and no
result is fabricated: every "not measured" below is explicitly `BLOCKED`/`UNVERIFIED`.

## 2. Build qualification

### 2.1 What the app is (verified from source)

- 16-module Kotlin Multiplatform + Compose Multiplatform app; Kotlin **2.4.0**, Gradle **9.6.1**,
  AGP 9.2.1, Compose MP 1.11.1, Ktor 3.5.1, Coil 3.5.0, Room 2.8.4, Koin 4.2.2.
- Apple targets: **`iosArm64` + `iosSimulatorArm64` only** (`composeApp/build.gradle.kts:271-276`);
  `iosX64` intentionally absent because Compose MP 1.11 dropped Apple x86_64.
- `:composeApp` emits a **static** `ComposeApp.framework` (`:278-284`).
- iOS host (`iosApp/`) is **not** a Gradle module: `xcodegen` (pinned 2.46.0) generates
  `iosApp.xcodeproj` from `iosApp/project.yml`; the project is deliberately **not committed**.
  Target links five **Firebase 12.15.0 SwiftPM products** (`exactVersion`, `project.yml:27-28`), runs a
  Gradle pre-build script and two app-owned post-build scripts (Store plist copy; **mandatory**
  Crashlytics dSYM upload).
- App-owned build gates: `settings.gradle.kts:19` refuses unless `--dependency-verification=strict`;
  `LockMode.STRICT` per module + per-host lock files + `gradle/verification-metadata.xml`.
- Private dependency `me.manga.kira.source:source-engine:0.2.7` from
  `maven.pkg.github.com/kira-manga/kira-source-engine` (`settings.gradle.kts:97-110`), token
  `KIRA_PACKAGES_READ_TOKEN` — the stated reason for the in-repo execution lane.
- Vendored `libwebp.a` (iOS + iOS-simulator slices) through cinterop; nothing external to fetch.
- The app's own iOS CI is macOS-only and macOS-toolchain-specific: `ci.yml:139` `macos-26`,
  `developers/Xcode_26.6.app`, and `scripts/release/prepare-libffi-source.py:110` downloads
  `kotlin-native-prebuilt-macos-aarch64-2.4.0` + `llvm-21-aarch64-macos-essentials-97` to rebuild libffi
  on the macOS arm64 host.

### 2.2 Lane classification (campaign policy)

| Lane | Feasible? | Detail |
|---|---|---|
| **(a) existing configuration** | **No** | No `xcodebuild` on Linux; no committed `.xcodeproj`; no `Package.swift`/`xtool.yml` in the repo (verified 0 hits). |
| **(b) documented external `xtool` manifest** | **Designed, not executed** | Framework build of the real `:composeApp` is expressible (`manifest/xtool.yml`, modelled on the platform's working Parlor manifest). Two gaps: Firebase SwiftPM is unsupported for the host compiler (`PackSchema.swift` has no packages field), and no Kotlin/Native 2.4.0 overlay exists. Authored as framework + **harness** host, explicitly labelled harness-scoped. |
| **(c) unsupported build system** | **Yes — this is the verdict** | Xcode/xcodegen host project + Firebase SwiftPM + macOS-only native toolchain preparation. BASELINE §4 lists exactly this as an honest blocked case. |

### 2.3 Build results

| Build target | Result | Duration | Artifacts | Notes |
|---|---|---|---|---|
| Debug ARM64 iOS Simulator `.app` (shipping host, existing config) | **BLOCKED** | — | — | Not expressible on Linux. |
| Debug ARM64 iOS Simulator `.app` (external manifest + harness) | **BLOCKED** | — | — | Gated by credentials and the Kotlin 2.4.0 overlay. Lane authored, never executed. |
| ARM64 iPhoneOS Release `.ipa` + `.dSYM` | **BLOCKED** | — | — | Requires the same lanes plus Apple signing; the app's Release lane additionally hard-gates the Crashlytics dSYM upload, which needs a real `GoogleService-Info.plist` and network. |
| Unit/integration tests (12 `desktopTest` suites + app tests) | **BLOCKED** | — | — | These run on JVM and would need the private Packages token; no run was attempted because the lane is unavailable. |
| Dependency resolution | **BLOCKED** | — | — | `me.manga.kira.source:source-engine:0.2.7` needs `KIRA_PACKAGES_READ_TOKEN`; strict verification + locks must also match on a clean runner (untested). |
| CPU/RAM | **BLOCKED** | — | — | No build ran (expected envelope 4 vCPU / 16 GB, the app's own CI allocates `-Xmx6g` Gradle + `-Xmx2g` Kotlin daemon). |

## 3. Runtime qualification (Phases C–E)

| Check | Result |
|---|---|
| Boot pinned x86sim guest, install `.app` | **BLOCKED** — pinned x86sim image requires `IOS_LINUX_GHCR_TOKEN` |
| Cold / warm launch, terminate / relaunch, background / foreground | **BLOCKED** |
| Initial screen + accessibility tree | **BLOCKED** |
| Persistence after relaunch (Room/DataStore/Keychain) | **BLOCKED** |
| Navigation across 24 routes | **BLOCKED** |
| Image loading / caching / scrolling | **BLOCKED** |
| Native UIKit reader | **BLOCKED** (also needs the app's native reader factory, which the harness registers) |
| Crashes/freezes, CPU/RSS | **BLOCKED** |

## 4. Functional feature verdicts

Full inventory: `FEATURE-INVENTORY.md`. Every row below was reachable in principle from source; none was
executed.

| ID | Feature | Verdict | Reason |
|---|---|---|---|
| F-01 | Onboarding wizard | UNVERIFIED | no build/launch |
| F-02 | Theme (light/dark/system/pure black/custom) | UNVERIFIED | no build/launch |
| F-03 | Source activation (invalid + valid) | UNVERIFIED | no build/launch; valid path also needs a campaign-issued link |
| F-04 | Home feed, source tabs, carousel, fast scroller | UNVERIFIED | activation link + third-party origins |
| F-05 | Search + filter sheets | UNVERIFIED | activation link |
| F-06 | Details, chapters, bookmark/share/download actions | UNVERIFIED | activation link |
| F-07 | Native iOS reader (webtoon/paged/zoom/scrubber) | UNVERIFIED | activation link; harness factory registration authored |
| F-08 | Image loading pipeline (Coil 3, decode hints) | UNVERIFIED | activation link |
| F-09 | AVIF decode / WebP-encoded CBZ | UNVERIFIED | needs content + download path |
| F-10 | Chapter downloads (background URLSession, CBZ) | UNVERIFIED + harness gap | download plumbing lives in the Firebase-importing delegate; even in lane B only foreground behaviour is reachable |
| F-11 | Library + categories/sort/filter/downloaded-only | UNVERIFIED | no build/launch |
| F-12 | History / continue reading | UNVERIFIED | needs content |
| F-13 | Updates feed | UNVERIFIED | activation link |
| F-14 | Statistics | UNVERIFIED | no build/launch |
| F-15 | Backup export/import | UNVERIFIED | no build/launch |
| F-16 | Settings toggles + persistence | UNVERIFIED | no build/launch |
| F-17 | 11 locales + RTL | UNVERIFIED | no build/launch |
| F-18 | What's new | UNVERIFIED | backend-dependent |
| F-19 | Complaints/feedback | UNVERIFIED | Debug disables Firebase services by design |
| F-20 | Admin complaints | UNVERIFIED | admin gate + backend |
| F-21 | Source catalog diagnostics | UNVERIFIED | no build/launch |
| F-22 | Crash diagnostics harness | UNVERIFIED | Release Crashlytics only |
| F-23 | Cloudflare solver / WebView recovery | UNVERIFIED | activation link |
| F-24 | Push / FCM / FIAM / deep links | UNVERIFIED / platform-inapplicable | no APNs on simulator; Release-only code path |
| F-25 | Background library refresh (`BGAppRefreshTask`) | UNVERIFIED / platform-inapplicable | BGTaskScheduler is discretionary on simulator |
| F-26 | Page export to Photos | UNVERIFIED | no build/launch |
| F-27 | Persistence (Room 11, DataStore, Keychain) | UNVERIFIED | no build/launch |
| F-28 | Orientation + safe-area handling | UNVERIFIED | no build/launch |
| F-29 | Lifecycle (cold/warm/background) | UNVERIFIED | no build/launch |
| F-30 | Accessibility tree quality | UNVERIFIED | no build/launch |

## 5. Performance & stability

No measurement exists. The instrumented plan (`uitest/SCENARIOS.md` §Phase E, `scripts/runtime.sh`)
covers cold/warm launch, install time, unique visible FPS, framebuffer publish rate, frame latency
p50/p95/p99, tap→AX and keyboard latency, CPU/RSS and crash/freeze detection in `1x` and `2x` fidelity.
Frame-rate metrics require SIMFB subscription instrumentation; launch/install/tap-latency are
implemented in the authored scripts. **0 samples collected.**

## 6. Platform-component attribution

| Observation | Attribution | Defect? |
|---|---|---|
| Shipping iOS host not buildable on Ubuntu | Application build-system requirement (Xcode/xcodegen + Firebase SwiftPM + macOS-only native preparation) | No — BASELINE §4 documented boundary |
| No Linux→Apple Kotlin/Native overlay for Kotlin 2.4.0 | Platform toolchain coverage gap (overlay set = 2.4.10/2.4.20/2.4.21) | **Not filed**: no empirical failure exists yet, and the platform's supported set is documented. Recorded as a prerequisite. |
| Cannot pull `ghcr.io/ios-linux/qualification-*` | Campaign credential prerequisite | No |
| Cannot decrypt Xcode 27.2 store | Campaign credential prerequisite | No |

## 7. Issue filing

**Issues filed: 0.** The six-criteria rubric cannot be satisfied: nothing was reliably reproduced because
nothing executed, no logs/screenshots/crash reports exist, and no component can be identified with
confidence. `gh issue list -R p2pKit/fb3cbgcbnf` was not needed for duplicate checks since no issue was
eligible. Filing a "cannot build" report here would misattribute an application requirement to the
platform, which the campaign policy explicitly forbids.

## 8. Read-only compliance

- Application source, build config, dependencies, locks, verification metadata: **unmodified**. The
  in-repo lane adds exactly one file, `.github/workflows/qualify-ios-linux-campaign.yml`, on branch
  `qualify/ios-linux-campaign`; `scripts/qualify.sh` applies the external manifest in the runner's own
  clone and `manifest/apply-manifest.sh` aborts if any tracked file changes.
- `xtool`, `x86sim`, `metal2vulkan`, `ui-test-actions`, Apple SDK/runtime: not modified; referenced at
  the pinned revisions only (platform helpers fetched read-only from the public
  `ios-linux/ios-linux-qualification` @ `b70c4469…`).
- No secret was read, printed, transferred or uploaded. `KIRA_PACKAGES_READ_TOKEN` never leaves
  `kira-manga/kira-app`; the workflow never echoes it and unsets it after the build step.

## 9. Prerequisites, reproduction and next actions (reporting requirements)

### 9.1 Exact blockers (both required)

1. **Credentials** (in `kira-manga/kira-app`, for the in-repo lane):
   - secret `QUALIFICATION_COMPONENT_AGE_IDENTITY` — age identity for the encrypted Xcode 27.2 store.
   - secret `IOS_LINUX_GHCR_TOKEN` — `read:packages` on `ios-linux` for the pinned xtool/x86sim images.
   - variable `QUALIFICATION_COMPONENT_REGISTRY_REF` = `ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642caeb1be13b762374ab3b22caf4a01fc36baa21480a323e694ac162b74c`.
   - (already present: `KIRA_PACKAGES_READ_TOKEN`.)
2. **Kotlin/Native**: a Linux→Apple overlay for Kotlin **2.4.0** (`kotlin-2.4.0.patch` + tool inputs), or
   an owner-approved, documented external substitution to 2.4.21 recorded here and in
   `manifest/pin.env` (`KONAN_LINUX_APPLE_OVERLAY=available`).

### 9.2 Reproduction

```bash
# 1. In-repo lane (authoritative; uses this repo's own Packages token)
#    Branch qualify/ios-linux-campaign is created from e1b9338 and contains only
#    .github/workflows/qualify-ios-linux-campaign.yml.
gh workflow run qualify-ios-linux-campaign.yml -R kira-manga/kira-app --ref qualify/ios-linux-campaign \
  -f fidelity=both -f strict_all_gates=true

# 2. Central citation lane (needs the three platform credentials in p2pKit/fb3cbgcbnf,
#    which we will not request because KIRA_PACKAGES_READ_TOKEN lives only in the app repo)
gh workflow run qualify-01-kira-manga.yml -R p2pKit/fb3cbgcbnf --ref agent-01-kira-manga
```

Expected failure today: the preflight job prints the exact missing items and stops before provisioning.
Once provisioned, the lanes run: store decrypt → `xtool sdk install --slim` → Kotlin/Native overlay →
external manifest apply (+ tracked-tree assertion) → `xtool dev build` of the real `ComposeApp`
framework into the harness host → bundle verification → x86sim create/boot/install/launch →
`kira_suite.py` (19 journeys) → artifact upload.

### 9.3 Evidence index

| Path | Contents |
|---|---|
| `BUILD-ANALYSIS.md` | build-system/dependency/framework/credential analysis with file:line citations |
| `FEATURE-INVENTORY.md` | 24 routes, 30 features, framework surface, activation constraint, deferred areas |
| `CHECKPOINT.md` | per-phase log, pins, open questions |
| `manifest/xtool.yml`, `manifest/host/*`, `manifest/apply-manifest.sh`, `manifest/pin.env` | external manifest, harness entry/plist, fail-closed application, pins |
| `uitest/kira_suite.py`, `uitest/uita_primitives.py`, `uitest/SCENARIOS.md` | Phase C/D/E automation and scenario plan |
| `scripts/qualify.sh`, `scripts/runtime.sh`, `scripts/verify_app.py` | build lane, runtime lane, dependency-free bundle verifier |
| `.github/workflows/qualify-01-kira-manga.yml` | central dispatch lane |
| `kira-app-workflow/qualify-ios-linux-campaign.yml` | in-repo execution lane (installed on branch) |

### 9.4 Deviations and limitations recorded honestly

- Lane B substitutes **two** harness files (`iOSApp.swift` entry, `AppDelegate.swift`). Consequences:
  no Firebase/APNs/FIAM, no background-download completion hook, no BGTaskScheduler registration, no
  local-notification delegate. Features F-10/F-24/F-25 cannot be attributed to the app under lane B.
- The harness Info.plist is a literal-resolved copy of the app's Debug plist; keys and values unchanged.
- Content features remain untestable without an activation link even after credentials land; a run
  without one must keep those rows `simulator-prerequisite-missing`, not `failed`.
- The app declares no license; artifacts are retained 14 days in CI only and contain no third-party
  page content, secrets or signing material.

### 9.5 Post-push credential re-check (final)

Performed at **2026-12-07T00:54:00Z**, after both branches were pushed:

```
kira-manga/kira-app  secrets   -> APP_STORE_CONNECT_ISSUER_ID, APP_STORE_CONNECT_KEY_ID,
  APP_STORE_CONNECT_PRIVATE_KEY_BASE64, BETA_REVIEW_CONTACT_{EMAIL,FIRST_NAME,LAST_NAME,PHONE},
  GOOGLE_SERVICE_INFO_PLIST, IOS_CERTIFICATE_BASE64, IOS_CERTIFICATE_PASSWORD,
  IOS_PROVISIONING_PROFILE_BASE64, IOS_PROVISIONING_PROFILE_SPECIFIER,
  KIRA_PACKAGES_READ_TOKEN, TESTFLIGHT_FEEDBACK_EMAIL
  => QUALIFICATION_COMPONENT_AGE_IDENTITY: ABSENT
  => IOS_LINUX_GHCR_TOKEN: ABSENT
kira-manga/kira-app  variables -> ANDROID_BUILD_NUMBER_OFFSET, KIRA_SOURCE_CONFIG_BASE_URL,
  KIRA_SOURCE_CONFIG_PINNED_KEYS
  => QUALIFICATION_COMPONENT_REGISTRY_REF: ABSENT
p2pKit/fb3cbgcbnf    secrets   -> total_count 0
kira-manga/kira-app  branch qualify/ios-linux-campaign -> a31d68a1ccb2eaeea3a29d52a78179d3980f5192
```

Result: **unchanged — Phase B/C/D/E remain BLOCKED.** No workflow was dispatched, because a run
without the age identity and GHCR token aborts at provisioning and would produce no qualification
signal. The lane is ready to execute the moment §9.1 item 1 (and ideally item 2) is satisfied.

### 9.6 Remediation applied on the qualification branch (2026-12-07, owner-authorized)

Branch `kira-manga/kira-app` `qualify/ios-linux-campaign` now carries exactly three commits over the
pinned `e1b9338`: the workflow, `Kotlin 2.4.21` + Firebase-optional `AppDelegate`, and a workflow sync.
The external manifest builds the **real host** (no harness), the `QUALIFICATION_COMPONENT_REGISTRY_REF`
variable is set on the repository, and the build lane regenerates Gradle locks + sha256 verification
metadata for the new Kotlin patch version (strict verification stays enabled for the build itself).

Consequently the only remaining prerequisite is the credential pair:

```
QUALIFICATION_COMPONENT_AGE_IDENTITY   (secret)  age identity for the Xcode 27.2 store
IOS_LINUX_GHCR_TOKEN                   (secret)  read:packages on ghcr.io/ios-linux
```

`KIRA_PACKAGES_READ_TOKEN` is already present; `v1` platform images cannot be pulled without the GHCR
token (verified: authenticated manifest fetch → 404 for this identity), and the store cannot be
decrypted without the age identity.
