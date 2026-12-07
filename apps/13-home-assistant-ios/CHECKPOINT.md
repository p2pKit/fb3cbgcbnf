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
| B — Debug simulator `.app` | 🔴 **Failed (reproduced)** | `error: Unable to find sdk 'watchos'`; store has no WatchOS platform; App embeds `WatchApp` |
| B — Release simulator `.app` | ⚪ Not reached | downstream of the same scheme |
| B — arm64 device `.ipa`/`.dSYM` | 🔴 Failed (same cause) | `build-device-release` exit 65, watchOS graph |
| B — Unit tests | ⚪ Not reached | `Tests-Unit` builds `App`; same blocker |
| C — Install / launch / lifecycle | ⚪ Not executable | no `.app` |
| D — Features (onboarding, WebView, WebSocket, sensors, notifications, location, themes) | ⚪ Not executable | no `.app`; harness committed |
| E — 1x/2x performance | ⚪ Not measurable | no launchable process |

## Confirmed blockers (both reproduced)

1. **Pinned Xcode store lacks watchOS.** Store and installed bundle both list only
   `MacOSX.platform`, `iPhoneOS.platform`, `iPhoneSimulator.platform`. The `App`
   target unconditionally embeds `WatchApp` (`project.pbxproj:579-587`, `:761`), so
   `App-Debug` cannot construct its graph. Baseline scope: slim SDK is iOS-only →
   **capability boundary, not a defect**.
2. **`Run SwiftGen` needs a macOS host.** With the watch-free `Shared-iOS` scheme
   the 61-target graph and SPM compilation proceed, then SwiftGen (built by
   `Tools/build_tool` for `x86_64-unknown-linux-gnu`) fails on `import AppKit`
   (`BuildTools/Package.swift:7` declares macOS only). App-side build tooling →
   **not a platform defect**.

## Runs

Authoritative run: https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730903292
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

- [#1](https://github.com/p2pKit/fb3cbgcbnf/issues/1) — `x86sim` `xcodebuild` accepts
  `-target` but ignores it, falling back to a nonexistent scheme and exiting 65
  with no diagnostic. Low severity; discovered while trying a watch-free build.
  The two blockers themselves are not platform defects (see `REPORT.md` §7).

## Next action if the campaign continues

A store that includes `WatchOS.platform`, plus a macOS host for `Run SwiftGen`
(or upstream committed codegen with the phase removed), would allow the same
`run-qualification.sh` to proceed to runtime and feature phases unchanged.
