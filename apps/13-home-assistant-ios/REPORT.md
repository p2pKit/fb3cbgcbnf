# Home Assistant for Apple Platforms — Compatibility Qualification Report

**Agent:** 13 — Home Assistant for Apple Platforms (independent, strictly read-only)
**Application:** Home Assistant for Apple Platforms · `https://github.com/home-assistant/iOS`
**Pinned revision:** `84edcaad60d8507ff41fc28b2f40649eeccb5d72` · `main` · 2026-12-04 · Apache-2.0 · public
**App version in tree:** `2026.12.1` (`CURRENT_PROJECT_VERSION 2026`)
**Platform baseline:** `xtool 4af76c88…` (`sha256:e9eaeab0…`) · `x86sim 0b82626e…` (`sha256:2cd682e3…`) · `metal2vulkan e6a538c6b` · `ui-test-actions eb4aa111…` · Xcode `27.2 / 27B52` · iOS runtime `24B8117` · free `ubuntu-24.04` runners
**Phase A CI runs:** [47726335191](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726335191) · [47726587059](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726587059) · [47726755730](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726755730) — source audit ✅ and prerequisites ✅ on every push; gated Phase B–E jobs correctly skipped.
**Central branch:** `agent-13-home-assistant-ios` in `p2pKit/fb3cbgcbnf`

---

## 1. Verdict summary

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | ⛔ **BLOCKED — CAMPAIGN PREREQUISITE NOT PROVISIONED** (not evaluated) | `p2pKit/fb3cbgcbnf` has no `IOS_LINUX_GHCR_TOKEN` and no `QUALIFICATION_COMPONENT_AGE_IDENTITY`; the pinned OCI images and the encrypted Xcode 27.2 store are private, so the sanctioned build path cannot start. No build result is claimed. |
| **Runtime (install / launch / lifecycle)** | ⚪ **NOT EXECUTED** | No `.app` exists to install; nothing was fabricated to stand in for one. |
| **Feature coverage** | ⚪ **NOT TESTABLE YET — inventory complete, harness ready** | Full source inventory of every focus area is in `FEATURE-INVENTORY.md`; the isolated-instance scripts and the ui-test-actions journey are in place and CI-validated for syntax, but no runnable artifact existed. |
| **Performance & stability (1x / 2x)** | ⚪ **NOT MEASURED** | No launchable process; no metric is invented. |
| **Overall** | ⛔ **NOT QUALIFIED — BLOCKED AT PHASE B PREREQUISITE; NO PLATFORM VERDICT** | Phase A is complete and green in CI. Phases B–E are fully specified and gated. A source-level, high-confidence Linux build risk is documented below, but it has **not** been reproduced, so it is not a platform defect and no issue was filed. |

**This is not a finding against `xtool`, `x86sim`, or the application.** It is a
campaign-resource finding: the qualification entry point requires two repository
secrets that are absent. Section 6 states them exactly.

---

## 2. What was executed

| Step | Where | Result |
|---|---|---|
| Pin and verify all four upstream revisions | local + Actions | ✅ `84edcaad…`, `4af76c88…`, `0b82626e…`, `eb4aa111…` all resolved to the pinned SHAs |
| Clone the application at `APP_SHA`, verify clean checkout | local + Actions | ✅ unmodified, 492 MB, no submodules |
| Deterministic static build audit | local + Actions | ✅ three green runs on `agent-13-home-assistant-ios` (latest [47726755730](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726755730)), artifact `home-assistant-ios-source-audit` (first: ID 16020050256) |
| Pinned-toolchain prerequisite gate | Actions | ✅ correctly reports `ready=false`, missing `QUALIFICATION_COMPONENT_AGE_IDENTITY IOS_LINUX_GHCR_TOKEN`, and does **not** fail the run |
| Secret re-check after push (Phase B instruction) | local | ✅ still absent (see §6) |
| Debug/Release `.app`, device `.ipa`/`.dSYM`, unit tests | — | ⛔ not run (secret gate) |
| x86sim install/launch/lifecycle, UITA, 1x/2x | — | ⚪ not run (no `.app`) |

The static audit output, reproduced from the run:

```json
{
  "revision": "84edcaad60d8507ff41fc28b2f40649eeccb5d72",
  "revision_matches_expected": true,
  "target_count": 19,
  "swift_file_total": 2049,
  "swift_package_pin_count": 35,
  "test_swift_files": 1015
}
```

---

## 3. Build-system audit (Phase A finding)

### 3.1 Shape of the project

`HomeAssistant.xcodeproj` (hand-maintained `project.pbxproj`) with **19 native
targets**: 3 applications (iOS app, watchOS app, macOS launcher), 8 app
extensions (Widgets, Intents, NotificationService, NotificationContent, Share,
Matter, PushProvider, WatchWidgets), 3 frameworks, 3 unit-test bundles and 1 UI-test
bundle; **20 shared schemes**; **35 SwiftPM pins / 110 remote references / 95
product dependencies**; **2 049 Swift files / 264 359 lines** in `Sources/` and
**1 015 files / 154 455 lines** in `Tests/`; no CocoaPods, Carthage, Tuist or
XcodeGen; 8 script phases, 5 of them `alwaysOutOfDate`.

### 3.2 External `xtool.yml` manifest — **not expressible** (definitive)

The pinned `xtool` v2 host model builds **one** executable from an explicit flat
source list. Its own code says so:

> `xtool.yml (v2): explicit 'host.sources' are required for Linux compilation
> (Xcode project phase discovery is not yet automatic for '<project>')`

— `Sources/XToolSupport/OriginalHostBuildOperation.swift:203-208`, `xtool@4af76c88`.

A manifest that compiled a subset of these 3 064 Swift files into one binary would
be a fabricated app, not Home Assistant, and would support neither a build nor a
feature verdict. It is therefore **not shipped**. A tiny, clearly-labelled
toolchain smoke fixture is shipped instead (`manifest/toolchain-smoke/`) so a
toolchain failure can never be misattributed to the application. The analysis is
in `manifest/README.md`.

### 3.3 The sanctioned Linux route for this project

The pinned `x86sim` ships `xcodebuild` on top of Apple's open-source Swift Build
(`x86sim tool xcodebuild`, pinned `sweetpad`), which understands `.xcodeproj`,
product types, extension embedding, watch apps and Swift packages. The workflow
uses that route, **not** `xtool`'s SwiftPM packer, and records every step:

1. build **as configured** (signing and entitlements untouched) — result recorded;
2. build again with the standard CI CLI override `CODE_SIGNING_ALLOWED=NO`;
3. Release simulator leg under the same override;
4. arm64 device Release leg, unsigned `.ipa` + `.dSYM`.

Legs 2–4 are labelled *compile/signing-override* results, never "builds as
shipped". Leg 1 is the only "existing configuration" verdict.

### 3.4 Source-level portability risks (documented, **not reproduced**)

These are concrete, cited observations. They are **hypotheses until the gated
job runs**, and are not filed as issues.

| Risk | File | Effect expected |
|---|---|---|
| `/usr/libexec/PlistBuddy` in the Release entitlements phase | `Configuration/Entitlements/activate_special_entitlements.sh:8,16-17` | The script is `alwaysOutOfDate` and, for `sdk=iphoneos`, `ENABLE_CRITICAL_ALERTS`/`ENABLE_PUSH_PROVIDER` are `1`, so the device Release leg calls a macOS-only binary. Simulator Release is not affected (the `[sdk=iphoneos*]` toggles are empty). |
| macOS-only SwiftLint artifact | `BuildTools/Package.swift:19` (`SwiftLintBinary-macos.artifactbundle.zip`), used by the `Swiftlint` phase (no `CI` guard, unlike the App's `Run SwiftLint`) | The `Tests-App` target's lint phase cannot run on Linux. Unit-test builds may fail there before compiling; whether `xcodebuild` skips the phase is exactly what the unit-test job will show. |
| SwiftGen phase | `project.pbxproj:4404` | Declares in/out file lists and its outputs are committed, so it can be skipped when up to date; if it runs, it builds the macOS-only `BuildTools` package. |
| Scale | — | 2 049 app sources + Firebase/WebRTC/SwiftSyntax binaries on 4 vCPU / 16 GB, Release `wholemodule` + LTO as configured. Jobs are capped at the GitHub maximum 360 min and run in parallel. |

---

## 4. What Phases B–E will prove once unblocked

All of it is already wired in `.github/workflows/qualify-13-home-assistant-ios.yml`
(5 jobs, YAML-validated). Adding the two secrets flips `prerequisites.ready` to
`true`; nothing else needs editing.

| Phase | Job | Evidence produced |
|---|---|---|
| B — Debug sim `.app` | `build` | `build-debug-configured.log` (as shipped) + `build-debug-override.log` + `.app` artifact |
| B — Release sim `.app` | `build` | `build-release-sim.log` + product list |
| B — arm64 device `.ipa`/`.dSYM` | `build` | `HomeAssistant-App-unsigned.ipa`, `dsyms/**`, `arch.txt` |
| B — unit tests | `unit-tests` | `Tests-Unit.xcresult`, `tests-unit.log`, simulator capture |
| C — install/launch/lifecycle | `runtime` (1x, 2x) | `install.txt`, cold/warm `launch-*.txt`, `app-state-*.txt`, screenshots, `app-logs.txt` |
| D — features | `runtime` | isolated HA instance (`hass-version.txt`, `hass-stdout.log`), UITA journey result + per-step snapshots/screenshots, `ha-assert*.json` (battery/geocoded sensors), simulated-location delta (London), simulated push, light/dark theme captures |
| E — 1x/2x | `runtime` matrix | the same measurements at `fidelity=fast` and `fidelity=high` |

Feature scope mirrored from the application's own E2E (`Tests/UI/E2EFlow.swift`):
welcome → manual URL → server login → device name → permissions → frontend
WebView → native settings over the external message bus, plus the sensors,
notification, location and theme checks above.

**Runtime boundaries that are platform physics, not app defects:** CarPlay scene,
HealthKit/HomeKit/NFC/Matter/Thread radios, production APNs, and real Apple Watch
pairing fidelity are not exercisable in the Linux simulator. Their *presence and
graceful failure* can be checked; their hardware behaviour cannot.

---

## 5. Feature surface (summary)

Full detail with paths and counts is in `FEATURE-INVENTORY.md`. Highlights:

- **WebViews:** `WebViewController` (20 `+` extensions) with seven script-message
  channels (`getExternalAuth`, `revokeExternalAuth`, `externalBus`,
  `updateThemeColors`, `updateThemeVariables`, `logError`, `frontendRestored`),
  mTLS client certificates, server-trust prompt, native tab bar and status bar,
  frontend theme capture persisted in GRDB.
- **WebSockets:** `HAKit.HAConnection` through `RetryAwareHAConnection`; local
  push subscriptions; encrypted webhook fallback; token refresh/reauth.
- **Location:** `LocationManager` with region/beacon monitoring, significant
  changes, one-shot and temporary full accuracy; `ZoneManager`; geocoder sensor;
  `.gpx` fixtures already in `Tests/UI/`.
- **Sensors:** 30+ providers (battery, activity, pedometer, barometer, display,
  focus, frontmost app, storage, connectivity, camera motion, HealthKit, kiosk…)
  with registration versioning and retry.
- **Notifications:** local push, actions, attachments (camera/URL), critical,
  time-sensitive, communication, history, snooze, plus service and content
  extensions.
- **Widgets:** 25 kinds, `WidgetsBundle17`/`18`, iOS 18 Control Center controls,
  lock-screen gauges/details, areas, energy, todo, calendar, scripts.
- **App Intents:** 139 files of entities/queries/controls/Assist, REST + WebSocket
  transport.
- **Live Activities:** `HALiveActivityAttributes` (push-to-start), registry,
  push-to-start token store, Dynamic Island views.
- **CarPlay / Watch / Matter / Thread / Improv:** 37 CarPlay files; 117 watch app
  files with complications and WatchConnectivity; Matter commissioning extension;
  Thread credentials; BLE Improv.

---

## 6. Exact prerequisite still missing

In **`p2pKit/fb3cbgcbnf`** → Settings → Secrets and variables → Actions:

| Kind | Name | State |
|---|---|---|
| Secret | `QUALIFICATION_COMPONENT_AGE_IDENTITY` | **absent** |
| Secret | `IOS_LINUX_GHCR_TOKEN` (GitHub token with `read:packages` on org `ios-linux`) | **absent** |
| Variable | `QUALIFICATION_COMPONENT_REGISTRY_REF` | present and correct (`ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`) |

Verified twice — before Phase A and again after pushing
`agent-13-home-assistant-ios`:

```console
$ gh secret list -R p2pKit/fb3cbgcbnf
# no secrets
```

Provisioning those two secrets is sufficient to unblock Phases B–E; no other
change is required. When they exist, re-run the workflow on
`agent-13-home-assistant-ios`; this report then becomes measurable and the
"not run" rows in §1/§2 are replaced with measured results.

---

## 7. Issues filed

**None.** The six-criterion rubric in `BASELINE.md` cannot be satisfied: nothing
was reproduced on the pinned platform (criteria 1–4 need an executed run), and the
`/usr/libexec/PlistBuddy` observation, while strongly evidenced in source, has not
been observed failing in a run. Filing it now would be a speculative report
against the application's own macOS-tooling assumption, not a confirmed platform
defect. It is recorded here and in `CHECKPOINT.md` for the run that follows.

---

## 8. Reproduce

```bash
# Phase A (no secrets needed)
git clone https://github.com/home-assistant/iOS.git ha-ios
git -C ha-ios checkout 84edcaad60d8507ff41fc28b2f40649eeccb5d72
python3 apps/13-home-assistant-ios/scripts/build-audit.py \
  --repo ha-ios --expected-sha 84edcaad60d8507ff41fc28b2f40649eeccb5d72 --out audit

# Phases B–E (needs the two secrets)
gh workflow run qualify-13-home-assistant-ios.yml --ref agent-13-home-assistant-ios
gh run watch
```

---

## 9. Honesty statement

No application source, build configuration, dependency, or platform component was
modified. No build, test, or simulator was run locally. No artifact was fabricated
to stand in for a build. Every "not run" is labelled as such with its prerequisite;
the only forward-looking statements about build behaviour are marked as
unreproduced hypotheses with file-and-line citations.
