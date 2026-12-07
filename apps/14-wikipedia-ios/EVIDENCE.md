# Evidence ledger — Wikipedia for iOS

Every entry is a GitHub Actions run; artefact names are stable so results can be
re-downloaded. All runs are on `ubuntu-24.04` free hosted runners.

## R1 — Phase A inventory (self-contained workflow)

| Field | Value |
|---|---|
| Workflow | `p2pKit/fb3cbgcbnf` → `Qualify 14 — Wikipedia for iOS` |
| Run | [47726772799](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726772799) |
| Result | success (Phase A 12 s; platform jobs skipped, secrets absent) |
| Artefact | `qualify-14-phase-a` — `inventory.json`, `host-manifest-preview.yml` |
| Confirms | pinned SHA equals `b64bc6201c60bef3b4687aaae47d3f77185a5be1`; app tree clean; inventory numbers |

## R2 — central runner, first attempt

| Field | Value |
|---|---|
| Workflow | `ios-linux/ios-linux-qualification` → `Campaign 14-App Independent Qualification Runner` |
| Run | [47727451876](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727451876) |
| Inputs | `phase=build, mode=both, provision_x86sim=true, fetch_ios_runtime=false` |
| Result | job success (script completed); build did not produce an `.app` |
| Artefact | `campaign-14-wikipedia-ios-evidence` |
| Findings | (a) `xtool dev build` rejected an **executable** product: `Error: No library products were found in the package`; (b) the external app manifest probe failed in 0 s at the modular Obj-C boundary |

Key log lines (R2):

```
===== external app manifest probe =====
[host-manifest-build] exit=1 seconds=0
Compiling original host 'WikipediaQualificationHost' for arm64-apple-ios17.0-simulator...
.../WMF Framework/Localization/WMFLocalization.m:1:9: fatal error: 'WMF/WMFLocalization.h' file not found
    1 | #import <WMF/WMFLocalization.h>
Error: exited(1)
```

That is the empirical confirmation of `BUILD-AUDIT.md` §2.2: the `WMF` framework
must exist as a module before the app can compile, and the external manifest
format has no way to build it from sources.

Also from R2: SwiftPM dependency resolution on the Linux host works, including the
137 MB binary `RiveRuntime.xcframework`:

```
[99/100] Downloading https://github.com/rive-app/rive-ios/releases/download/6.29.0/RiveRuntime.xcframework.zip (137 MB / 137 MB)
Downloaded ... (8.82s)
```

## R3 — central runner, library product + evidence capture

| Field | Value |
|---|---|
| Run | [47728375496](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728375496) |
| Inputs | `phase=build, mode=both` |
| Result | job success; no `.app` |
| Artefact | `campaign-14-wikipedia-ios-evidence` |
| Findings | Swift Build's resource pipeline on Linux cannot stage `ibtool` / `actool` / `momc`; the package build fails before compiling any app code |

Key log lines (R3, from `harness-debug.log`):

```
error: The command `(... env -i ... <...>/harness/xtool/.xtool-tmp/ibtool --version --output-format xml1)` failed to launch.
       <...>/harness/xtool/.xtool-tmp/ibtool is not an executable file.
error: The command `(... <...>/harness/xtool/.xtool-tmp/actool --version --output-format xml1)` failed to launch.
       <...>/harness/xtool/.xtool-tmp/actool is not an executable file.
error: Could not determine generated file paths for Core Data code generation:
       (... <...>/harness/xtool/.xtool-tmp/momc --dry-run ...) failed to launch.
       <...>/harness/xtool/.xtool-tmp/momc is not an executable file.
error: Build failed
```

The three failing tools correspond exactly to the three Xcode-only resource kinds
carried by the application's own packages: `WMFComponents/Resources` (asset
catalog and XIBs) and `WMFData/Resources/WMFData.xcdatamodeld`.

## R4 — isolation run (localization-only harness + resource probes)

| Field | Value |
|---|---|
| Run | [47729626229](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729626229) |
| Inputs | `phase=all, mode=both, provision_x86sim=true, fetch_ios_runtime=true` |
| Purpose | (1) build an `.app` from application-owned code with **strings-only** resources, (2) run five minimal packages that add one Xcode-only resource kind each, (3) if an `.app` exists, install/launch it and drive `ui-test-actions` |
| Results | recorded in the artefact and summarised in `REPORT.md` §2 |

Probe design (`audit/swb-resource-probe.sh`), each package is 12 lines of Swift:

| Probe | Adds | Expected tool |
|---|---|---|
| `plain` | nothing | — |
| `strings` | `Localizable.strings` | `plutil`-equivalent |
| `assets` | `Assets.xcassets` + 1x1 PNG | `actool` |
| `xib` | one trivial `.xib` | `ibtool` |
| `coredata` | one trivial `.xcdatamodeld` | `momc` |

The comparison between `plain`/`strings` and `assets`/`xib`/`coredata` is what
attributes the R3 failure to the resource pipeline rather than to Swift
compilation or the Darwin SDK.
