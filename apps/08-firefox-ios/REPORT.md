# Firefox for iOS — Independent Compatibility Qualification Report

**Application:** Firefox for iOS — `https://github.com/mozilla-mobile/firefox-ios`
**Revision under test:** `8b3f186d830e52ffa9f2582f00f427d9dff06450` (`main`, MPL-2.0, public)
**Channel/bundle under test:** Fennec (developer), `org.mozilla.ios.Fennec`, version 163.0
**Platform baseline:** `xtool 4af76c8807293861beb9fe948b781477ec3d35bf` · `x86sim 0b82626e615b3f3547b6d52e8d2c9a41e78e8391` · `metal2vulkan e6a538c6b` · `ui-test-actions eb4aa1116513de6228b23a599782a7a2c2e16f41` · Xcode 27.2 / 27B52 · iOS Simulator runtime 24B8117 · `ubuntu-24.04` GitHub-hosted runners
**Agent:** 08 — Firefox for iOS · **Branch:** `agent-08-firefox-ios` in `p2pKit/fb3cbgcbnf` · **Date:** 2026-12-07

---

## 1. Verdicts

### Build — **BLOCKED: unsupported build system**

The application is a **3.2 MB, 22-target Xcode project** (`firefox-ios/Client.xcodeproj`, `objectVersion 70`, 17 shell-script build phases) whose inputs are produced by Xcode-only build phases and by a Node/webpack pipeline. `xtool` accepts exactly two input shapes — a SwiftPM `Package.swift`, or a declarative `xtool.yml` (v2) `host:` manifest — and neither can express this project without re-implementing app-owned build configuration, which the read-only policy forbids.

This is **not** an `xtool` defect and **not** evidence that the toolchain fails on real apps: no supported input form of this particular project exists. The precise blockers are in §4 and in [`build-system-audit.md`](./build-system-audit.md).

One genuinely SwiftPM-shaped surface exists and is queued as the positive build probe: `BrowserKit` (557 Swift files, `swift-tools-version 6.2`), which contains `WebEngine`, the WKWebView engine abstraction.

### Runtime — **NOT RUN (blocked upstream)**

No simulator `.app` was produced, so `x86sim` install, launch, lifecycle, and `metal2vulkan`-backed rendering were never exercised. No runtime verdict is claimed in either direction.

### Feature — **NOT RUN (blocked upstream)**

The complete feature suite exists and is wired to run the moment a `.app` appears (§7), but WebKit, JavaScript execution, tabs, navigation, cookies, history, downloads, private browsing, permissions and accessibility were **not** executed. No feature pass or failure is reported.

### Overall — **BLOCKED (build system), no platform defect found or claimed**

Firefox for iOS cannot be qualified end-to-end on the pinned Linux platform in this campaign, because the application's build is Xcode-specific in ways the read-only policy does not permit substituting. Building it would require replacing five categories of app-owned build configuration, which would invalidate any runtime result obtained from the resulting bundle.

---

## 2. What was actually executed

| Activity | Result | Evidence |
| --- | --- | --- |
| Source pin, licence, access verification | complete | `CHECKPOINT.md` §1 |
| Build-system inspection (project, phases, dependencies, generated inputs) | complete | `build-system-audit.md` §2–§5 |
| Feature inventory (14 areas, 3,459 Swift files, 865 `.lproj`, 19 asset catalogs) | complete | `feature-inventory.md` |
| External manifest authored (`xtool.yml` v2 `host`) | complete, expected-to-fail documented | `apps/08-firefox-ios/xtool.yml` |
| Controlled fixtures authored and locally validated | complete | `fixtures/` (index 200, attachment 1,054 B, 302, duplicate `Set-Cookie`, JSON echo, 404) |
| UITA feature suite + perf/stability suite authored | complete | `tests/` |
| Workflow authored, pushed, executed | run [`47726199201`](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726199201) | failed at the secret gate in 9 s |
| Phases B–E (build, runtime, features, performance) | **not executed** | blocked at preflight; see §3 |

The single workflow run is itself evidence: it proves the gate is placed correctly — it fails **before** any download with the exact prerequisite named, rather than 15 minutes later inside a Docker pull.

```
preflight (secrets and pinned inputs)  ✗ 5s
  ✓ Set up job
  ✓ Run actions/checkout@v4
  ✗ Verify repository secrets
  ##[error] Missing IOS_LINUX_GHCR_TOKEN QUALIFICATION_COMPONENT_AGE_IDENTITY.
           Build qualification cannot start: xtool, x86sim and the Xcode 27.2 store are
           private ghcr.io/ios-linux artifacts and the SDK is age-encrypted.
build qualification (xtool + Xcode 27.2 SDK)  – skipped
runtime, features and performance (x86sim)    – skipped
```

---

## 3. Blocking prerequisite (exact, verified twice)

`gh secret list -R p2pKit/fb3cbgcbnf` — account has `admin: true` on the repository — returns **zero secrets** (checked before the push and again after the run). Only the variable
`QUALIFICATION_COMPONENT_REGISTRY_REF=ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…` exists.

| # | Missing item | Why nothing can proceed without it |
| --- | --- | --- |
| 1 | `secrets.IOS_LINUX_GHCR_TOKEN` (`read:packages` on `ios-linux`) | `shared/provision-baseline.sh` starts with `oras manifest fetch` against `qualification-xtool-ci@sha256:e9eaeab0…`, then pulls `qualification-x86sim-ci@sha256:2cd682e3…`; `shared/setup/receive-xcode-registry.sh` additionally pulls the private Xcode component. Without it the very first `oras` call fails, and the revision annotations cannot even be verified. |
| 2 | `secrets.QUALIFICATION_COMPONENT_AGE_IDENTITY` | The Xcode 27.2 store is age-encrypted. `receive-xcode-registry.sh` writes the key as `identity.txt`; `decrypt-xcode-component.sh` needs it to produce `artifact.zip`. Without it there is no SDK input for `xtool sdk install --slim`. |

When both exist, the workflow needs no edits: `preflight` passes, `build` provisions the pinned toolchain, and `runtime`/`blocked` resolve automatically based on whether a `.app` appears.

---

## 4. Build qualification — detailed findings

### 4.1 Input shape: `.xcodeproj` is not an `xtool` build input

Verified in the pinned tool source (`Sources/XToolSupport/DevCommand.swift` @ `4af76c88`):

```swift
guard contents.contains("Package.swift") || contents.contains(where: { $0.hasPrefix("Package@") && $0.hasSuffix(".swift") })
  else { throw Console.Error("Could not find Package.swift in this directory.") }
```

and, for the v2 path, `host.project` merely *returns* the project path for the macOS host flow — it does not build it. Everything else runs through `OriginalHostBuildOperation`, which resolves `host.sources`, compiles them, and packs declared resources. There is no hook that could run a build phase.

### 4.2 The app's build phases are load-bearing

| Phase | What it produces/does | Consequence for a schema-only build |
| --- | --- | --- |
| `Glean SDK Generator Script` (×3) | `Client/Generated/Metrics/Metrics.swift`, `Storage/Generated`, `Sync/Generated` | **Missing generated Swift sources** — compile fails at the first `GleanMetrics` reference |
| `Nimbus Feature Manifest Generator Script` | `Generated/NimbusFeatureManifest.swift` from `nimbus.fml.yaml` | **Missing generated Swift sources**; the generator binary (`bin/nimbus-fml.sh`) is `.gitignore`d, downloaded by `bootstrap.sh`, and is macOS-only |
| `Add Browser Data Transfer Activities` | rewrites the built `Info.plist` activity graph | Post-build product mutation the schema cannot express |
| `Populate test-fixtures` / `Populate reader-mode` | `rsync` into `${TARGET_BUILD_DIR}/Client.app` | Bundle contents sourced from outside the schema's `resources` |
| `Conditionally Add Optional Resources` | Debug-only asset copy | Per-configuration injection |
| `Strip Symbols` | `strip -rSTx` on the Firefox configuration | Release binary mutation |
| `Swiftlint`, `Run Periphery` | lint/dead-code scans | CI-only, but Xcode-invoked |
| `Remove Frameworks/` ×4, `Move nested frameworks` | bundle surgery | Conflicts with `xtool`'s own nested-bundle handling |

### 4.3 Four required inputs are absent from a clean checkout

`.gitignore` at the pinned revision excludes — and the GitHub contents API returns **404** for — `firefox-ios/Client/Generated`, `firefox-ios/Storage/Generated`, `firefox-ios/Sync/Generated`, `firefox-ios/Client/ContentBlocker/Lists`. The same file excludes all 11 webpack outputs:

```
AllFramesAtDocumentStart.js   AllFramesAtDocumentEnd.js
MainFrameAtDocumentStart.js   MainFrameAtDocumentEnd.js
WebcompatAllFramesAtDocumentStart.js  ProxyLeakGuardAllFramesAtDocumentStart.js
NightModeAllFramesAtDocumentStart.js  AutofillAllFramesAtDocumentStart.js
AddressFormManager.js         TranslationsEngine.js
translations-engine.worker.js
```

Those bundles *are* the browser's in-page features (reader mode, night mode, autofill, proxy-leak guard, translations, the `window.__firefox__` bridge). A bundle assembled without them compiles only if the Swift still references them — and at runtime it silently loses the features the qualification is supposed to measure. That is precisely why a synthetic bundle cannot be trusted for a runtime verdict.

### 4.4 Dependencies the project owns internally

* **9 SwiftPM packages** declared in the `.pbxproj`: `glean-swift`, `Kingfisher 8.17.0`, `GCDWebServer` (branch-pinned fork), `KIF`, `Fuzi` (branch-pinned fork), `MappaMundi`, `sentry-cocoa 9.32.0`, `swift-certificates`, and the `ModifiedCopyMacro` Swift macro.
* **2 Rust binary targets** via `MozillaRustComponents/Package.swift`: `MozillaRustComponents.xcframework` (checksum `80421ff5…`, version `164.0.20261206050325`) and `FocusRustComponents.xcframework`, both served from `firefox-ci-tc.services.mozilla.com`. The `.pbxproj` links `RustMozillaAppServices.framework` into 14 build files across the app, extensions and tests.
* **6 extension products** (`ShareTo`, `ActionExtension`, `CredentialProvider`, `NotificationService`, `WidgetKitExtension`, `Sticker`) with their own Info.plists and entitlements, embedded by Xcode.
* **Entitlements that cannot be honoured off-device**: `com.apple.developer.web-browser`, `browser.app-installation`, `authentication-services.autofill-credential-provider`, `networking.multipath`, `aps-environment`, app group `group.org.mozilla.ios.Fennec`, and a keychain access group built from `$(AppIdentifierPrefix)` (resolvable only from a provisioning profile).

### 4.5 The read-only boundary, stated plainly

To produce a `.app` on Linux one would have to: re-declare the nine packages plus a macro externally; run `sdk_generator.sh` with `glean_parser` 22.0; build or substitute `nimbus-fml`; run `npm install && npm run build`; build and embed five extensions; and post-process `Info.plist` and Release symbols. Each of those is a re-implementation of app-owned build configuration. Substituting them and then reporting runtime results would describe a bundle Mozilla does not ship — therefore the honest answer is a build block.

### 4.6 Build attempts the workflow performs when unblocked

| Attempt | Command | Purpose | Expected outcome |
| --- | --- | --- | --- |
| A | `xtool build -c debug` in `firefox-ios/` | Existing configuration | rejection: no `Package.swift` |
| B | `xtool build -c debug` with the external `xtool.yml` | Best-effort host build | first compile error at the generated-code boundary (verbatim log kept) |
| C | `swift build --swift-sdk darwin --target WebEngine` (debug, release, `--build-tests`) | Isolate the SwiftPM engine | likely pass — the one positive Build signal |
| D | `swift package resolve` + HEAD of the Taskcluster URL | Rust XCFramework consumption | proves `xtool`/SwiftPM can or cannot consume the binary target |
| E | `xtool build --triple arm64-apple-ios -c release` | Device `.ipa`/`.dSYM` | skipped with `blocked_upstream=…` when A/B produce no app |

Debug and Release simulator `.app`, ARM64 iPhoneOS `.ipa`/`.dSYM`, and unit tests are all gated in that order, and each skip is recorded in the run summary rather than silently omitted.

---

## 5. Runtime, feature and performance — status and plan

Nothing in this section was executed; it records exactly what will run and why each choice is defensible, so the next holder of the secrets does not have to re-derive it.

* **Device:** pinned runtime `24B8117` (iOS 27.2), `x86sim` `0b82626e`, fidelity `fast` (1x) then `high` (2x) via `x86sim-ci.sh prepare/boot`.
* **Install/launch/lifecycle:** `x86sim install` → `launch` → AX-node wait → `terminate` → relaunch → `app-state` diff, with screenshots at each step.
* **Feature driver:** `ui-test-actions` pinned at `eb4aa111`, `target: ios`, `ios-backend: x86sim`, bundle allowlist `org.mozilla.ios.Fennec`, package installed by path, deep-link schemes `firefox,fennec`.
* **Fixtures:** a controlled local HTTP server (`127.0.0.1:8765`) with 12 pages, so no external network is involved and no third-party site is contacted.
* **Performance:** cold/warm launch, six-page navigation latency (p50/p95), accessibility-snapshot latency (the per-step cost a UI suite pays), memory from `app-state`, and a 12-iteration navigation loop that detects process replacement (crash/relaunch) by PID change.

Because this phase never ran, **no statement is made about whether Firefox renders, navigates, downloads or stores data under `x86sim`.** Any such statement would be fabrication.

---

## 6. Platform-defect assessment (issue filing)

**No issue was filed.** The six-criterion rubric was applied as follows:

| Criterion | Assessment |
| --- | --- |
| 1. Reliably reproduced | ✗ — no build or runtime was executed; a missing-credential gate is an environment state, not a reproducible platform behaviour |
| 2. Logs, crash reports, screenshots, source paths | Partial — static source paths and one CI run exist; no compiler or runtime log exists |
| 3. Application-side and harness errors ruled out | Not applicable — the blocker is the application's build system, i.e. explicitly in scope for Phase A/B, not a platform fault |
| 4. Compared against baseline or minimal repro | ✗ — no minimal repro was executed |
| 5. Responsible component identified | The responsible component is the application's Xcode project, not `xtool`/`x86sim`/`metal2vulkan`/`ui-test-actions` |
| 6. Duplicate check | Not reached (`gh issue list` would be the final step) |

The only environment problem found — missing `IOS_LINUX_GHCR_TOKEN` and `QUALIFICATION_COMPONENT_AGE_IDENTITY` — is a campaign provisioning gap that affects all 14 agents, not a platform defect, so it is reported here and in `CHECKPOINT.md` rather than filed.

---

## 7. Artifacts

| Path | Content |
| --- | --- |
| `apps/08-firefox-ios/REPORT.md` | This report |
| `apps/08-firefox-ios/CHECKPOINT.md` | Phase A checkpoint, pin verification, read-only compliance, secret prerequisite |
| `apps/08-firefox-ios/build-system-audit.md` | Source-level audit of every build blocker and the attempt plan |
| `apps/08-firefox-ios/feature-inventory.md` | 14-area inventory with fixture and driver mapping |
| `apps/08-firefox-ios/manifest.json` | Machine-readable pin, 22-target inventory, dependency graph, strategy |
| `apps/08-firefox-ios/xtool.yml` | External Option A manifest (v2 `host`), documented as expected-to-fail |
| `apps/08-firefox-ios/fixtures/` | 12 HTML pages, `harness.js`, `sw.js`, `serve_fixtures.py` (attachment/redirect/cookie/slow/echo endpoints) |
| `apps/08-firefox-ios/tests/uita_suite.py` | Accessibility-driven feature suite (11 areas, PASS/FAIL/SKIP/BLOCKED accounting) |
| `apps/08-firefox-ios/tests/perf_stability.py` | 1x/2x launch, navigation, snapshot-latency, memory, stability metrics |
| `.github/workflows/qualify-08-firefox-ios.yml` | Preflight gate + 5 build attempts + gated runtime/feature/perf jobs |

---

## 8. Reproduction

```bash
# 1. Provision the two secrets in p2pKit/fb3cbgcbnf (see §3).
# 2. Dispatch the qualification.
gh workflow run qualify-08-firefox-ios.yml --ref agent-08-firefox-ios -R p2pKit/fb3cbgcbnf

# 3. Inspect build evidence.
gh run list -R p2pKit/fb3cbgcbnf --workflow qualify-08-firefox-ios.yml --limit 3
gh run download -R p2pKit/fb3cbgcbnf --name ffios-build-evidence

# Fixtures, independently of the workflow:
python3 apps/08-firefox-ios/fixtures/serve_fixtures.py --host 0.0.0.0 --port 8765
```

Verified failure without the secrets (this campaign):
<https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726199201>

---

## 9. Confidence and limitations

**High confidence** in the build verdict: it rests on the pinned tool's own input validation, the project file itself (3.2 MB, inspected directly), the 17 build phases, the `.gitignore`-vs-API-404 evidence for generated inputs, and the declared dependency graph. None of it depends on an unavailable credential.

**Explicit limitations:**

1. **No empirical build log.** Attempts A–E are authored and gated but unexecuted. The first-failure line for the external manifest is predicted, not measured.
2. **No runtime observation.** Nothing is claimed about WebKit, JavaScript, tabs, cookies, downloads, private browsing, permissions or accessibility behaviour on this platform.
3. **`BrowserKit/WebEngine` status unknown.** It is the most likely positive build result, and remains unverified.
4. **Entitlement-gated features cannot be fully validated** even with a `.app`: web-browser entitlement, APNs, App Groups with `$(AppIdentifierPrefix)`, Sign in with Apple, associated domains, NFC/Secure Enclave and push are device/service-bound and would need separate reasoning if they fail.

---

## 10. Next steps

1. Provision `IOS_LINUX_GHCR_TOKEN` and `QUALIFICATION_COMPONENT_AGE_IDENTITY`; re-dispatch. No workflow change is required.
2. Paste the verbatim Attempt B first-failure lines and the Attempt C result into `build-system-audit.md` §6 and re-issue this report with an empirical Build verdict.
3. If Attempt C succeeds, publish it as the platform's positive data point for a real Mozilla SwiftPM browser-engine package, clearly separated from the application verdict.
4. If Mozilla ever ships an app-level `Package.swift` (or the `BrowserKit`/`SampleBrowser` split matures into a buildable app target), re-run this workflow unchanged — it is written against source globs, not against a file list.
5. Do not file platform issues from this report; there is no confirmed platform defect.
