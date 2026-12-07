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
| B — build qualification | **blocked** — Apple SDK secrets not provisioned (see below) *and* no Linux build entry point for a CocoaPods `.xcworkspace` app |
| C — runtime (x86sim install/launch/lifecycle) | not started (needs a `.app`) |
| D — UI/feature tests (UITA) | not started (needs a `.app`) |
| E — 1x/2x performance & stability | not started (needs a `.app`) |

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

### Blocking prerequisite for Phase B

Both repository secrets must exist in `p2pKit/fb3cbgcbnf`:

```
QUALIFICATION_COMPONENT_AGE_IDENTITY   # age identity for the encrypted Xcode 27.2 OCI package
IOS_LINUX_GHCR_TOKEN                   # read:packages on ghcr.io/ios-linux
```

`vars.QUALIFICATION_COMPONENT_REGISTRY_REF` is already configured.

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
