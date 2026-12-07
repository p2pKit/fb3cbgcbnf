# Agent 13 — Home Assistant for Apple Platforms · Checkpoint

**Status:** Phase A complete and pushed. Phases B–E prepared in a gated workflow
and **blocked at the campaign-secret prerequisite** — not at the application.
**App revision pinned:** `84edcaad60d8507ff41fc28b2f40649eeccb5d72` (`main`, 2026-12-04)
**Platform baseline:** `xtool 4af76c88…` · `x86sim 0b82626e…` · `metal2vulkan e6a538c6b` · `ui-test-actions eb4aa111…` · Xcode `27.2 / 27B52` · iOS runtime `24B8117` · `ubuntu-24.04`

## Phase ledger

| Phase | State | Evidence / reason |
|---|---|---|
| A — Source & feature inspection | ✅ Complete | `FEATURE-INVENTORY.md`; `EVIDENCE.md`; `scripts/build-audit.py` (static, deterministic); commit pinned and checkout verified clean |
| A — External `xtool.yml` manifest | ✅ Complete, verdict **not expressible** | `manifest/README.md`; toolchain quote `OriginalHostBuildOperation.swift:203-208`; 19 targets / 110 package refs / 8 script phases |
| A — Workflow + UITA script | ✅ Complete | `.github/workflows/qualify-13-home-assistant-ios.yml` (5 jobs, YAML-validated); `uitests/qualify_home_assistant.py` (dry-run + compile-checked); `scripts/ha-isolated-instance.sh` (`bash -n`) |
| B — Debug/Release simulator `.app` | ⛔ Blocked (prerequisite) | Needs `IOS_LINUX_GHCR_TOKEN` + `QUALIFICATION_COMPONENT_AGE_IDENTITY`; both absent at audit time |
| B — arm64 device Release `.ipa`/`.dSYM` | ⛔ Blocked (prerequisite) | same; plus a source-level macOS-only `/usr/libexec/PlistBuddy` phase that runs for `sdk=iphoneos` |
| B — Unit tests | ⛔ Blocked (prerequisite) | same; runtime `24B8117` also required |
| C — Install / launch / lifecycle on `x86sim` | ⚪ Not executable | no `.app` |
| D — Functional UI coverage (onboarding, WebView, WebSocket, sensors, notifications, location, settings, themes) | ⚪ Not executable | no `.app`; journey and isolated-instance scripts are ready |
| E — 1x/2x performance & stability | ⚪ Not measurable | no launchable process |

## Blockers, ordered

1. **Campaign prerequisite (primary):** in `p2pKit/fb3cbgcbnf`, secret
   `QUALIFICATION_COMPONENT_AGE_IDENTITY` and secret `IOS_LINUX_GHCR_TOKEN` are
   absent. `QUALIFICATION_COMPONENT_REGISTRY_REF` is present and correct. Without
   the two secrets neither the pinned private OCI images nor the encrypted Xcode
   27.2 store can be retrieved, so **no build** is possible on the sanctioned path.
2. **Application build-system finding (secondary, source-level):** the Release
   entitlements phase invokes `/usr/libexec/PlistBuddy`
   (`Configuration/Entitlements/activate_special_entitlements.sh:8`), a macOS-only
   path, for `sdk=iphoneos` builds. This is expected to fail the arm64 device leg
   on Linux unless the platform shims it. It does not affect simulator Release,
   where the `ENABLE_*[sdk=iphoneos*]` toggles are empty and the branch is skipped.
3. **Scale risk (not a verdict):** 2 049 app Swift files + 35 packages (Firebase
   binaries, WebRTC, SwiftSyntax) on a 4 vCPU / 16 GB runner, with Release
   whole-module optimisation and LTO as configured. Build and test jobs are given
   the GitHub maximum 360 minutes and run in parallel.

## Owned artifacts (branch `agent-13-home-assistant-ios`)

- `apps/13-home-assistant-ios/REPORT.md`
- `apps/13-home-assistant-ios/FEATURE-INVENTORY.md`
- `apps/13-home-assistant-ios/EVIDENCE.md`
- `apps/13-home-assistant-ios/CHECKPOINT.md`
- `apps/13-home-assistant-ios/manifest/README.md`
- `apps/13-home-assistant-ios/manifest/toolchain-smoke/**`
- `apps/13-home-assistant-ios/scripts/build-audit.py`
- `apps/13-home-assistant-ios/scripts/ha-isolated-instance.sh`
- `apps/13-home-assistant-ios/scripts/ha-assert.py`
- `apps/13-home-assistant-ios/uitests/qualify_home_assistant.py`
- `.github/workflows/qualify-13-home-assistant-ios.yml`

No file outside those paths was touched; the application checkout is unmodified.

## Next action when the secrets exist

Run `Qualify 13 — Home Assistant for Apple Platforms` on branch
`agent-13-home-assistant-ios`. The `prerequisites` job flips to `ready=true`
automatically; the build, unit-test, and runtime jobs then execute unchanged.
Publish the run URL and the artifacts into `REPORT.md`, replacing the
"not run" rows with measured results.

## Issues filed

None. Nothing was executed, so no platform defect can satisfy the six-criteria
rubric yet.
