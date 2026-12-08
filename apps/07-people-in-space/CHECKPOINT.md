# PeopleInSpace qualification — checkpoint

Status: **Phase A complete · Phase B PASSED (Debug + Release simulator `.app`) · Phase C passed
install/launch/render, failed lifecycle by a reproducible `SIGABRT` · Phase D/E partial.**
Verdicts live in [`REPORT.md`](./REPORT.md).

## Phase status

| Phase | State | Evidence |
|---|---|---|
| A — source & feature inspection | **complete** | `FEATURE_INVENTORY.md`, `PROVENANCE.json`, `xtool.yml`, suite |
| B — build qualification | **passed** (external manifest + pinned integration) | runs `47834223901`, `47816213089`; `evidence/runtime/app-inspection.txt` |
| C — install / launch / render | **passed** | AX snapshot with 7 astronaut rows; ISS screen with Map + live coordinates; `evidence/runtime/` |
| D — functional UI | **passed with gaps** | 6/11 journeys pass (list, ISS+map, tabs, relaunch, persistence); detail deep-asserts and offline are gaps |
| E — performance / stability | **partial** | launch + tab switching pass at 1x and 2x; `app.metrics` returns no samples under the translator |

## Blocker history (all but the last resolved or handed off)

| # | Blocker | State |
|---|---|---|
| 1 | App-side: `common/src/iOSMain` invisible to `iosMain` on case-sensitive filesystems | **Open (app-side).** Mapped externally by `XTOOL_CASE_INSENSITIVE_SOURCESETS=1`; shipped configuration remains Linux-hostile. |
| 2 | Apple binary linking on Linux for Kotlin 2.5.0-Beta2 | **Resolved** by `kotlin-linux-apple` `553eb29`; verified here. |
| 3 | Swift Export packaging (`MergedLibraries/libShared.a`, Swift module assembly) | **Resolved** by `kotlin-linux-apple` `7aea38f`; verified and commented on [`#41`](https://github.com/ios-linux/xtool/issues/41). |
| 4 | `actool` fails when the catalog compiles to nothing | Filed [`#50`](https://github.com/ios-linux/xtool/issues/50); manifest does not declare the empty catalog. |
| 5 | Runtime `SIGABRT` on the ISS Position tab | **Resolved** — Compose `MetalRedrawer` needed an `MTLDevice`; without a Vulkan ICD the Kotlin `IllegalStateException` escaped as a C++ exception. With `mesa-vulkan-drivers` the ISS screen renders and tab switching is crash-free. [`#60`](https://github.com/ios-linux/xtool/issues/60) confirmed resolved. |

## Build recipe that works (no application change)

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-07-people-in-space -f app_slug=07-people-in-space \
  -f script_relpath=apps/07-people-in-space/run-qualification.sh \
  -f phase=all -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=true -f extract_macos_sdk=false
```

Inside the job, `run-qualification.sh`:

1. `toolchain.sh` → `build-fast.sh` → `prepare.sh` with `KOTLIN_VERSION=2.5.0-Beta2`,
   `XTOOL_KONAN_TARGET=ios_simulator_arm64`.
2. `native-tool gradle` runs `:ios-export:iosSimulatorArm64DebugGenerateSPMPackage` and
   `:ios-export:linkSwiftExportBinaryDebugStaticIosSimulatorArm64` with
   `XTOOL_CASE_INSENSITIVE_SOURCESETS=1` (the init script also clears the `onlyIf { hostIsMac }`
   gates).
3. `assemble-swift-export.sh` compiles the ten generated Swift modules with
   `swiftc -sdk $SDKROOT_SIM -resource-dir <Xcode toolchain usr/lib/swift> -package-name …`,
   deduplicating the package's duplicated bridge module maps.
4. `write-manifest.py` points the host compile at those modules, the object files and
   `libSwiftExportBinary.a`; `xtool dev build` produces the `.app`.
5. x86sim boots (direct fallback when the CI pool's AOT warm-up aborts), a local-loopback UITA
   session installs and launches the app, and the 11-journey suite runs.

## Next step when `#60` is triaged

If a minimal `NavigationSplitView` fixture reproduces the abort, it becomes a documented
simulator-fidelity limitation; if not, the app's split-view layout is the trigger. Either way the
harness is ready to re-run `phase=all` unchanged and complete Phases D and E.
