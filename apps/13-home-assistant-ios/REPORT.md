# Home Assistant for Apple Platforms — Compatibility Qualification Report

**Agent:** 13 — Home Assistant for Apple Platforms (independent, strictly read-only)
**Application:** Home Assistant for Apple Platforms · `https://github.com/home-assistant/iOS`
**Pinned revision:** `84edcaad60d8507ff41fc28b2f40649eeccb5d72` · `main` · 2026-12-04 · Apache-2.0 · public
**App version in tree:** `2026.12.1` (`CURRENT_PROJECT_VERSION 2026`)
**Platform baseline:** `xtool 4af76c88…` (`sha256:e9eaeab0…`) · `x86sim 0b82626e6…` (`sha256:2cd682e3…`) · `metal2vulkan e6a538c6b` · `ui-test-actions eb4aa111…` · Xcode `27.2 / 27B52` (encrypted store) · iOS runtime `24B8117` · free `ubuntu-24.04` runner
**Execution:** authorized central runner `ios-linux/ios-linux-qualification/.github/workflows/campaign-14app-runner.yml`
**Central branch:** `agent-13-home-assistant-ios` in `p2pKit/fb3cbgcbnf`

---

## 1. Verdict summary

| Dimension | Verdict | Measured basis |
|---|---|---|
| **Build (Debug simulator)** | 🔴 **FAILS — NOT BUILDABLE ON THE PINNED BASELINE** | The `App-Debug` scheme aborts while constructing the target graph: `error: Unable to find sdk 'watchos'` (3× in the compile-only log; the configured and device logs show the same error). The project unconditionally embeds a watchOS app; the pinned Xcode 27.2 store contains only `iPhoneOS`, `iPhoneSimulator` and `MacOSX` platforms. Both the as-configured build and the compile-only build fail at the same point. |
| **Build (partial, watch-free)** | 🟠 **FAILS LATER, DIFFERENT CAUSE** | `Shared-iOS` (61-target graph, all Swift packages) compiles SPM code for `arm64-apple-ios15.0-simulator`, then fails in the `Run SwiftGen` build phase: SwiftGen is built for the Linux host and `import AppKit` has no module. `Extensions-Widgets` fails on the same missing `watchos` SDK (its scheme includes the watch widget extension). |
| **Build (Release sim, arm64 device, unit tests)** | ⚪ **NOT REACHED** | Every dependent leg is downstream of a scheme that cannot construct its graph; no `.app`, `.ipa`, `.dSYM` or test bundle exists. |
| **Runtime (install / launch / lifecycle)** | ⚪ **NOT EXECUTED** | No `.app` was produced; nothing was fabricated to stand in for one. |
| **Feature coverage** | ⚪ **NOT TESTABLE** | Full source inventory is in `FEATURE-INVENTORY.md`; the isolated-instance and ui-test-actions harnesses are ready but no runnable artifact exists. |
| **Performance & stability (1x / 2x)** | ⚪ **NOT MEASURED** | No launchable process. |
| **Overall** | 🔴 **NOT QUALIFIED — BUILD BLOCKED BY PINNED-BASELINE CAPABILITY + APP HOST-TOOL REQUIREMENT** | Two independent, reproduced blockers (watchOS platform absent; macOS-only SwiftGen host build). Neither is a platform defect under the campaign rubric. No issue was filed. |

No platform bug is claimed. Both blockers are capability boundaries that the
baseline documents or that follow from Linux not being macOS, and both are
reproducible from the run links below.

---

## 2. What was executed (real runs, real logs)

All runs are on `ios-linux/ios-linux-qualification`, standard `ubuntu-24.04`,
with the pinned toolchain provisioned by the central workflow and all secrets
unset before the agent script.

| # | Run | Phase | Result | Key finding |
|---|---|---|---|---|
| 1 | [47727414833](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727414833) | build | job ✅, build ❌ (65) | `App-Debug` graph aborts: `Unable to find sdk 'watchos'` |
| 2 | [47727472462](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727472462) | build | job ✅, build ❌ (65) | same; full-SDK attempt fails because the store lacks `WatchOS.platform` |
| 3 | [47729569509](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729569509) | build | job ✅, build ❌ (65) | same with `extract_macos_sdk=true`; store platforms listed as iOS/macOS only |
| 4 | [47730903292](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730903292) | build | job ✅, build ❌ (65) | definitive: store has no watchOS; `Shared-iOS` fails at SwiftGen/AppKit; `Extensions-Widgets` fails on watchOS |

(The job is green because the driver exits 0 for a completed build phase; the
build result is in the legs, not the job status. Run 4 is the authoritative one.)

Leg ledger from run 4 (`evidence/2026-12-07/SUMMARY.md`):

| Leg | Status | Seconds |
|---|---|---|
| clone-app / pin-app | passed | 5 |
| xcodebuild present (`x86sim tool xcodebuild`) | passed | 0 |
| `xcodebuild -list` (19 targets, 20 schemes) | passed | 1 |
| build-debug-configured (as shipped) | **failed (65)** | 67 |
| build-debug-override (compile-only) | **failed (65)** | 51 |
| build-debug-target (`-target App`) | failed (65) | 0 — unsupported by the front end, scheme fallback |
| sdk-install-full | not usable | 12 |
| build-shared-ios | **failed (65)** | 99 — SwiftGen/AppKit |
| build-widgets | **failed (65)** | 51 — watchOS |
| build-release-sim | skipped | — |
| build-device-release | **failed (65)** | 50 — watchOS |

Executed commands (one leg each, full logs in the run artifacts):

```bash
xcodebuild -list -project HomeAssistant.xcodeproj
xcodebuild -resolvePackageDependencies -project HomeAssistant.xcodeproj -scheme App-Debug
xcodebuild -project HomeAssistant.xcodeproj -scheme App-Debug -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' build          # as configured
xcodebuild ... CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
xcodebuild -project ... -scheme Shared-iOS -configuration Debug -sdk iphonesimulator ...
xcodebuild -project ... -scheme Extensions-Widgets -configuration Debug -sdk iphonesimulator ...
```

---

## 3. Blocker 1 — the pinned store has no watchOS platform, and the app always builds its watch app

**Observed (run 4, `build-debug-override`):**

```
error: Unable to find sdk 'watchos'
error: Unable to resolve product type 'com.apple.product-type.application'
error: Couldn't look up product type 'com.apple.product-type.application' in domain '': …
```

**Why it is not a temporary toolchain glitch:** the platform list printed
directly from the decrypted store and from the installed SDK bundle is identical
and has no watchOS:

```
$ cat xcode-store-platforms.txt        $ cat sdk-platforms-after.txt
MacOSX.platform                        MacOSX.platform
iPhoneOS.platform                      iPhoneOS.platform
iPhoneSimulator.platform               iPhoneSimulator.platform
```

`xtool sdk install` (non-slim) from that store finalized only
`iPhoneOS27.2.sdk`, `iPhoneSimulator27.2.sdk`, `MacOSX27.2.sdk`. There is no
watchOS SDK to install, so no installation mode can fix this.

**Why the app needs it:** the `App` target has an unconditional
`Embed Watch Content` copy phase (`project.pbxproj:579-587`, `dstSubfolderSpec = 16`)
and a target dependency on `WatchApp` (`project.pbxproj:761`). Building
`App-Debug` therefore asks for the watchOS SDK before any Swift is compiled.

**What this is:** a documented baseline boundary. `BASELINE.md` §4 states that
`xtool sdk install --slim` targets `arm64-apple-ios`, `arm64-apple-ios-simulator`
and `x86_64-apple-ios-simulator`; the encrypted store is an iOS/macOS store. A
watchOS platform is outside the pinned platform's contract. **Not a defect.**

*Scope note:* at 01:38Z a second store digest (`…@sha256:c60cb98b…`) was added to
the campaign repository's variable. The authorized central runner that executed
these runs still pins the campaign baseline `…@sha256:af4642ca…`, and blocker 2
below is independent of the store, so the build verdict does not depend on that
digest. A later in-repo dispatch with the second digest stopped before the SDK
step on an unrelated workflow path issue (`/mnt` not writable), so it is not
build evidence.

---

## 4. Blocker 2 — the watch-free scheme reaches SwiftGen, which requires a macOS host

`Shared-iOS` does **not** depend on the watch app, so it isolates the rest of the
build. It got substantially further: the 61-target dependency graph (app
frameworks + 20+ Swift packages) resolved, and SwiftPM compiled the packages for
`arm64-apple-ios15.0-simulator` (ZIPFoundation, ObjectMapper, KeychainAccess,
XCGLogger, swift-issue-reporting, …). It then failed in the project's own
`Run SwiftGen` phase:

```
PhaseScriptExecution Run SwiftGen … (in target 'Codegen')
…/BuildTools/.build/checkouts/SwiftGen/Sources/SwiftGenKit/Parsers/Colors/ColorsCLRFileParser.swift:7:8:
error: no such module 'AppKit'
** BUILD FAILED **
```

The phase runs `Tools/build_tool swiftgen`, which `swift run`s the `BuildTools`
package **on the host**. That package is declared `platforms: [.macOS(.v12)]`
(`BuildTools/Package.swift:7`) and its SwiftGen dependency imports AppKit on
`x86_64-unknown-linux-gnu`. AppKit does not exist on Linux, by definition.

`Extensions-Widgets` also fails on `watchos`, because that scheme's build action
includes `Extensions-WatchWidgets` (`project.pbxproj:4441`-family phases and the
watch widget target). It therefore does not provide an independent iOS-only
datapoint.

**What this is:** an application-side host-tool requirement, not a platform
defect. The platform cannot provide AppKit; the app's codegen step assumes a Mac
host. Upstream CI only ever runs this phase on macOS. **Not a defect.**

---

## 5. What this means for the other dimensions

- **Signing was never reached.** The as-configured leg failed during graph
  construction, before any signing/provisioning step, so no statement is made
  about signing or entitlements on Linux.
- **Release simulator, device `.ipa`/`.dSYM`, `Tests-Unit`:** downstream of the
  same schemes; not attempted beyond the recorded failures. `Tests-Unit` would
  build `App` and hit blocker 1.
- **x86sim runtime, UITA, isolated Home Assistant, 1x/2x:** no `.app` exists, so
  Phases C–E are `NOT EXECUTED`. The harness (`run-qualification.sh` runtime
  section, `uitests/qualify_home_assistant.py`, `scripts/ha-isolated-instance.sh`,
  `scripts/ha-assert.py`) is committed and dispatches unchanged if an `.app`
  becomes available.

### Positive platform observations (not app verdicts)

- `xcodebuild -list` correctly reads the hand-written `project.pbxproj`: 19
  targets, 20 schemes.
- The scheme's Swift package graph resolves and SPM targets compile for the iOS
  simulator with the pinned Swift 6.4.3 + Darwin SDK.
- The failure is in project-specific build-phase/platform requirements, not in
  the compiler, linker, SDK access or package handling.

---

## 6. Reproduce

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-13-home-assistant-ios \
  -f app_slug=13-home-assistant-ios \
  -f script_relpath=apps/13-home-assistant-ios/run-qualification.sh \
  -f phase=build -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=false -f extract_macos_sdk=true
```

Artifact: `campaign-13-home-assistant-ios-evidence` (7-day retention), also
mirrored in sanitized form under `evidence/2026-12-07/`.

---

## 7. Issues filed

**None.** Rubric check for both blockers:

| Criterion | WatchOS blocker | SwiftGen/AppKit blocker |
|---|---|---|
| 1. Reliably reproduced | ✅ 4 runs | ✅ run 4 |
| 2. Logs/source inspected | ✅ | ✅ with file:line |
| 3. App-side/harness ruled out | ✅ | ❌ — the phase is app-owned and macOS-only |
| 4. Compared to baseline | ✅ baseline scopes slim SDK to iOS | ✅ AppKit is macOS-only |
| 5. Component identified | ✅ store contents, not `x86sim`/`xtool` logic | ✅ app build tooling |
| 6. No duplicate | n/a | n/a |

Neither blocker is a platform defect, so neither was filed. One **secondary**
platform gap discovered while attempting the workaround was confirmed and filed
against the right component: `x86sim`'s `xcodebuild` accepts `-target` but does
not honour it and fails with no diagnostic — https://github.com/p2pKit/fb3cbgcbnf/issues/1
(severity low; it is not the reason this app cannot build).

**What would unblock qualification (outside the read-only policy):** a pinned
store that includes `WatchOS.platform`, and either a macOS host for the `CodeGen`
phase or committed use of its outputs with the phase skipped upstream.

---

## 8. Honesty statement

No application source, build configuration, dependency, platform component or
Apple SDK was modified. The only environment adaptation was installing the same
decrypted Xcode store without `--slim` (and dispatching with
`extract_macos_sdk=true`), which changed no application file and is recorded as a
distinct leg. No local build, test or simulator was run. Every "not executed" is
labelled with its cause; every failure quoted above comes from a linked run log.
