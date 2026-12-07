# Checkpoint — Agent 05 (Ice Cubes)

Last updated: 2026-12-07 (Phase A complete; Phases B–E blocked on a harness prerequisite)

| Phase | State | Evidence / blocker |
|---|---|---|
| A — source & feature inspection | **COMPLETE** | `BUILD-ANALYSIS.md`, `FEATURE-INVENTORY.md`, pinned SHA verified, licence verified, package graph enumerated, manifest + workflow + UITA script authored |
| A — external `xtool` manifest | **COMPLETE (experimental)** | `xtool/Package.swift.template`, `xtool/xtool.yml.template`, `xtool/materialize.sh`; statically validated against `xtool@4af76c88` schema, **never executed** |
| A — GitHub Actions workflow | **COMPLETE** | `.github/workflows/qualify-05-ice-cubes.yml`; `actionlint 1.7.7` clean |
| A — UITA test script | **COMPLETE** | `ui-test/ice_cubes_uitest.py`; compiles, `--dry-run` verified |
| B — build qualification | **BLOCKED** | repository secrets missing (see below) |
| C — simulator install & launch | **BLOCKED** | same |
| D — functional UI testing | **BLOCKED** | same; script ready |
| E — performance & stability | **BLOCKED** | same |

## The exact blocking prerequisite

`gh secret list -R p2pKit/fb3cbgcbnf` returns **zero** rows, and
`gh api repos/p2pKit/fb3cbgcbnf/actions/secrets --jq .total_count` returns **0** while the authenticated
account holds `admin` on the repository — so the empty result is authoritative, not a permissions artefact.
Recorded verbatim in `evidence/preflight-2026-12-07.txt`, and reproduced by the workflow's own preflight on a
free `ubuntu-24.04` runner: [run 47726551202](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726551202)
(6 s, two `::error::` annotations, build/runtime jobs skipped by design).

Two repository secrets must be provisioned in `p2pKit/fb3cbgcbnf` before any build or runtime phase can run:

| Secret | Purpose in the pinned baseline |
|---|---|
| `IOS_LINUX_GHCR_TOKEN` | GitHub token with `read:packages` on org `ios-linux`; required by `shared/provision-baseline.sh` to `oras pull` `ghcr.io/ios-linux/qualification-xtool-ci@sha256:e9eaeab0…` and `ghcr.io/ios-linux/qualification-x86sim-ci@sha256:2cd682e3…` |
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` | age identity that decrypts `ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`, the only source of the Xcode 27.2 / 27B52 SDK that `xtool sdk install` and `xcodebuild` need |

The repository **variable** `QUALIFICATION_COMPONENT_REGISTRY_REF` *is* provisioned
(`ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`, set 2026-12-07T00:15:10Z).

Nothing else is missing from the app side: the repository is public, AGPL-3.0, cloneable anonymously, with no LFS,
submodules, private registries or secrets of its own.

## Secondary harness gap found while preparing the workflow

`shared/provision-baseline.sh` calls `$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh` and
`$GITHUB_WORKSPACE/.deps/x86sim/tools/dev/actool`, but **`.deps/` does not exist in `p2pKit/fb3cbgcbnf`** (14 tracked
files total; `git ls-tree -r origin/main | wc -l` → 14). So even with both secrets present, the shared provisioner
would fail at `bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" install …`.

Workaround implemented in *this agent's own* script (no shared file touched):
`apps/05-ice-cubes/ci/setup-baseline.sh` materialises `.deps/x86sim` from the pinned public revision
`ios-linux/x86sim@0b82626e615b3f3547b6d52e8d2c9a41e78e8391` before invoking the shared provisioner.
This is runner-local only (never committed) and is idempotent.

## What a future run will do, in order

1. `workflow_dispatch` (or a push to `agent-05-ice-cubes`) → `preflight` passes once the two secrets exist.
2. `build` — `ci/setup-baseline.sh --mode sdk`, then
   `ci/build.sh native-sim`, `native-device`, optionally `manifest`, plus `tests`.
   Artifacts: `IceCubes-Debug-simulator.app.zip`, `IceCubes-Release-simulator.app.zip`,
   `IceCubes-Release-unsigned.ipa`, `dSYMs-Release.zip`, `build-report.json` (per-step seconds).
3. `runtime` — `ci/setup-baseline.sh --mode sim`; direct Phase C probes (install / cold / warm / relaunch with
   `x86sim snapshot --json`); then a `ui-test-actions` session drives Phase D/E through
   `ui-test/ice_cubes_uitest.py` at 1x and 2x.

## Next actions (in priority order)

1. **Campaign lead**: provision `IOS_LINUX_GHCR_TOKEN` and `QUALIFICATION_COMPONENT_AGE_IDENTITY`; optional but
   recommended — vendor `.deps/x86sim` at the pinned revision so `shared/provision-baseline.sh` works for all 14
   agents.
2. Re-dispatch this workflow; it will fill in Phase B numbers automatically.
3. On first real build, confirm the two assumptions flagged as unverified in `BUILD-ANALYSIS.md`:
   (a) Swift Build via `x86sim` handles the four embedded `.appex` targets and the
   `PBXFileSystemSynchronizedRootGroup` membership; (b) `RevenueCat`/`WishKit` xcframework slices resolve.
4. Only after a faithful (Route A) build exists may Phase D/E results be used to assert anything about Ice Cubes or
   the platform.
