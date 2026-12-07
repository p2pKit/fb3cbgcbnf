# Qualification Report — Agent 05: Ice Cubes

| | |
|---|---|
| **Application** | Ice Cubes (native SwiftUI Mastodon client) |
| **Repository** | `https://github.com/Dimillian/IceCubesApp` (public) |
| **Pinned revision** | `98098b9c4b5928f89f338203193c2bf40ab7f38c` — *chore: bump app and extension versions to 2.1.7*, 2026-10-13 |
| **Version** | marketing `2.1.7`, build `3066` |
| **Licence** | AGPL-3.0 (`LICENSE`) — access verified by anonymous clone |
| **Branch** | `agent-05-ice-cubes` in `p2pKit/fb3cbgcbnf` |
| **Platform baseline** | `xtool 4af76c88`, `x86sim 0b82626e6`, `metal2vulkan e6a538c6b`, `ui-test-actions eb4aa11`, Xcode 27.2/27B52, iOS 27.2 (24B8117), free `ubuntu-24.04` runners |
| **Report date** | 2026-12-07 |

---

## Verdicts

### Build verdict — **BLOCKED (harness prerequisite), not an app limitation**

No build could be executed. The two repository secrets that unlock the pinned `xtool` / `x86sim` container images and
the encrypted Xcode 27.2 SDK store are **not provisioned** in `p2pKit/fb3cbgcbnf`:

* `IOS_LINUX_GHCR_TOKEN` — **MISSING**
* `QUALIFICATION_COMPONENT_AGE_IDENTITY` — **MISSING**
* `vars.QUALIFICATION_COMPONENT_REGISTRY_REF` — present (and pinned as required)

Verified two independent ways with repository `admin` rights, so the empty result is authoritative and not a
permission artefact: `gh secret list -R p2pKit/fb3cbgcbnf` (no rows) and
`gh api repos/p2pKit/fb3cbgcbnf/actions/secrets --jq .total_count` → `0`. Transcript:
[`evidence/preflight-2026-12-07.txt`](evidence/preflight-2026-12-07.txt).

Confirmed inside GitHub Actions as well: the workflow's own preflight ran on a free `ubuntu-24.04` runner and failed
with exactly two annotations — `IOS_LINUX_GHCR_TOKEN is not provisioned` and
`QUALIFICATION_COMPONENT_AGE_IDENTITY is not provisioned` — while `vars.QUALIFICATION_COMPONENT_REGISTRY_REF`
resolved correctly. Run: [qualify run 47726551202](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726551202).
The build and runtime jobs were correctly skipped (`needs.preflight.outputs.ready == '1'`).

**Static assessment of the app itself: buildable in principle, with no unsupported build system.**
Ice Cubes is a clean, script-free, five-target Xcode project (app + 4 app extensions) over an ordinary SwiftPM graph
(13 local packages, 18 resolved remote pins, 5 test targets). There is no CocoaPods/Carthage/Tuist/Bazel/CMake/Go,
no Swift macro or compiler-plugin target, no `.metal` shaders, no `PBXShellScriptBuildPhase`, no LFS, no private
dependency. The full analysis, including the three target-membership hazards below, is in
[`BUILD-ANALYSIS.md`](BUILD-ANALYSIS.md).

Three properties make a **faithful** build non-trivial, and each is now documented with file/line evidence:

1. **Filesystem-synchronised target membership** (`PBXFileSystemSynchronizedRootGroup`, `project.pbxproj:213–219`)
   plus nine exception sets (`:141–210`). All five `PBXSourcesBuildPhase` lists are **empty**, so any engine that only
   reads classic source phases builds zero app sources. Membership is reproduceable statically (documented per target)
   but not trivially.
2. **Icon Composer assets** (`AppIcon.icon`, `Assets.xcassets/AppIcon.solidimagestack`) — Xcode 26 formats.
   `xtool.yml:iconPath` accepts PNG only, so an external manifest cannot reproduce the icon.
3. **Two closed-source binary SDKs** (`RevenueCat` via `purchases-ios-spm`, `WishKit`) as `.xcframework` targets, and
   `EmojiText` pinned to the **branch** `fix-ios26` rather than a version.

Plus one upstream configuration hazard that a harness must supply (not a defect): both project configurations
reference a **git-ignored** base xcconfig (`IceCubesApp.xcconfig`, `.gitignore:92`), and the four extension targets
derive `DEVELOPMENT_TEAM` / `BUNDLE_ID_PREFIX` from it — so a pristine clone cannot resolve extension bundle ids.

### Runtime verdict — **NOT EXERCISED**

Phase C (boot `x86sim`, install `.app`, launch, AX tree, cold/warm launch, terminate/relaunch, background/foreground,
persistence) never ran: it depends on a Phase B `.app`. No claim is made about Ice Cubes launch behaviour or about
`x86sim` fidelity for this app.

### Feature verdict — **NOT EXERCISED**

Phase D never ran. 11 feature areas, 60+ concrete probes and their observability are specified in
[`FEATURE-INVENTORY.md`](FEATURE-INVENTORY.md); 12 of them are pre-marked **BLOCKED** for a reason that is independent
of the platform (no Mastodon account, no APNs, no iCloud, no App Store account, no camera hardware):

`write-post`, `favourite/boost`, `follow`, `direct messages`, `personal notifications`, `own profile/bookmarks/metrics`,
`lists & tag management`, `push registration`, `CloudKit sync`, `StoreKit/RevenueCat`, `Home Screen widgets`, `OAuth sign-in`.

### Overall verdict — **NOT QUALIFIED (blocked before execution)**

Ice Cubes is a **promising, high-value candidate**: a modern SwiftUI/Swift 6 app that stresses exactly the areas this
campaign cares about (complex `List`s, async networking + WebSockets, image/video presentation, adaptive navigation,
a very large settings surface, four embedded extensions, a SwiftData store, widgets and App Intents) — and it is
**statically clean** for the platform. It is **not qualified**, because not a single build or runtime fact could be
established. Nothing observed supports a claim of either compatibility or incompatibility.

---

## What was delivered (Phase A, complete)

| Artifact | Purpose |
|---|---|
| [`BUILD-ANALYSIS.md`](BUILD-ANALYSIS.md) | Pinned source/build-system analysis: targets, synchronised membership, settings, entitlements, package graph with all 18 pins, resource surface, and the honest feasibility classification of each build route (A: native Xcode-project engine; B: external manifest; C: blocked) |
| [`FEATURE-INVENTORY.md`](FEATURE-INVENTORY.md) | 11 areas × testable probes, each with the platform capability it exercises, the observation method, and auth requirement |
| [`xtool/Package.swift.template`](xtool/Package.swift.template), [`xtool/xtool.yml.template`](xtool/xtool.yml.template), [`xtool/materialize.sh`](xtool/materialize.sh), [`xtool/README.md`](xtool/README.md) | External `xtool` manifest (Route B), written against the pinned `xtool` schema and **explicitly labelled REDUCED-FIDELITY** with deviations D1–D7 |
| [`.github/workflows/qualify-05-ice-cubes.yml`](../../.github/workflows/qualify-05-ice-cubes.yml) | Full Phase B–E workflow: secret-gated preflight, native + manifest builds, unit tests, runtime probes, `ui-test-actions` session at 1x and 2x. `actionlint 1.7.7` clean |
| [`ci/setup-baseline.sh`](ci/setup-baseline.sh), [`ci/build.sh`](ci/build.sh), [`ci/launch-in-session.sh`](ci/launch-in-session.sh), [`ci/ready-in-session.sh`](ci/ready-in-session.sh) | Pinned baseline provisioning (incl. working around the missing `.deps/x86sim`), timed build strategies, session launch/readiness hooks |
| [`ui-test/ice_cubes_uitest.py`](ui-test/ice_cubes_uitest.py) | Phase C/D/E driver over the documented `ui-test-actions` client: launch/lifecycle/persistence, tab & navigation, list scroll + `performance.observations`, search typing, settings toggles, accessibility labelling audit. Compiles; `--dry-run` verified |
| [`CHECKPOINT.md`](CHECKPOINT.md) | Phase table, exact blocker, secondary harness gap, ordered next actions |
| [`evidence/preflight-2026-12-07.txt`](evidence/preflight-2026-12-07.txt) | Verbatim secret/variable/registry checks |

### Explicit separation of build claims (as required)

* **With existing app configuration**: *not executed*. Route A (the project's own `IceCubesApp.xcodeproj` driven by
  the platform's Xcode-project engine) is assessed as feasible but unverified; it is the only route that can produce
  a faithful `.app` including the four embedded extensions.
* **With an external `xtool` manifest**: *authored, never executed*; by construction it produces a
  **reduced-fidelity** product (different `IceCubesAppIntents` membership, flat PNG icon, copied rather than compiled
  string catalog) and must never be used to assert a defect.
* **Blocked by unsupported build system/requirements**: *none found*.

### Issues filed: none

The issue rubric requires a reliable reproduction, inspected logs, harness errors ruled out, and an identified
responsible component. With no build and no runtime execution, criterion 1 cannot be met; filing anything would be
speculation. No issue was created, and `gh issue list -R p2pKit/fb3cbgcbnf --state all` was empty at report time
(no duplicate risk). The blocker reported here is a **campaign harness precondition**, not a platform defect.

---

## Risks to watch on the first real run

Ranked by how likely they are to change a verdict, with the exact thing to look at:

1. **Synchronised-group membership under Swift Build.** If the build succeeds but the app's timeline code is missing
   from the binary, the engine ignored `PBXFileSystemSynchronizedRootGroup`. Check `build-report.json` and the
   `.app`'s `PlugIns/` (4 `.appex` expected) plus `otool`/`nm` presence of `TimelineViewModel`.
2. **Extension embedding.** Four `.appex` must appear under `PlugIns/` with `NSExtensionPointIdentifier`
   (`com.apple.widgetkit-extension` for widgets). Absence is a platform finding, not an app bug.
3. **Binary xcframework slices** (`RevenueCat`, `WishKit`) under a Linux SwiftPM Darwin destination.
4. **Icon / string-catalog compilation** (`AppIcon.solidimagestack`, 2.2 MB `Localizable.xcstrings`, 741 keys) —
   `actool`/`xcstringstool` coverage, only reachable through Route A.
5. **Metal-over-Vulkan rendering of iOS 26/27 materials** — `scrollEdgeEffectStyle`, `.sidebarAdaptable` tab bars,
   `Theme` backgrounds. First place a visual regression would show.
6. **`URLSessionWebSocketTask` streaming** (`StreamWatcher`) and `AVPlayer` video decode on a CPU-only host.

## Reproduction

```bash
git clone https://github.com/p2pKit/fb3cbgcbnf && cd fb3cbgcbnf
git checkout agent-05-ice-cubes
gh workflow run qualify-05-ice-cubes.yml -R p2pKit/fb3cbgcbnf \
  -f strategy=native -f phases=build,runtime,ui,perf -f fidelity=1x,2x
```

Today that run stops in `preflight` with two `::error::` annotations naming the missing secrets — the intended,
self-documenting failure mode. Once they exist, the same dispatch executes Phases B–E and uploads
`ice-cubes-build-*`, `ice-cubes-runtime-*` and `ice-cubes-sim-diagnostics-*` artifacts.
