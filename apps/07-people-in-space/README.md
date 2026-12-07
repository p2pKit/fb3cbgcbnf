# apps/07-people-in-space

Read-only compatibility qualification of **PeopleInSpace** (`joreilly/PeopleInSpace`,
Apache-2.0) on the pinned Linux Apple baseline from [`../../BASELINE.md`](../../BASELINE.md).

Pinned application revision: `2db46a039837989b3a9337a56bab832318c05fa4`.

## Contents

| Path | Purpose |
|---|---|
| `REPORT.md` | Final verdicts: build, runtime, feature, overall |
| `run-qualification.sh` | Phase B–E entry point for the central authorized runner |
| `evidence/` | Sanitized receipts quoted in the report |
| `CHECKPOINT.md` | Phase-by-phase state and the exact secret prerequisite |
| `FEATURE_INVENTORY.md` | What the pinned iOS client actually contains (with source paths) |
| `PROVENANCE.json` | Machine-readable pins, digests and the list of harness files |
| `xtool.yml` | External Option A manifest (authored, executed only when the gates open) |
| `scripts/verify-source-pin.sh` | Fails the run if the app tree is not the exact pinned commit |
| `scripts/validate_manifest.py` | Checks the manifest against the pinned tree's own Xcode/Gradle facts |
| `scripts/prepare-swift-export.sh` | Runs `:ios-export:embedSwiftExportForXcode` with a synthesised Xcode environment and stages the Swift modules + static archive |
| `scripts/uita-session.sh` | Starts/stops the pinned `ui-test-actions` session around the client steps |
| `scripts/summarize.py` | Aggregates sanitized receipts into one summary |
| `uita/people_in_space_suite.py` | The Phase D journey suite (list, detail, ISS/map, tabs, lifecycle, persistence, offline) |
| `../../.github/workflows/qualify-07-people-in-space.yml` | The workflow that runs all of it on `ubuntu-24.04` |

## How to run

Phase B–E run in the authorized central runner (all platform credentials live there):

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-07-people-in-space -f app_slug=07-people-in-space \
  -f script_relpath=apps/07-people-in-space/run-qualification.sh \
  -f phase=build -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=false -f extract_macos_sdk=false
```

The in-repo workflow `.github/workflows/qualify-07-people-in-space.yml` is the secret-free
evidence lane (pin/license/manifest validation, Kotlin/Native host probe, shared JVM tests);
its secret-gated jobs mirror the central runner and stay skipped while secrets are absent.

## What is deliberately not done

- No application source, Gradle script, dependency, or Xcode project is patched.
- No fake framework is manufactured to satisfy `xtool`'s Gradle framework producer: at this
  revision the app has no Objective-C framework to stage, and Swift Export output is passed
  through `host.extraSwiftFlags` / `host.extraLinkerFlags` instead.
- No verdict is claimed for a phase that did not execute.
