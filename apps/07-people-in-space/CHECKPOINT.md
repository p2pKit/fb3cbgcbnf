# PeopleInSpace qualification — checkpoint

Status: **Phase A complete. Phase B executed and BLOCKED. Phases C–E not executable
(no application bundle).** See [`REPORT.md`](./REPORT.md) for verdicts.

## Phase status

| Phase | State | Evidence |
|---|---|---|
| A — source & feature inspection | **complete** | `FEATURE_INVENTORY.md`, `PROVENANCE.json`, `xtool.yml`, workflow, UI suite |
| B — build qualification | **executed → blocked** | central runner runs `47727389184`, `47728529671`, `47729481141`, `47730517984` (final script); in-repo runs `47726265286`, `47726734052` |
| C — simulator install & launch | **not executable** | no `.app` was produced |
| D — functional UI testing | **not executable on iOS** | suite authored + schema-validated; shared layer verified on JVM (13/13 tests) |
| E — performance & stability | **not executable** | no `.app` |

## Execution path (updated baseline)

Credentials now live centrally, so Phase B–E no longer depend on secrets in
`p2pKit/fb3cbgcbnf`. All builds run through
`ios-linux/ios-linux-qualification/.github/workflows/campaign-14app-runner.yml`, which
provisions pinned `xtool`/`x86sim`/`actool`/`ui-test-actions`, decrypts and installs the
Xcode 27.2 (`27B52`) slim SDK, exports `SDKROOT_SIM` / `SDKROOT_IOS` /
`KOTLIN_LINUX_APPLE` / `UITA_DIR`, unsets every secret, then runs
[`run-qualification.sh`](./run-qualification.sh) and uploads `$EVIDENCE_DIR`.

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-07-people-in-space \
  -f app_slug=07-people-in-space \
  -f script_relpath=apps/07-people-in-space/run-qualification.sh \
  -f phase=build -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=false -f extract_macos_sdk=false
```

The in-repo workflow `qualify-07-people-in-space.yml` remains as the secret-free evidence
lane (pin/license/manifest validation, Kotlin/Native host-capability probe, shared JVM
tests). Its build/runtime lanes are now opt-in (`run_in_repo_build_lanes`) and off by
default, because the central runner is the sanctioned path and a push would otherwise
duplicate a full build attempt.

## Progress against the blockers

| # | Blocker | State |
|---|---|---|
| 1 | App-side: `common/src/iOSMain` invisible to Kotlin's `iosMain` source set on case-sensitive filesystems | **Open (app-side).** The pinned integration now maps it externally (`XTOOL_CASE_INSENSITIVE_SOURCESETS=1` + `repos.init.gradle`), so builds proceed without touching the app; the shipped configuration is still Linux-hostile. |
| 2 | Platform: Apple binary linking disabled on Linux for Kotlin 2.5.0-Beta2 | **Resolved** in `integrations/kotlin-linux-apple` at `553eb29`. `:common:compileKotlinIosSimulatorArm64` and `:ios-export:linkSwiftExportBinaryDebugStaticIosSimulatorArm64` both execute and succeed, producing `libSwiftExportBinary.a`. |
| 3 | Platform: Swift Export **packaging** on Linux | **Open.** `embedSwiftExportForXcode` fails on `copyDebugSPMIntermediates` (missing `MergedLibraries/iosSimulator/Debug/libShared.a`; the merge task is never scheduled), and no step assembles the generated Swift modules the host imports. Tracked as [`ios-linux/xtool#41`](https://github.com/ios-linux/xtool/issues/41). |

Current build stage: **blocked at Swift Export packaging**, i.e. after a successful Kotlin/Native link. No `.app` exists, so Phases C–E remain unexecuted.

## Run-loop status at hand-off

The central runner was updated on `main` to new pins and is currently **broken for every
agent**: `campaign-14app-runner.yml` checks out `ios-linux/x86sim@12880656cd4b5bc8230799cce42dc274f45fc8b8`,
which does not exist in that repository (`refs/heads/main` = `9ec340b`), so the job dies at
step 5 with `upload-pack: not our ref 12880656c…` before any script runs. Run
`47762826201` (06:19 UTC) is the evidence. Further dispatches are paused until that pin is
corrected; the harness itself needs no change.

## What Phase A verified mechanically

```
validate_manifest.py   -> {"manifest": "xtool.yml", "sources": 6, "validated": true}
verify-source-pin.sh   -> source_pin=2db46a0… verified=1
actionlint             -> exit 0
bash -n scripts/*.sh   -> clean
uita suite --self-test -> 10 journeys, valid report schema
```

In Actions: pin + license + manifest + secret probe (`preflight`), and the
Kotlin/Native host-capability probe plus the app's own `:common:jvmTest` (`linux-gradle`,
13 tests, 0 failures).

## Re-run readiness

`run-qualification.sh` needs **no edit** to pick up a 2.5.x-capable `kotlin-linux-apple`: it
imports the patched backend via `XTOOL_NATIVE_TOOL` when `$KOTLIN_LINUX_APPLY/build-fast.sh`
lists the pinned Kotlin version, and otherwise uses the stock wrapper. On success, `lane2`
advances `failed → swift-export-produced → app-produced`, and `phase=all` with
`fetch_ios_runtime=true` runs the install/launch/lifecycle and 1x/2x performance lanes.

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-07-people-in-space -f app_slug=07-people-in-space \
  -f script_relpath=apps/07-people-in-space/run-qualification.sh \
  -f phase=build -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=true -f extract_macos_sdk=false
```

## Next actions when unblocked

1. App renames `src/iOSMain` → `src/iosMain`.
2. Integration adds Kotlin 2.5.0-Beta2 support, then remove the init-script shim from
   `run-qualification.sh` and re-dispatch `phase=build`.
3. On an `.app`, dispatch with `phase=all` and `fetch_ios_runtime=true` to run the
   install/launch/lifecycle lane and the 1x/2x performance lane.
