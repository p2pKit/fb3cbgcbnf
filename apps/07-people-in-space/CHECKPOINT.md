# PeopleInSpace qualification — checkpoint

Status line: **Phase A complete, Phases B–E blocked on two repository secrets.**
This file records exactly what was executed, what was authored, and what is impossible to
execute until the secrets exist. Nothing here is a claim that a build succeeded.

## Phase status

| Phase | State | Evidence |
|---|---|---|
| A — source & feature inspection | **complete** | `FEATURE_INVENTORY.md`, `PROVENANCE.json`, `xtool.yml`, workflow, UI suite |
| B — build qualification | **blocked** (secret prerequisite) | `pis07-preflight` + `pis07-linux-gradle` artifacts of the pushed run |
| C — simulator install & launch | **blocked** (needs a built `.app`) | workflow jobs `runtime-sim` |
| D — functional UI testing | **blocked** (needs a built `.app`) | `uita/people_in_space_suite.py` |
| E — performance & stability | **blocked** (needs a built `.app`) | workflow job `performance` |

## Exact secret prerequisite

The build and runtime jobs cannot start without both repository secrets on
`p2pKit/fb3cbgcbnf`:

| Secret | Needed for | Consumed by |
|---|---|---|
| `IOS_LINUX_GHCR_TOKEN` | `read:packages` on `ghcr.io/ios-linux/*` so `oras` can pull the pinned `qualification-xtool-ci` / `qualification-x86sim-ci` images | `shared/provision-baseline.sh` |
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` | age identity that decrypts the Xcode 27.2 (`27B52`) SDK package from `vars.QUALIFICATION_COMPONENT_REGISTRY_REF` | `shared/setup/receive-xcode-registry.sh` |

Verified at authoring time:

```
$ gh secret list -R p2pKit/fb3cbgcbnf
(no output)
$ gh variable list -R p2pKit/fb3cbgcbnf
QUALIFICATION_COMPONENT_REGISTRY_REF  ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642…
```

The registry variable is present; both secrets are absent. The workflow detects this in
`preflight`, writes `secret-probe.json`, and skips `build-option-a`, `runtime-sim` and
`performance` instead of failing with a confusing pull error.

## Second prerequisite: a Linux-host Apple backend for Kotlin 2.5.0-Beta2

Even with both secrets, the Option A build has a second, independent gate that this
repository's baseline does not currently satisfy:

1. Kotlin/Native disables **every Apple target on a Linux host**. In the app's exact
   compiler release, `native/utils/.../HostManager.kt` at tag `v2.5.0-Beta2` maps
   `LINUX_X64 -> commonTargets` and only `MACOS_ARM64 -> commonTargets + appleTargets`.
   KGP therefore disables `iosArm64` / `iosSimulatorArm64` and their tasks on the runner.
   `linux-gradle` demonstrates this empirically for the pinned revision (it asserts whether
   `:ios-export:embedSwiftExportForXcode` exists and uploads the Gradle log).
2. The workspace's `integrations/kotlin-linux-apple` supplies the patch that re-enables
   Apple targets, but only for **2.4.10, 2.4.20 and 2.4.21** (`scripts/prepare.sh` exits 2
   for any other version, and its `KOTLIN_VERSION` regex rejects pre-release strings).
   PeopleInSpace pins **2.5.0-Beta2**. There is no patched `native-utils` for it.
3. That integration also provides `scripts/toolchain.sh` (the Linux tool view that maps
   `ld64.lld`, `libtool`, `strip`, `dsymutil`) and `scripts/native-tool` (the Gradle
   wrapper that loads the patched KGP). Neither file exists in `p2pKit/fb3cbgcbnf`, so a
   runner started from this repository alone cannot construct `APPLE_TOOLCHAIN` or
   `XTOOL_NATIVE_TOOL`.

The workflow treats this honestly: `build-option-a` writes
`build/gate.json` with `decision: "blocked"` and the reason, and never reports a build it
did not perform. The moment a 2.5.0-Beta2-compatible patched `native-utils` plus the
toolchain view are available, `XTOOL_NATIVE_TOOL` activates the `prepare-swift-export`
step and the rest of the build runs unchanged.

## What Phase A verified mechanically (and how)

Locally, against the pristine pinned checkout:

```
python3 apps/07-people-in-space/scripts/validate_manifest.py apps/07-people-in-space/xtool.yml <checkout>
  -> {"manifest": "xtool.yml", "sources": 6, "validated": true}
bash apps/07-people-in-space/scripts/verify-source-pin.sh <checkout> 2db46a0…
  -> source_pin=2db46a0… verified=1
actionlint .github/workflows/qualify-07-people-in-space.yml
  -> exit 0
bash -n apps/07-people-in-space/scripts/*.sh
  -> clean
python3 uita/people_in_space_suite.py --self-test
  -> 10 journeys, report schema valid
```

In Actions (branch `agent-07-people-in-space`): `preflight` re-does the pin, license,
manifest, script and secret checks from the public repository, and `linux-gradle` records
the host's real Kotlin/Native Apple-target availability plus the app's own `:common:jvmTest`
result. Both are secret-free and produce receipts.

## Read-only compliance

- No file in `joreilly/PeopleInSpace` is modified. `verify-source-pin.sh` fails the run if
  `git status --porcelain` shows anything except the harness's own `.option-a/` directory,
  and the workflow runs it before copying the manifest in.
- Only `apps/07-people-in-space/**` and `.github/workflows/qualify-07-people-in-space.yml`
  are written in `p2pKit/fb3cbgcbnf`.
- No temporary files are created under `/tmp`; all scratch space is `$RUNNER_TEMP`.

## Next actions when the secrets arrive

1. Re-run the pushed workflow (or `workflow_dispatch` on the branch).
2. Read `pis07-linux-gradle/apple-target-probe.txt`. If `apple_tasks=false`, obtain the
   Kotlin 2.5.0-Beta2 Linux-host Apple backend before expecting any `.app`.
3. When an `.app` exists, `runtime-sim` and `performance` run automatically and upload
   `pis07-runtime/functional.json` and `pis07-performance-{1x,2x}/*.json`.
4. Update `REPORT.md` verdicts from those receipts; they are currently `not-executed`.
