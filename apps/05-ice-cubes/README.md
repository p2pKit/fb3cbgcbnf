# Agent 05 — Ice Cubes

Independent, strictly read-only compatibility qualification of **Ice Cubes**
(`Dimillian/IceCubesApp`) against the pinned `xtool` / `x86sim` / `metal2vulkan` / `ui-test-actions`
baseline. Application pinned at commit `98098b9c4b5928f89f338203193c2bf40ab7f38c`, AGPL-3.0.

**Status: Phase A complete; Phases B–E blocked on unprovisioned repository secrets.** See
[`REPORT.md`](REPORT.md) for the verdicts and [`CHECKPOINT.md`](CHECKPOINT.md) for the exact
prerequisite.

| Path | What it is |
|---|---|
| [`REPORT.md`](REPORT.md) | Final report: build / runtime / feature verdicts + overall verdict |
| [`CHECKPOINT.md`](CHECKPOINT.md) | Phase status, blocker, secondary harness gap, next actions |
| [`BUILD-ANALYSIS.md`](BUILD-ANALYSIS.md) | Static build-system analysis and build-route feasibility |
| [`FEATURE-INVENTORY.md`](FEATURE-INVENTORY.md) | Testable feature inventory with platform capability mapping |
| `xtool/` | Experimental external `xtool` manifest (REDUCED-FIDELITY, never executed) |
| `ci/` | Baseline provisioning, build strategies, UI-session hooks |
| `ui-test/` | Phase C/D/E driver for `ui-test-actions` |
| `evidence/` | Verbatim preflight checks (no secrets included) |

Workflow: [`.github/workflows/qualify-05-ice-cubes.yml`](../../.github/workflows/qualify-05-ice-cubes.yml).

Nothing in this directory modifies the application. The app is cloned at its pinned commit inside
the workflow, and never has its sources edited.
