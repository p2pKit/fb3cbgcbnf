# Agent 06 — NetNewsWire · Checkpoint

**Status:** Phase A complete. **Stopped at Phase B** — confirmed `x86sim ibtool` defect ([ios-linux/xtool#48](https://github.com/ios-linux/xtool/issues/48)). Phase B was executed on the authorized central runner with full platform credentials.
**App revision pinned:** `70d7fd2ff0be060d0dee5cc2a1caade89ada8827` (`main`, MIT, public).
**Central branch:** `agent-06-netnewswire`.

## Phase ledger

| Phase | State | Evidence / reason |
|---|---|---|
| A — Source & feature inspection | ✅ complete | `SOURCE.md`, `FEATURES.md`; commit pinned; 790 Swift files / 19 local packages / 8 targets inspected |
| A — External `xtool.yml` manifest | ✅ authored, ⚪ unexecuted | `xtool.yml`, `xtool-device.yml`, `probe/`, `scripts/build-modules.sh`; 163 host sources, 21 prebuilt frameworks |
| A — Workflow | ✅ authored | `.github/workflows/qualify-06-netnewswire.yml` (preflight → static → build → simulator 1x/2x → summary) |
| A — Fixtures / UITA script | ✅ authored | loopback RSS/Atom/HTML origin, OPML fixture, `uitests/run_uitests.py`, host sampler |
| A — Static validation | ✅ passed locally | YAML parse, 163-source count, 21 frameworks, Python compile, `bash -n`, fixture marker |
| B — Simulator Debug/Release `.app` | ⛔ blocked | Executed: modules compiled, host compiled and linked; `x86sim tool ibtool` rejects `Main.storyboard` (`unroutable outlet`). Issue #48 |
| B — ARM64 device `.ipa` / `.dSYM` | ⛔ blocked | Same storyboard compiler is used for the device bundle |
| B — Module unit tests | ⛔ blocked | xtool v2 does not emit XCTest bundles for `x86sim`; compile-only attempt documented |
| C — Install / launch / lifecycle | ⚪ not executed | no `.app` could be produced |
| D — Functional UI coverage | ⚪ not executed | no runnable artifact |
| E — Performance & stability 1x/2x | ⚪ not measured | no runnable artifact |

## Exact blocker

- **Component:** `x86sim tool ibtool` (pinned `0b82626e…` and newer CI image `cb6ccf74…`).
- **Input:** `iOS/Base.lproj/Main.storyboard`, cell outlet `kkW-Bz-xKK` → constraint `WjF-Bc-GuF` nested in `IconView`.
- **Error:** `error: ibtool: unroutable outlet … (Main.storyboard)`.
- **Filed:** [ios-linux/xtool#48](https://github.com/ios-linux/xtool/issues/48).
- **Runs:** [47770186408](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47770186408), [47768863483](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47768863483), [47765769785](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47765769785).

No credential prerequisite remains; the campaign credentials were used by the centralized runner and unset before the agent script.

## Artifacts produced (branch `agent-06-netnewswire`)

- `apps/06-netnewswire/REPORT.md`
- `apps/06-netnewswire/CHECKPOINT.md`
- `apps/06-netnewswire/SOURCE.md`
- `apps/06-netnewswire/FEATURES.md`
- `apps/06-netnewswire/EVIDENCE.md`
- `apps/06-netnewswire/xtool.yml`, `xtool-device.yml`, `sources-ios.txt`
- `apps/06-netnewswire/probe/` (SwiftPM probe + Zip shim)
- `apps/06-netnewswire/scripts/` (manifest generator, source prep, module staging, app build, simulator suite, process sampler)
- `apps/06-netnewswire/fixtures/` (RSS/Atom/HTML server, OPML)
- `apps/06-netnewswire/uitests/run_uitests.py`
- `.github/workflows/qualify-06-netnewswire.yml`

## Next action when credentials exist

Push to `agent-06-netnewswire` and let the workflow run, or dispatch it manually. The first run will be the first empirical test of the external manifest. Expected failure points are listed in `SOURCE.md` §8; each will be classified as an application/toolchain boundary or a platform defect using the `BASELINE.md` rubric before any issue is filed.
