# Agent 09 — VLC for iOS (`videolan/vlc-ios`)

Independent, **read-only** compatibility qualification of VLC for iOS against the pinned
`xtool` / `x86sim` / `metal2vulkan` / `ui-test-actions` baseline described in
[`../../BASELINE.md`](../../BASELINE.md), executed only on free `ubuntu-24.04`
GitHub-hosted runners.

**Pinned application revision:** `7d44018ecc91962a4a46e0cdc0703bfe518b7ce5` (`master`)
**Pinned platform:** `xtool 4af76c88…`, `x86sim 0b82626e6…`, `metal2vulkan e6a538c6b`,
`ui-test-actions eb4aa111…`, Xcode `27.2 / 27B52`, iOS Simulator `24B8117`.

## Status

| Phase | Result |
|---|---|
| A — source & feature inspection | **complete** |
| B — build qualification | **executed on the centralized pinned runner; BLOCKED on 3 reproduced causes** (xtool#26 ObjC `-resource-dir`, xtool#34 missing `genstrings`, xtool#16 workspace/CocoaPods entry point) + one application-side case-sensitivity bug |
| C — runtime (x86sim install/launch/lifecycle) | not reached (no `.app`) |
| D — UI/feature tests (UITA) | not reached |
| E — 1x/2x performance & stability | not reached |

Build progress achieved: Apple Swift Build (`x86sim tool xcodebuild`) parsed `VLC.xcworkspace`
and compiled **543** translation units (all CocoaPods targets included) before failing in the
app's `Generate Localized Strings` phase. Positive controls: a Swift-only `xtool.yml` v2 app and
a SwiftPM app that links/embeds VLCKit both build (`rc=0`).

Read [`REPORT.md`](./REPORT.md) for the verdicts and
[`BUILD-SYSTEM-AUDIT.md`](./BUILD-SYSTEM-AUDIT.md) for the blocker analysis.

## Deliverables in this directory

| Path | Purpose |
|---|---|
| `REPORT.md` | Final report: build / runtime / feature verdicts + overall |
| `PHASE-A-FEATURE-INVENTORY.md` | Feature inventory with file-level evidence, feature matrix F-01…F-14 |
| `BUILD-SYSTEM-AUDIT.md` | Why the project cannot be built on Linux today, keyed to the pinned `xtool` schema |
| `checkpoint.json` | Machine-readable checkpoint (pins, counts, phase state, risks, verdicts) |
| `manifests/xtool-09-vlc-ios.yml` | External manifest **feasibility record** (schema v2). Not a runnable build; gaps are annotated |
| `scripts/audit-static.sh` | Pinned-revision static audit → JSON |
| `scripts/probe-vlckit.py` | Read-only probe of the 946 MB VLCKit artifact via HTTP range requests |
| `scripts/make-media-fixtures.sh` | `ffmpeg`-generated, royalty-free, ≤ 2 MB media fixtures |
| `scripts/uitest-vlc-ios.py` | `ui-test-actions` + `x86sim` UI driver (playback, seek, subtitles, local file, stream) |
| `evidence/` | Machine-generated evidence (audit, artifact probe, fixtures, checks) |

## Workflow

[`.github/workflows/qualify-09-vlc-ios.yml`](../../.github/workflows/qualify-09-vlc-ios.yml)
runs four jobs on push to `agent-09-vlc-ios`:

1. `preflight` — reports whether the two Apple-SDK secrets exist (never prints values).
2. `phase-a` — always runs: pinned checkout verification, static audit, VLCKit artifact
   probe, fixture generation with checksum verification, script self-checks; uploads
   `vlc-ios-phase-a`.
3. `build` — runs **only** when the secrets exist; provisions pinned `xtool` + the encrypted
   Xcode 27.2 store, installs the slim SDK, then records each build attempt (xcodebuild
   availability, `Package.swift` presence, `pod install`, `xtool dev build`) and writes a
   verdict with explicit blockers.
4. `runtime` — runs only if a `.app` was produced; boots one device at 1x fidelity with the
   runtime on `/mnt`, installs/launches, captures evidence.

### How Phase B is executed now

Credentials are supplied centrally: `campaign-14app-runner.yml` in
`ios-linux/ios-linux-qualification` checks out this branch, provisions the pinned toolchain and
the decrypted Xcode 27.2 slim SDK, unsets all secrets, then runs
`apps/09-vlc-ios/run-qualification.sh` and uploads `campaign-09-vlc-ios-evidence`.

### Reported blockers (upstream)

| Issue | Subject |
|---|---|
| [ios-linux/xtool#26](https://github.com/ios-linux/xtool/issues/26#issuecomment-7470684529) | v2 ObjC compile lacks `-resource-dir` (root cause proven by experiment) |
| [ios-linux/xtool#34](https://github.com/ios-linux/xtool/issues/34) | Apple `genstrings` absent from the pinned toolchain |
| [ios-linux/xtool#21](https://github.com/ios-linux/xtool/issues/21) | manifest keys silently ignored (`prefixHeader`, `scriptPhases`) |
| [ios-linux/xtool#16](https://github.com/ios-linux/xtool/issues/16#issuecomment-7469577481) | workspace/`.xcodeproj` + CocoaPods build entry point (VLC evidence added) |
| [ios-linux/xtool#20](https://github.com/ios-linux/xtool/issues/20#issuecomment-7469576961) | ObjC pass header search (VLC evidence added) |

## Local reproduction (inspection only — never a build)

```bash
# static audit (needs a clean checkout at the pinned SHA)
bash scripts/audit-static.sh /path/to/vlc-ios evidence/phase-a-audit.json

# dependency artifact probe (HTTP range reads; downloads ~8 MB at most)
python3 scripts/probe-vlckit.py --output evidence/vlckit-artifact-probe.json

# fixtures (needs ffmpeg)
bash scripts/make-media-fixtures.sh evidence/fixtures
```

Per campaign policy, no local builds, tests or simulators were run: all build/runtime work is
confined to the GitHub Actions workflow above.
