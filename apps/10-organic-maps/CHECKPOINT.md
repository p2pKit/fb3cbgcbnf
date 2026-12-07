# CHECKPOINT — Qualification Agent 10 (Organic Maps)

Updated: 2026-12-07 (UTC). Branch: `agent-10-organic-maps`.
Pinned app revision: `organicmaps/organicmaps@389c466cf6c90d229cf2256b011a822fe6f36cee`.

## Phase status

| Phase | Status | Evidence |
|---|---|---|
| A — source, feature, graphics audit | **COMPLETE** | `FEATURES.md`, `GRAPHICS-AUDIT.md`, `BUILD-ANALYSIS.md`, `evidence/facts.json`, `evidence/build-graph.json`, `evidence/summary.md` |
| B — build qualification | **BLOCKED** | Repository secrets absent (verified twice); independent platform blockers catalogued in `BUILD-ANALYSIS.md` / `GRAPHICS-AUDIT.md` |
| C — runtime install/launch/lifecycle | **NOT RUN** | No `.app`; job is written and gated on a real artifact |
| D — UITA journey | **NOT RUN** | Script + workflow step ready; requires a built app and a live UITA session |
| E — 1x/2x performance & stability | **NOT RUN** | `uitest/measure_modes.py` refuses to invent metrics |

## Exact blocking prerequisite (re-checked at the end of the run)

`gh secret list -R p2pKit/fb3cbgcbnf` → **empty**; `gh api repos/p2pKit/fb3cbgcbnf/actions/secrets` →
`{"total_count":0}`. Only the variable `QUALIFICATION_COMPONENT_REGISTRY_REF` exists.

| Name | Kind | Required for |
|---|---|---|
| `IOS_LINUX_GHCR_TOKEN` | secret (token with `read:packages` on org `ios-linux`) | `oras` pulls of `ghcr.io/ios-linux/qualification-xtool-ci`, `…-x86sim-ci`, `…qualification-xcode-27.2-27b52-arm64` |
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` | secret (age identity) | decrypting the Xcode 27.2 store in `shared/setup/receive-xcode-registry.sh` |

Anonymous registry probe from this host returned **HTTP 403** for the xtool image digest, confirming the
packages are private and the token is genuinely required.

## Platform capabilities that block even with secrets

1. **No Metal shader compiler.** The app emits `shaders_metal.metallib` from a
   `com.apple.product-type.metal-library` target and loads it with `newLibraryWithFile:`. The pinned
   xtool has no Metal front end; `xtool sdk install --slim` excludes `XcodeDefault.xctoolchain/usr/bin`
   where `metal`/`metallib` live. Upstream CI downloads `MetalToolchain` explicitly.
2. **No Xcode-project build.** 43 projects / 72 targets / 1 088 app source entries / 30 static libs.
   Pinned xtool only builds SwiftPM packages (`xtool dev build`); there is no `Package.swift`, and an
   external SwiftPM wrapper cannot express the mixed ObjC++/Swift app or the Metal product.

## Workflow artifact

Actions run `47725885977` (branch push, `fe84ea5`): Phase A **success**,
Phase B **success (records the missing secrets)**, Phases C–E **skipped** —
<https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47725885977>.

`.github/workflows/qualify-10-organic-maps.yml`:
- `static-audit` runs on every push to the branch and needs no secrets (it produces the Phase A
  evidence in Actions).
- `build-qualification` checks secret presence, provisions the pinned baseline only when present, and
  classifies the build as BLOCKED with exit code 78 after probing the Metal/project-build intake.
- `runtime-qualification` is gated on `app_built == 'true'`; it boots 1x/2x x86sim devices, installs
  and lifecycle-tests the app, sets a simulated location, runs the UITA journey when a session is
  supplied, and records metrics.

## Platform capability issues filed

- <https://github.com/xtool-org/xtool/issues/495> — Xcode workspace / multi-target native project build support.
- <https://github.com/xtool-org/xtool/issues/494> — Metal shader compilation / toolchain provisioning on Linux.

These are capability-gap requests, not confirmed runtime defects; no application code is modified.

## Next actions (in order)

1. Provision the two repository secrets above.
2. Re-run the workflow; Phase B will then produce the empirical Metal/project-build probe and a
   definitive blocked-or-buildable classification.
3. If a future pinned baseline adds a Metal compiler and Xcode-project build intake, remove the
   `exit 78` classification and let the build proceed to Phases C–E unchanged.
