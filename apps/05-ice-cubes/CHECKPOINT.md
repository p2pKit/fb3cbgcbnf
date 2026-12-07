# Checkpoint — Agent 05 (Ice Cubes)

Last updated: 2026-12-07 ~05:20 UTC

| Phase | State | Evidence |
|---|---|---|
| A — source & feature inspection | **COMPLETE** | `BUILD-ANALYSIS.md`, `FEATURE-INVENTORY.md`, pinned SHA + AGPL-3.0 verified, 5-target/13-package graph enumerated |
| A — external `xtool` manifest | **COMPLETE (experimental, REDUCED-FIDELITY)** | `xtool/` (schema-validated, never used for defect claims) |
| A — workflow + UITA script | **COMPLETE** | `.github/workflows/qualify-05-ice-cubes.yml` (actionlint clean), `ui-test/ice_cubes_uitest.py` |
| B — Debug simulator build | **PASS** | run 47749369569: 354 s; run 47744072616: 365 s |
| B — Release simulator build | **PASS** | run 47749369569: 502 s; run 47744072616: 507 s |
| B — ARM64 device Release (unsigned `.ipa` + `.dSYM`) | **PASS** | run 47730257859: 62.4 MB Mach-O, 70 MB `.ipa`, 42 MB dSYM |
| B — SwiftPM/unit tests | **NOT RUN** | needs a live phone; the suite now runs inside the 1x pass and was blocked by the runner regression (§4 of REPORT) |
| C — install / AX / screenshots / lifecycle | **PARTIAL** | run 47749369569: boot 173 s (1x) / 182 s (2x), install 48 s / 22 s, 402×874 AX tree + PNG, cold 69/106 ms |
| C — foreground launch verdict | **PENDING** | that run used the bundle *prefix*; `run-qualification.sh` now derives `CFBundleIdentifier` from the built `Info.plist` |
| D — functional UI via `ui-test-actions` | **BLOCKED (harness, fixed)** | session refused with `requires local loopback or authenticated private HTTPS`; script now sets `UI_TEST_TRANSPORT=local` |
| E — 1x/2x performance series | **BLOCKED** | depends on D |

## Current blocker (live, affects all 14 agents)

`campaign-14app-runner.yml` fails in its own **`Provision pinned baseline tools (xtool a2809ec34,
x86sim afeb2c074)`** step before any agent script runs (runs 47753530286, 47754240978):

```
Downloading 111a380c2bee xtool-x86_64.AppImage
Pulled ghcr.io/ios-linux/qualification-xtool-ci@sha256:03658d6c…
xtool-x86_64.AppImage: OK
##[error]Process completed with exit code 1.
```

The AppImage downloads and its SHA-256 verifies; the step dies at the next operation
(`appimage-offset.py` / `unsquashfs`) on the new image layout. The same step passed with `xtool 4912891`
minutes earlier, so this is a regression of the `a2809ec34` image bump, not an Ice Cubes problem.

## Filed issues

* [`ios-linux/xtool#18`](https://github.com/ios-linux/xtool/issues/18) — lld `-alias` on app-extension
  debug dylib. **No longer reproduces** at xtool ≥ `4912891`.
* [`ios-linux/xtool#19`](https://github.com/ios-linux/xtool/issues/19) — `appintents-phrases.json`
  missing from the SDK store. **No longer reproduces** at xtool ≥ `4912891`.
* [`ios-linux/xtool#29`](https://github.com/ios-linux/xtool/issues/29) — x86sim simulator parts never
  installed from an extracted-Xcode store. **Fixed** in `ios-linux-qualification@057c9b5`; verified in
  the run log (`ok Apple's simulator parts CoreSimulator 1174.21 from Xcode.xip`).

## Next action

Once the provisioning regression in §4 is fixed, re-dispatch unchanged:

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-05-ice-cubes -f app_slug=05-ice-cubes \
  -f script_relpath=apps/05-ice-cubes/run-qualification.sh \
  -f phase=runtime -f mode=both -f provision_x86sim=true -f fetch_ios_runtime=true \
  -f extract_macos_sdk=false
```

That run should produce, without further edits: Phase C foreground launch + lifecycle, the
`ui-test-actions` functional/accessibility suite, the six SwiftPM test suites, and the 1x/2x
performance series — all captured into `campaign-05-ice-cubes-evidence`.
