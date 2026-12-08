# Kira Manga — Phase Checkpoint (Agent 01)

Updated: 2026-12-07 (UTC). Agent: Qualification Agent 01 — Kira Manga. Mode: strictly read-only.


## Status in one line

**Runtime: PASS** — after the userns fix, `x86sim check` reports `ok Darling` + `CPU (llvmpipe)`, the app
installs, launches, stays `running: true` and renders its Compose UI (screenshot). `ios-linux/xtool#69`
closed. Journeys: `startup` passes; the rest are blocked by the harness pointer payload, not the app.

**Latest run (48034742497):** journeys `startup`, `onboarding`, `lifecycle` PASS; the rest stop at the
icon-only main tab bar (labels not exposed), with AX dumps captured. Build + render remain PASS.

**Build: PASS** (real arm64 iOS-Simulator `.app`, 620 files, 139,243,040-byte `MH_EXECUTE`, platform 7,
minOS 15.0, `ubuntu-24.04`, 362–629 s across runs). **Runtime: FAIL (platform)** — guest boots and the app
installs/launches, then aborts with `kotlin.IllegalStateException: MetalRedrawer requires MTLDevice`
(`MTLDevice` is nil in the guest). Filed as **ios-linux/xtool#69**. Features remain unverified because no
frame is ever rendered.
Nothing was fabricated; the build evidence is real and reproducible.

## Empirical build evidence (2026-12-07)

| Run (`kira-manga/kira-app`) | Result |
|---|---|
| `47759123596` | Build job **success**; bundle verified (arm64, platform 7, minOS 15.0, 620 files); packaging + receipt |
| `47782637808` | Build **success**; runtime lane reached guest creation |
| `47789233408` | Build **success**; `x86sim check` → simulator parts missing; install `1102` × 6 |
| `47795451021` | Build **success**; fail-fast precheck + store diagnostic (store contains no CoreSimulatorBridge/SimulatorHID) |

Toolchain receipts from those runs: pinned xtool/x86sim/actool provisioned; Xcode 27.2 store decrypted
and `xtool sdk install --slim` produced `iPhoneOS27.2`, `iPhoneSimulator27.2`, `MacOSX27.2`; Kotlin/Native
2.4.21 Linux→Apple overlay built and patched; `actool` compiled the asset catalog (needs `librsvg2-bin`);
Swift host (22 files incl. the 18-file native reader) compiled; `:composeApp` static framework linked;
bundle assembled and ad-hoc signed.

Application-side deviations (isolated branch only, documented in REPORT §2.3): Kotlin 2.4.21;
Firebase-optional `AppDelegate`; CrashKiOS optional; lock/verification-metadata refresh; two trusted
overlay jars; settings guard hatch used only for the refresh.

## Confirmed runtime defect (issue)

`ios-linux/xtool#69` — Compose Multiplatform iOS aborts with `MetalRedrawer requires MTLDevice` on x86sim.
Reproduced in `1x` and `2x` in runs `47884950842` and `47892190903`; the app's Swift host and Koin bootstrap
complete first, and the crash is inside Compose's Metal redrawer construction. The runner also reports
`warn Graphics (Vulkan): no Vulkan driver`.

## Earlier blocker (fixed upstream)

Campaign store was SDK-only → `x86sim` could not set up `SimulatorHID`/`CoreSimulatorBridge` (issue #29).
Fixed centrally: the store now carries `XcodeSystemResources.pkg`, which the in-repo lane extracts with
`x86sim ctl xip applesim`. Guest boot/install/launch all work now.

## Release / device lanes

Debug simulator build is qualified. Release simulator and arm64 device IPA are **not qualified**: the
app-side Release gate needs the signed source-config inputs (now wired from repository variables), and
the Release + device links did not finish inside the last job budget (step terminated, no artifact).
Re-run with `refresh_dependencies=false` and only the Release/IPA lanes if those are required.

## Latest probe (2026-12-08): ICD fixed, Darling missing

Removed the manual ICD overrides; `x86sim check` now reports `CPU (llvmpipe)` with no
`vkCreateInstance failed`, but the new image (`1cb644c6`) reports `FAIL Darling: not installed yet`, the
guest does not reach Home (`boot_seconds=0`) and no install happens. Asked on #69 for the exact Darling
provisioning used by the working lanes. `X86SIM_DATA` kept at `$RUNNER_TEMP/x86sim/data` (moving it lost
Darling + runtime); `A64_STATE=/tmp/xs/state` keeps the mltvk socket short.

## Remediation for the remaining defect

```
x86sim check
  fail  Apple's simulator parts: SimulatorHID, CoreSimulatorBridge are not set up
        x86sim dev setup sdk --xip <Xcode.xip>
```

Provide the Xcode 27.2 `.xip` (or a store containing `CoreSimulatorBridge.framework` /
`SimulatorHID.framework`) and run `x86sim dev setup sdk --xip …` on the runner; then re-dispatch the
same workflow. The build lane needs no change. Optionally pass `activation_link` to unlock content
journeys.



**Phase A complete. Phase B/C/D/E BLOCKED** — two independent, reproducible blockers: the campaign's
platform credentials are absent from every repository this account can reach, and the application's
iOS host is not expressible on the pinned Linux toolchain without either Firebase-on-SwiftPM support or
a Kotlin/Native overlay for Kotlin 2.4.0. No build, install, launch, UI test or measurement was run, and
none was faked.

## Pins

| Item | Value |
|---|---|
| Application | `kira-manga/kira-app` (public, admin access) |
| Commit | `e1b93382d4df46a510fc22105dfad0917c8763d2` (`main`, 2026-10-21T17:37:18Z) |
| App version | 1.0.5 (`gradle.properties`), iOS marketing 1.0.7 (`iosApp/project.yml`) |
| Bundle id | `me.manga.kira` / `me.manga.kira.debug` (Debug) |
| Kotlin / Gradle | 2.4.0 / 9.6.1 |
| Campaign central repo | `p2pKit/fb3cbgcbnf` branch `agent-01-kira-manga` |
| Platform | xtool `4af76c88`, x86sim `0b82626e6`, metal2vulkan `e6a538c6b`, ui-test-actions `eb4aa111`, Xcode store `…af4642ca…`, runtime `24B8117` |
| Platform helpers checkout | `ios-linux/ios-linux-qualification` @ `b70c4469533a2e973375d1a0e93b9a823cc66d07` (public, read-only) |

## Phase log

### Phase A — source & feature inspection (DONE)

| Step | Result |
|---|---|
| Repository access / license | Public, `ADMIN` on the repo; **no declared license** (`license.spdx_id == null`). Read-only qualification only; no redistribution. |
| Pin exact commit | `e1b93382…`; `main` HEAD verified equal at dispatch time by the workflow preflight. |
| Build system | 16-module KMP/Compose Gradle build (Kotlin 2.4.0, AGP 9.2.1, Gradle 9.6.1) + **xcodegen-generated** iOS host with Firebase 12.15.0 SwiftPM and a Gradle pre-build script. `.xcodeproj` intentionally git-ignored. |
| Native deps | Vendored `libwebp.a` (device + simulator slices) via cinterop; Room BundledSQLite; private `me.manga.kira.source:source-engine:0.2.7` from GitHub Packages. |
| Apple frameworks | UIKit, SwiftUI, ImageIO (AVIF), Security/Keychain, BackgroundTasks, UserNotifications, WebKit, CryptoKit, zlib, Firebase (Release-only behaviour, compile-time linkage). 110 `iosMain` Kotlin files. |
| Feature inventory | `FEATURE-INVENTORY.md` — 24 routes, 30 feature rows, framework surface, deferred areas, activation-link constraint. |
| Build analysis | `BUILD-ANALYSIS.md` — three-bucket classification with source citations and the fail-closed plan. |
| External manifest | `manifest/xtool.yml` (+ harness entry, harness Info.plist, gradle bridge, apply/verify script). Schema checked against `xtool@4af76c88 Sources/PackLib/PackSchema.swift`. |
| Workflow authoring | `.github/workflows/qualify-01-kira-manga.yml` (central) and `kira-app-workflow/qualify-ios-linux-campaign.yml` (in-repo lane, installed on branch `qualify/ios-linux-campaign`). |
| UITA test script | `uitest/kira_suite.py` + `uitest/uita_primitives.py` + `uitest/SCENARIOS.md` (19 journeys; content journeys declared blocked without an activation link). |

### Phase B — build qualification (BLOCKED on credentials; lane now build-ready)

**2026-12-07 update (owner-authorized remediation).** The application-side blockers were removed on
branch `qualify/ios-linux-campaign`:

| Blocker | Resolution |
|---|---|
| Kotlin 2.4.0 not covered by the Linux→Apple overlay | `gradle/libs.versions.toml` → **2.4.21** (patch bump); locks + sha256 verification metadata regenerated by the workflow (`--write-locks --write-verification-metadata`) and uploaded for review |
| Firebase SwiftPM not resolvable by xtool | `AppDelegate.swift` Firebase imports + `MessagingDelegate` conformance guarded by `#if canImport(...)`; Debug behaviour unchanged |
| XcodeGen | not needed: the external manifest supplies host sources/Info.plist/resources; xtool expands `$(SETTING)` placeholders in the real `Info-Debug.plist` |
| libffi | macOS-host-only path, not part of the Linux lane; platform overlay provides host deps + Apple sysroot |
| `QUALIFICATION_COMPONENT_REGISTRY_REF` variable | **set** on `kira-manga/kira-app` (public store digest) |

Remaining: the two platform secrets (below). No workflow run is possible until they exist.


Checks performed, in order:

1. `gh api repos/kira-manga/kira-app/actions/secrets` → 14 secrets; **no** `QUALIFICATION_COMPONENT_AGE_IDENTITY`,
   **no** `IOS_LINUX_GHCR_TOKEN`. Environment `google-play-internal` adds only Android signing secrets.
2. `gh api repos/kira-manga/kira-app/actions/variables` → **no** `QUALIFICATION_COMPONENT_REGISTRY_REF`.
3. `gh api repos/p2pKit/fb3cbgcbnf/actions/secrets` → `total_count: 0`.
4. `gh api orgs/ios-linux/packages/...` → `403 … need at least read:packages`; token scopes are
   `gist, read:org, repo, workflow`. The pinned images therefore cannot be pulled from this account,
   and the age identity for the Xcode store cannot be reconstructed.
5. Re-checked after authoring/pushing at 2026-12-07T00:54:00Z (`REPORT.md` §9.5): still absent —
   `kira-manga/kira-app` has 14 non-platform secrets and 3 app variables, `p2pKit/fb3cbgcbnf` has 0
   secrets. Branch `qualify/ios-linux-campaign` exists at `a31d68a1`.

Build commands were **not** dispatched: without the age identity the store cannot be decrypted and
without the GHCR token `xtool`/`x86sim` cannot be pulled, so every lane would abort at provisioning.
Dispatching a knowingly-doomed run would produce no qualification signal, so the workflow's own
preflight gate is the documented failure path.

### Phase C — simulator install & launch (BLOCKED)

Requires a built `.app` (Phase B) and the pinned `x86sim` image (GHCR token). `scripts/runtime.sh` is
authored and syntax-checked; it has never executed.

### Phase D — comprehensive functional UI testing (BLOCKED)

`uitest/kira_suite.py` is authored against the real `LiveUI` API surface (`LiveUI.open`,
`ui.action`, `ui.click(selector=)`, `ui.inspect`, `inspect` node schema `role/label/value/bounds/
owner_app/accessibility_id`). Selectors come from the app's own English resource catalog. Blocked on C.

### Phase E — performance & stability (BLOCKED)

Metrics defined in `uitest/SCENARIOS.md` §Phase E. Launch/install/tap-latency instrumentation is part
of `runtime.sh`; frame-rate and framebuffer-publish metrics require the SIMFB instrumentation and are
marked not executed.

## Evidence index

| File | Contents |
|---|---|
| `BUILD-ANALYSIS.md` | build system, dependency, framework and credential analysis with file:line citations |
| `FEATURE-INVENTORY.md` | 24-route / 30-feature inventory, activation-link constraint, framework surface |
| `manifest/` | external `xtool.yml`, harness sources, Info.plist, apply/verify script, pins |
| `uitest/` | suite, primitives, scenario plan |
| `scripts/qualify.sh`, `scripts/runtime.sh`, `scripts/verify_app.py` | build and runtime lanes, bundle verifier |
| `kira-app-workflow/qualify-ios-linux-campaign.yml` | in-repo execution lane (installed on the branch) |
| `REPORT.md` | verdicts, blockers, prerequisites, reproduction |

## Open questions for the campaign owner

1. Provision `QUALIFICATION_COMPONENT_AGE_IDENTITY`, `IOS_LINUX_GHCR_TOKEN` and
   `QUALIFICATION_COMPONENT_REGISTRY_REF` in `kira-manga/kira-app` (or in central, plus
   `KIRA_PACKAGES_READ_TOKEN` — which we will not request).
2. Kotlin 2.4.0: add a platform overlay, or approve an explicit 2.4.21 substitution for this app.
3. Harness acceptance: is framework + harness host evidence acceptable for the Compose surface, given
   the shipping delegate cannot compile without Firebase-on-SwiftPM? If not, Runtime/Feature stay
   blocked until the app itself changes.
