# CHECKPOINT — Qualification Agent 10 (Organic Maps)

Updated: 2026-12-07 (UTC). Branch: `agent-10-organic-maps`.
Pinned app revision: `organicmaps/organicmaps@389c466cf6c90d229cf2256b011a822fe6f36cee`.

## Phase status

| Phase | Status | Evidence |
|---|---|---|
| A — source, feature, graphics audit | **COMPLETE** | `FEATURES.md`, `GRAPHICS-AUDIT.md`, `BUILD-ANALYSIS.md`, `evidence/facts.json`, `evidence/build-graph.json`, `evidence/summary.md` |
| B — build qualification | **PASS** | `** BUILD SUCCEEDED **`; run `48200750985` |
| C — runtime install/launch/lifecycle | **PASS** | install ok, launch ok, 542 MB / 351 MB, foreground |
| D — map/gestures/location | **PASS** | 1x map Scale 13/FPS 11 → gestures Scale 2/FPS 9; 2x FPS 19 |
| E — 1x/2x metrics | **PARTIAL** | screenshot/state evidence; no formal FPS benchmark |
| Search / routing / download | **NOT EXERCISED** | outside this run |

## Execution path (shared credential blocker resolved)

Secrets are intentionally not stored in `p2pKit/fb3cbgcbnf`. Phase B ran on the authorized central
runner `ios-linux/ios-linux-qualification` (`campaign-14app-runner.yml`, `main`), which provisions the
pinned xtool/x86sim/actool/UITA and decrypted Xcode 27.2 store, unsets secrets, runs
`apps/10-organic-maps/run-qualification.sh`, and uploads `$EVIDENCE_DIR`.

- Runtime-success run: **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48200750985>**
- First build-success run: **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48119879560>**
- Earlier build-only run: **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/48009431415>**
- Metal/PR #104 run: **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/47964655915>**
- Earlier OOM drops: `47990635296`, `47999543411` (bounded concurrency applied afterwards)
- Latest attempt `48023936996` aborted in runner provisioning (pin/guard mismatch; fixed upstream).
- Run `48024627256` (PR #116): color fixed; stopped at `<datePicker>`/`<locale>`.
- Run `48039038106` (PR #117): `<datePicker>` fixed; stopped at constraint `customClass`.
- Run `48053356224` (PR #118): constraint fixed; SVG `dp`/viewport gap.
- Run `48067725074` (PR #120): runner actool build failed (fixed by PR #121).
- Run `48083083562` (main@0268898, PR #121, build-only): actool/SVG pass; build stops with 20
  missing Swift asset symbols (`ic20PxRoutePlanning*`).
- Artifact: `campaign-10-organic-maps-evidence` (7-day retention)

## Empirical results

| Check | Result |
|---|---|
| Pinned xtool identity | `xtool ios-linux-4af76c880729` |
| SwiftPM control app (xtool + slim SDK) | **PASS** — `ProbeApp.app`, 47 s |
| `x86sim dev setup swiftbuild` | **PASS** — Swift Build 6.4.0, `xcodebuild` 27.0, SDK 27.2 |
| `xcodebuild -workspace … OMaps` Debug | **All 43 projects + 13 `.air` compiled; BLOCKED at ibtool `DirectionView.xib`** |
| `shaders_metal.metallib` | **PRODUCED** (`MetalLink`) |
| Metal toolchain probe | **PASS** (`MTLB`, 9 656 bytes) |
| C++23 + ObjC++ + `ld64.lld` arm64 simulator | **PASS** |
| CMake `CMAKE_SYSTEM_NAME=iOS` | **PASS** (`libprobe.a`) |
| Runtime device boot | **PASS** (`x86sim start om10`) |

Metal is verified; the remaining build blocker is the XIB resource compiler.

## Platform capability issues filed (non-runtime-bug tracking)

- <https://github.com/ios-linux/xtool/issues/16> — Xcode workspace / multi-target native project build support.
- <https://github.com/ios-linux/xtool/issues/15> — Metal shader compilation / toolchain provisioning on Linux.

No `p2pKit/fb3cbgcbnf` platform defect was filed; the 6-criterion rubric is not met (capability gap,
not a reproduced platform bug).

## Workflow artifacts

- `run-qualification.sh` — the empirical script executed by the central runner.
- `.github/workflows/qualify-10-organic-maps.yml` — Phase A static audit plus gated build/runtime
  phases for branch-local runs.

## Next actions (in order)

1. Track `ios-linux/xtool` #15 (Metal); #16 is narrowed to the `xtool dev build` CLI gap, since
   `x86sim`'s `xcodebuild` builds the workspace.
2. Set `fetch_ios_runtime=true` and `phase=all`; if an Organic Maps `.app` is produced, the script's
   Phase C–E branch installs, launches, sets the simulated location and collects metrics.
3. Keep Organic Maps as the external acceptance workload for both platform-fork issues.
