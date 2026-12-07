# Agent 06 — NetNewsWire · Checkpoint

**Status:** Phase A complete. **Stopped at Phase B** — pinned platform credentials are not provisioned in `p2pKit/fb3cbgcbnf`.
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
| B — Simulator Debug/Release `.app` | ⛔ blocked | `QUALIFICATION_COMPONENT_AGE_IDENTITY` + `IOS_LINUX_GHCR_TOKEN` absent; an unauthenticated pull of the pinned xtool image returns HTTP 401 |
| B — ARM64 device `.ipa` / `.dSYM` | ⛔ blocked | same credential block |
| B — Module unit tests | ⛔ blocked | same credential block; independently, xtool v2 does not emit XCTest bundles for `x86sim` |
| C — Install / launch / lifecycle | ⚪ not executed | no `.app` could be produced |
| D — Functional UI coverage | ⚪ not executed | no runnable artifact |
| E — Performance & stability 1x/2x | ⚪ not measured | no runnable artifact |

## Exact prerequisites still missing in `p2pKit/fb3cbgcbnf`

- Secret **`QUALIFICATION_COMPONENT_AGE_IDENTITY`** — absent.
- Secret **`IOS_LINUX_GHCR_TOKEN`** — absent (needs `read:packages` on the `ios-linux` org).
- Variable `QUALIFICATION_COMPONENT_REGISTRY_REF` — present and correct (`ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`).

`.github/workflows/qualify-06-netnewswire.yml` checks exactly these values in its `preflight` job and records them in the `nnw-preflight` artifact. The build and simulator jobs are gated on `needs.preflight.outputs.ready == 'true'`; they did not run.

Provisioning the two secrets is sufficient to make the workflow attempt Phase B. It is **not** evidence that the authored manifest will succeed — that must be measured.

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
