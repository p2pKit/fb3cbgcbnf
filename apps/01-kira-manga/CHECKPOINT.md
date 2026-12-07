# Kira Manga — Phase Checkpoint (Agent 01)

Updated: 2026-12-07 (UTC). Agent: Qualification Agent 01 — Kira Manga. Mode: strictly read-only.

## Status in one line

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

### Phase B — build qualification (BLOCKED)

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
