# CHECKPOINT — Qualification Agent 10 (Organic Maps)

Updated: 2026-12-07 (UTC). Branch: `agent-10-organic-maps`.
Pinned app revision: `organicmaps/organicmaps@389c466cf6c90d229cf2256b011a822fe6f36cee`.

## Phase status

| Phase | Status | Evidence |
|---|---|---|
| A — source, feature, graphics audit | **COMPLETE** | `FEATURES.md`, `GRAPHICS-AUDIT.md`, `BUILD-ANALYSIS.md`, `evidence/facts.json`, `evidence/build-graph.json`, `evidence/summary.md` |
| B — build qualification | **BLOCKED (empirically confirmed)** | `evidence/phase-b-empirical/`; central runner run `47728515010` |
| C — runtime install/launch/lifecycle | **NOT RUN** | No Organic Maps `.app`; runtime not fetched |
| D — UITA journey | **NOT RUN** | Script ready; requires a built app and a live UITA session |
| E — 1x/2x performance & stability | **NOT RUN** | `uitest/measure_modes.py` refuses to invent metrics |

## Execution path (shared credential blocker resolved)

Secrets are intentionally not stored in `p2pKit/fb3cbgcbnf`. Phase B ran on the authorized central
runner `ios-linux/ios-linux-qualification` (`campaign-14app-runner.yml`, `main`), which provisions the
pinned xtool/x86sim/actool/UITA and decrypted Xcode 27.2 store, unsets secrets, runs
`apps/10-organic-maps/run-qualification.sh`, and uploads `$EVIDENCE_DIR`.

- Final run: **<https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728515010>** (success)
- Artifact: `campaign-10-organic-maps-evidence` (7-day retention)

## Empirical results

| Check | Result |
|---|---|
| Pinned xtool identity | `xtool ios-linux-4af76c880729` |
| SwiftPM control app (xtool + slim SDK) | **PASS** — `ProbeApp.app`, 47 s |
| Organic Maps workspace (`--workspace`) | **FAIL** — `Unknown option '--workspace'`, exit 64 |
| Organic Maps scheme (`--scheme`) | **FAIL** — `Unknown option '--scheme'`, exit 64 |
| Metal compiler in Xcode store / slim SDK / PATH | **ABSENT** (no `metal`, `metallib`, `xcrun`, no `metal-toolchain` command) |
| C++23 + ObjC++ + `ld64.lld` arm64 simulator | **PASS** (Mach-O objects + dylib) |
| CMake `CMAKE_SYSTEM_NAME=iOS` | **PASS** (`libprobe.a`) |
| actool | present (27.0 / 25098) |

The control build isolates the failure to Organic Maps' project format and Metal library, not a
general toolchain breakage.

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

1. Track `ios-linux/xtool` #15/#16; when the pinned component gains workspace builds and a Metal compiler,
   re-run the same script.
2. Set `fetch_ios_runtime=true` and `phase=all`; if an Organic Maps `.app` is produced, the script's
   Phase C–E branch installs, launches, sets the simulated location and collects metrics.
3. Keep Organic Maps as the external acceptance workload for both platform-fork issues.
