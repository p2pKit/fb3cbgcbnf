# Agent 13 — Home Assistant for Apple Platforms · Checkpoint

**Status:** Phase A complete. Phase B **executed on the authorized central runner and
failed at build** with two reproduced, non-platform blockers. Phases C–E not
executable (no `.app`).
**App revision pinned:** `84edcaad60d8507ff41fc28b2f40649eeccb5d72` (`main`, 2026-12-04)
**Platform baseline:** `xtool 4af76c88…` · `x86sim 0b82626e…` · `metal2vulkan e6a538c6b` · `ui-test-actions eb4aa111…` · Xcode `27.2 / 27B52` store · iOS runtime `24B8117` · `ubuntu-24.04`

## Phase ledger

| Phase | State | Evidence / reason |
|---|---|---|
| A — Source & feature inspection | ✅ Complete | `FEATURE-INVENTORY.md`; `EVIDENCE.md`; deterministic `scripts/build-audit.py`; three green CI audit runs |
| A — External `xtool.yml` manifest | ✅ Complete, verdict **not expressible** | `manifest/README.md`; `xtool` v2 requires explicit `host.sources` for one executable |
| A — Workflow + UITA script | ✅ Complete | `run-qualification.sh`, `uitests/qualify_home_assistant.py`, isolated-HA + assertion scripts |
| B — Debug simulator `.app` | 🔴 **Failed (current platform blocker)** | watchOS pruning now works; build stops in `actool --print-asset-tag-combinations` (`--compile is required`) — issue #4 |
| B — Release simulator `.app` | ⚪ Not reached | downstream of the same scheme |
| B — arm64 device `.ipa`/`.dSYM` | 🔴 Failed (same cause) | `build-device-release` exit 65, watchOS graph |
| B — Unit tests | ⚪ Not reached | `Tests-Unit` builds `App`; same blocker |
| C — Install / launch / lifecycle | ⚪ Not executable | no `.app` |
| D — Features (onboarding, WebView, WebSocket, sensors, notifications, location, themes) | ⚪ Not executable | no `.app`; harness committed |
| E — 1x/2x performance | ⚪ Not measurable | no launchable process |

## Blocker status

1. ✅ **Resolved by platform:** watchOS companion pruning in `x86sim ab4f73675`
   removes the `WatchApp`/watch widget targets and `Embed Watch Content` when no
   WatchOS SDK is present (verified in run 47887505955, no app edits).
2. 🔴 **Current platform defect:** `actool --print-asset-tag-combinations` runs the
   cached SweetPad tool under `env -i` and fails with `--compile is required`;
   the `#55` override did not replace that cache entry. Filed as
   [#4](https://github.com/p2pKit/fb3cbgcbnf/issues/4).
3. 🟠 **Latent, app-side:** `Run SwiftGen` builds SwiftGen for the Linux host and
   imports AppKit (`BuildTools/Package.swift:7`). Reached via `Shared-iOS`; will
   block `App` once `actool` is fixed.

## Runs

Authoritative runs: https://github.com/ios-linux/ios-linux-qualification/actions/runs/47887505955 (current toolchain) · https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730903292 (partial schemes)
Full list and sanitized excerpts: `evidence/2026-12-07/RUNS.md`.

## Owned artifacts (branch `agent-13-home-assistant-ios`)

- `apps/13-home-assistant-ios/REPORT.md`, `FEATURE-INVENTORY.md`, `EVIDENCE.md`, `CHECKPOINT.md`
- `apps/13-home-assistant-ios/run-qualification.sh`
- `apps/13-home-assistant-ios/uitests/qualify_home_assistant.py`
- `apps/13-home-assistant-ios/scripts/{build-audit.py,ha-isolated-instance.sh,ha-assert.py,summarize-build.py}`
- `apps/13-home-assistant-ios/manifest/{README.md,toolchain-smoke/}`
- `apps/13-home-assistant-ios/evidence/2026-12-07/`
- `.github/workflows/qualify-13-home-assistant-ios.yml`
- Manifest/script files only; the application checkout remained unmodified.

## Issues filed

- [#4](https://github.com/p2pKit/fb3cbgcbnf/issues/4) — `actool` asset-tag discovery
  fails (`--compile is required`); current build blocker.
- [#1](https://github.com/p2pKit/fb3cbgcbnf/issues/1) — `x86sim` `xcodebuild` ignores
  `-target`; low severity, workaround via schemes.

## Next action if the campaign continues

A store that includes `WatchOS.platform`, plus a macOS host for `Run SwiftGen`
(or upstream committed codegen with the phase removed), would allow the same
`run-qualification.sh` to proceed to runtime and feature phases unchanged.
