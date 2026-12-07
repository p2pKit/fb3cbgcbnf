# VLC for iOS — Qualification Report (final)

**Agent:** 09 (independent, read-only)
**Application:** VLC for iOS — `https://github.com/videolan/vlc-ios` (mirror of `code.videolan.org/videolan/vlc-ios`)
**Pinned revision:** `7d44018ecc91962a4a46e0cdc0703bfe518b7ce5` (`master`)
**License:** GPLv2-or-later / MPLv2 (`COPYING`) — public, no private dependency
**Platform baseline:** `xtool 4af76c88`, `x86sim 0b82626e6`, `metal2vulkan e6a538c6b`,
`ui-test-actions eb4aa111`, Xcode `27.2 / 27B52` slim SDK, Swift `6.4.3`, clang/ld64.lld `20.1.2`,
iOS Simulator `24B8117`, free `ubuntu-24.04` GitHub-hosted runners only, zero local builds.

---

## 1. Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | **BLOCKED (3 independent causes, all reproduced)** | (1) `xtool` v2 ObjC compile lacks `-resource-dir` → every `.m` importing UIKit/Foundation fails (ios-linux/xtool#26); (2) the pinned toolchain does not ship Apple `genstrings`, which VLC's own `Generate Localized Strings` phase requires (ios-linux/xtool#34); (3) the project cannot be driven by `xtool` at all (workspace/pbxproj/CocoaPods — ios-linux/xtool#16). |
| **Runtime** | **NOT REACHED** | No installable `.app` was produced. The x86sim workspace build compiled **543** translation units (all pods included) and died in a shell script phase before linking. |
| **Feature** | **STATIC INVENTORY COMPLETE; runtime untested** | Multimedia path fully mapped (VLCKit binary probe, load commands, 218 ObjC + 267 Swift sources); 14 feature checkpoints defined; none executed. |
| **Overall** | **BLOCKED — 3 platform defects confirmed and reported; no application verdict possible** | Positive controls prove the toolchain *can* build Swift/SwiftPM apps and embed VLCKit; the failures are specific and reported upstream. |

Issue accounting: **2 filed, 3 comments on existing issues, 0 application-side issues** (the
`Buildsystem/tools` case bug is application-side and is documented here, not filed).

---

## 2. What was executed (all on the centralized pinned runner)

| Step | Command | rc | wall | cpu | peak RSS | Evidence |
|---|---|---|---|---|---|---|
| App, xtool entry point | `xtool dev build` | 1 | 0.02 s | 0.02 s | 46 MB | `Error: Could not find Package.swift in this directory.` |
| CocoaPods | `pod install` (1.16.2, Ruby 3.2.3) | **0** | 30.4 s | 13.1 s | 170 MB | `Pods.xcodeproj` created, **86 targets** |
| VLCKit resolve | `swift package resolve` (binaryTarget 946 MB) | **0** | 85.5 s | 91.3 s | 1877 MB | `.build/artifacts/vlckit/VLCKit/VLCKit.xcframework` |
| Probe A: ObjC+Swift+VLCKit xcframework via `xtool.yml` v2 | `xtool dev build --triple arm64-apple-ios-simulator` | 1 | 1.1–4.2 s | 0.6 s | 131 MB | SDK module-map error (below) |
| Probe A + Darwin clang `-resource-dir` | same + `CCC_OVERRIDE_OPTIONS` | 1 | 57.8 s | 54.8 s | 1676 MB | ObjC compiles; stops on a probe-side Swift error ⇒ **root cause isolated** |
| Probe B: prefix header + script phase + extension keys | `xtool dev build` | 1 | 0.09 s | 0.09 s | 130 MB | `#error "prefix header was not applied"` ⇒ key silently ignored |
| Probe C: SwiftPM remote dynamic **binaryTarget** (VLCKit) | `xtool dev build` | **0** | 62.2 s | 71.9 s | 1003 MB | `.app` **with** `Frameworks/VLCKit.framework`, links `@rpath/VLCKit.framework/VLCKit` |
| Probe E: Swift-only v2 control app | `xtool dev build` | **0** | 8.6 s | 8.4 s | 730 MB | `SwiftProbe.app` |
| Workspace: `xcodebuild -list` | `x86sim tool xcodebuild -list -workspace VLC.xcworkspace` | **0** | — | — | — | parsed workspace, listed **86 pod schemes** |
| Workspace build | `xcodebuild -scheme VLC-iOS-no-watch -sdk iphonesimulator … ENABLE_DEBUG_DYLIB=NO` | 65 | — | — | — | **543 compile commands succeeded**; failed in `Generate Localized Strings` (`genstrings` missing) |
| Tool probe | `find <SDK> <Xcode.app> /usr/lib/llvm-20 -name genstrings` | — | — | — | — | **absent** |

Runs (pinned runner, all green or with the failures above):
[47728925566](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728925566) ·
[47730079590](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730079590) ·
[47731178669](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47731178669) ·
[47732429486](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732429486) ·
[47733783606](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47733783606) ·
[47734897620](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47734897620) ·
[47736464422](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47736464422) ·
[47738686062](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47738686062)

Artifact per run: `campaign-09-vlc-ios-evidence` (logs, per-step `meta/*.json` metrics, probe
manifests under `probe/`, `phase-b-empirical.json`).

---

## 3. Confirmed platform defects (filed upstream)

### 3.1 ios-linux/xtool#26 — ObjC pass has no `-resource-dir` (VLC comment with root cause)

Any `.m` importing UIKit/Foundation fails:

```
DarwinFoundation1.modulemap:306:8: error: module '_c_standard_library_obsolete'
  requires feature 'found_incompatible_headers__check_search_paths'
/usr/lib/llvm-20/lib/clang/20/include/float.h:36:17: note: submodule ... implicitly imported here
fatal error: could not build module '_Builtin_float' / '_DarwinFoundation1'
```

Root cause proven by a one-variable experiment: injecting the Darwin Clang resource dir via
`CCC_OVERRIDE_OPTIONS=+-resource-dir=…/XcodeDefault.xctoolchain/usr/lib/swift/clang` makes the
errors vanish and the ObjC units compile. `Sources/PackLib/OriginalHostCompiler.swift` passes
`-resource-dir` in `baseCompilerFlags` (Swift) and `buildClangLinkArguments` (link) but **not**
in `compileObjCSource`. Fix is one line.

### 3.2 ios-linux/xtool#34 — Apple `genstrings` absent from the toolchain (filed by this agent)

After 543 successful compiles, the app's own script phase fails:

```
FileNotFoundError: [Errno 2] No such file or directory: 'genstrings'
error: Run custom shell script 'Generate Localized Strings' failed:
** BUILD FAILED **
```

`command -v genstrings` → absent; a depth-8 search of the Swift SDK bundle, `Xcode.app` and
`/usr/lib/llvm-20` → absent. VLC's `Buildsystem/Tools/update_strings.py` shells out to it, and
the phase runs on every build (dependency analysis unchecked).

### 3.3 ios-linux/xtool#21 — manifest keys are silently ignored (filed by this agent)

`host.prefixHeader` and `host.scriptPhases` are not v2 schema fields, yet a manifest declaring
them decodes and builds. A probe whose `.m` contains
`#error "prefix header was not applied to this translation unit"` proves the PCH was dropped;
no diagnostic mentions the key. For VLC — which relies on
`Sources/Headers/VLC-iOS-Prefix-Header.pch` for essentially every TU — silent acceptance is a
miscompilation hazard.

### 3.4 Corroborating comments on existing issues

* **ios-linux/xtool#16** (workspace/pbxproj builds): VLC's 10 targets, 812 KB pbxproj,
  workspace→`Pods.xcodeproj`, `Error: Could not find Package.swift`, plus the positive fact that
  `pod install` works on Linux (86 targets) — i.e. this is purely a build-entry-point gap.
* **ios-linux/xtool#20** (ObjC header search): VLC reproduction of the same pass failing on a
  plain UIKit file, pointing at #26 as the canonical module-map issue.
* **p2pKit/fb3cbgcbnf#1** (`x86sim xcodebuild -target` ignored) is relevant: our workspace
  attempt therefore used `-scheme`.

---

## 4. Application-side blocker (not filed — application defect)

`VLC-iOS` build phases call `Buildsystem/tools/update_strings.py` (lowercase `tools`) while the
repository ships `Buildsystem/Tools/`. macOS APFS is case-insensitive, Linux ext4 is not:

```
python3: can't open file '.../Buildsystem/tools/update_strings.py': [Errno 2] No such file or directory
error: Run custom shell script 'Generate Localized Strings' failed:
```

With a case-compat symlink in the disposable copy (recorded as
`app_case_accommodation: symlink Buildsystem/tools -> Tools`, no source change), the phase
advanced to the `genstrings` gap above. Upstream fix: rename the directory reference (or the
script phase path) for case-sensitive filesystems.

---

## 5. Positive capabilities proven on this baseline

These matter for the campaign because they localise the failure to specific constructs:

1. **Swift-only app through `xtool.yml` v2** builds and assembles (`SwiftProbe.app`, rc=0).
2. **SwiftPM app with a remote dynamic binaryTarget** builds: VLCKit 4.0.0-a27 was resolved
   (946 MB, checksum-verified by SwiftPM), linked (`@rpath/VLCKit.framework/VLCKit`) and
   **embedded** into a 100 MB `.app` — so binary xcframeworks and their slice selection work.
3. **CocoaPods runs on Linux**: `pod install` rc=0, 30 s, producing an 86-target
   `Pods.xcodeproj`; those pod targets then compiled under Swift Build.
4. **Swift Build workspace support** (`x86sim tool xcodebuild`): parses `VLC.xcworkspace`,
   lists 86 pod schemes, and compiles 543 units of the real project — the only build failures
   are the two reported above plus the app's own case bug.

---

## 6. Source-verified but **unexecuted** gaps (deliberately not filed)

Per campaign Section 6 these need a reproduced failure before becoming issues; each is
recorded here with its code anchor so a future run can test it directly.

| Gap | Code anchor | Why not filed |
|---|---|---|
| **Prefix header (`GCC_PREFIX_HEADER`)** not expressible | `PackSchema.swift:102-133` (no `prefixHeader`); `OriginalHostCompiler.swift:271-301` | Empirically reproduced *as* the silent-key defect → filed as #21, not as a separate feature issue |
| **Script-phase model** absent (`PBXShellScriptBuildPhase`) | `PackSchema.swift:228` (`preLinkTasks` only, Gradle); no phase type in the tree | The app's phase ran fine under Swift Build; only the missing tool (`genstrings`) failed → #34 |
| **Extensions / WatchKit / ExtensionKit embedding** in the v2 path | `Planner.swift:92-114` (SwiftPM products only); zero `extensions` references in `OriginalHostBuildOperation`/`BundleAssembler`; zero ExtensionKit/WatchKit hits | Not exercised: the build stops before linking/embedding |
| **XCTest bundles / test hosts / `.xctestrun`** | zero hits for `xctestrun`, `TEST_HOST`, `BUNDLE_LOADER`, `.xctest`; XCTest only copied into the SDK (`SDKBuilder.swift:708-737`) | Not exercised: no `.app` to host tests; UI-test target additionally needs a driver |
| **Non-iOS destinations** (tvOS/watchOS/visionOS) | `AppleBuildDestination.swift:7-10` (iOS only); `XCFrameworkSlice.swift:35` hardcodes `"ios"` | Indirectly confirmed: the `VLC-iOS` scheme (embeds watch app) failed with `Unable to find sdk 'watchos'` because the slim store ships only iOS SDKs — the no-watch scheme was used instead |
| **Build-setting macro expansion** limited to 7 vars; entitlements not expanded | `BundleAssembler.swift:663-672` (var list), `:746-773` (entitlements, no expansion) | Not exercised: the build stops before signing |
| **App Intents metadata** (`Metadata.appintents`) never generated | zero AppIntents hits in `Sources/` | Not exercised: runtime-only effect |
| **`.xib` compilation** | `NativeResourceCompiler.swift:32-45` accepts only `.storyboard` | **Not filed on purpose**: `ibtool` exists and does compile XIBs under Swift Build (see upstream #30, where a specific XIB construct fails) — my earlier source-only reading was too strong |
| **CocoaPods / pbxproj as a build input for `xtool`** | zero CocoaPods hits; `XcodeProject` used only to *emit* projects (`XcodePacker.swift:224`) | Covered by #16 (commented with VLC evidence) |

---

## 7. Pre-registered runtime risks (still unverified — no `.app`)

| ID | Risk | Decision procedure once an app exists |
|---|---|---|
| R-01 | `UIRequiredDeviceCapabilities = ['armv7']` in `Resources/iOS/Info.plist` may block install on arm64/x86_64 simulators | `x86sim install` result + install log |
| R-02 | Video output needs OpenGL ES or Metal; VLCKit links both (measured from its load commands) | first non-black frame at 1x and 2x; vout log lines |
| R-03 | Audio output uses AudioToolbox/AVFAudio AudioUnits, not `AVAudioPlayer` | AudioUnit init in log; non-zero audio timeline |
| R-04 | Renderer discovery (`VLCRendererDiscovererManager`) requires `NWPathMonitor` to report `.wifi`/`.wiredEthernet` | renderer list state + discoverer logs |
| R-05 | `NSLocalNetworkUsageDescription` triggers the local-network prompt before discovery works | UI driver handles the alert; capture |
| R-06 | 27 GB runtime + 1 GB VLCKit on the runner (observed: 90 GB free on `/`, `/mnt` **not** writable) | keep runtime on the workflow's chosen data dir; record `df` |

Media fixtures for F-01…F-14 are generated and checksum-verified in CI
(`evidence/fixtures`: H.264 522 KB, HEVC 383 KB, VP9 370 KB, multi-track MKV 512 KB, FLAC/MP3/WAV, SRTs).

---

## 8. Feature inventory status

Complete (see [`PHASE-A-FEATURE-INVENTORY.md`](./PHASE-A-FEATURE-INVENTORY.md)): playback façade
(`VLCPlaybackService.m`, 2 982 lines), video UI (`VideoPlayerViewController.swift`, 2 258 lines),
track/subtitle selection and OpenSubtitles fetchers, local-file sharing, network/streaming stack
(HTTP/HLS/RTSP/MMS/RTMP/UDP/SMB/SFTP/FTP + UPnP/Plex discovery), renderer discovery, Wi-Fi sharing
HTTP server + WebSocket control, App Intents/WidgetKit/CarPlay/AlarmKit surfaces, and a
14-row test matrix. None of the 14 runtime checkpoints has been executed.

---

## 9. Reproduce

```bash
# central runner (credentials stay in the runner, unset before the script runs)
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-09-vlc-ios -f app_slug=09-vlc-ios \
  -f script_relpath=apps/09-vlc-ios/run-qualification.sh \
  -f phase=all -f mode=1x -f provision_x86sim=true -f fetch_ios_runtime=true
```

`apps/09-vlc-ios/run-qualification.sh` performs, in order: toolchain verification; pinned
checkout; `xtool dev build` on the app; CocoaPods install; SwiftPM resolve of VLCKit; probes
A–E; and the Swift Build workspace build with the `VLC-iOS-no-watch` scheme, followed by device
install/launch/capture when a `.app` exists.

---

## 10. Next steps (in dependency order)

1. **ios-linux/xtool#26** — add `-resource-dir` to `compileObjCSource`; this unblocks every
   ObjC-containing v2 build (one line, verified by experiment).
2. **ios-linux/xtool#34** — ship `genstrings`; this unblocks VLC's localization phase and any
   legacy ObjC app that regenerates strings during the build.
3. **Upstream app fix** — case-correct `Buildsystem/tools` (or the script-phase path) so the
   phase can run on case-sensitive filesystems at all.
4. **ios-linux/xtool#16** — workspace/pbxproj entry point (or continue via `x86sim tool
   xcodebuild`, which already compiles 543 units); with #34 fixed the `.app` should link, after
   which Phases C–E (install, launch, playback matrix, 1x/2x) run unchanged through the
   existing device steps in the script.
5. Re-run with `fetch_ios_runtime=true` to execute F-01…F-14 and R-01…R-06.

---

## Appendix — artifacts

| Path | Content |
|---|---|
| `evidence/phase-a-audit.json` | pinned SHA, structural checks, counts, targets, dependency pins |
| `evidence/vlckit-4.0.0-a27-probe.json` | VLCKit artifact: 946 104 876 B, 3.04 GB uncompressed, slices, minos 15.0, 24 linked dylibs |
| `evidence/fixtures/` (CI) | generated media + `SHA256SUMS` + `fixture-report.txt` |
| CI artifact `campaign-09-vlc-ios-evidence` | per-run logs, `meta/*.json` (wall/cpu/RSS per step), probe manifests, `phase-b-empirical.json` |
| `issues/` | published issue bodies (#21, #34), comments (#16, #20, #26), and this analysis |
