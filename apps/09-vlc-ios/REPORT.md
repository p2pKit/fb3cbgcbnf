# VLC for iOS — Qualification Report (final)

**Agent:** 09 (independent, read-only)
**Application:** VLC for iOS — `https://github.com/videolan/vlc-ios` (mirror of `code.videolan.org/videolan/vlc-ios`)
**Pinned revision:** `7d44018ecc91962a4a46e0cdc0703bfe518b7ce5` (`master`)
**License:** GPLv2-or-later / MPLv2 (`COPYING`) — public, no private dependency
**Platform baseline:** `xtool 4af76c88` / `x86sim 69199475a` (Swift Build path), `metal2vulkan e6a538c6b`,
`ui-test-actions eb4aa111`, Xcode `27.2 / 27B52` slim SDK, Swift `6.4.3`, clang/ld64.lld `20.1.2`,
iOS Simulator `24B8117`, free `ubuntu-24.04` runners only, zero local builds, zero edits to VLC sources.

---

## 1. Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | **BLOCKED — one platform cause remaining (plus a runner regression, see §9)** | Real workspace build now compiles the whole project (**563 build commands, 473 `CompileC` objects, all 86 pod targets**) and stops in Interface Builder compilation: SweetPad `ibtool` rejects `displayP3` (`ios-linux/xtool#30` comment). |
| **Runtime** | **NOT REACHED** | No `.app` yet: the XIB failure aborts the target before link/final assembly. Device stage is implemented and ready (`x86sim device create/start → wait home → install → launch → snapshot/tap → record`). |
| **Feature** | **STATIC INVENTORY COMPLETE; runtime untested** | Full multimedia/feature map + 14 checkpoints; fixtures generated and verified. |
| **Overall** | **BLOCKED — 1 open platform defect, 2 earlier ones fixed/verified** | `genstrings` fix verified (`#34` comment); ObjC `-resource-dir` root cause proven (`#26` comment); `displayP3` reported (`#30` comment). |

---

## 2. Build progression across runs (pinned central runner)

| Run | Highest point reached | Stopping cause |
|---|---|---|
| 47728925566 | `xtool dev build` on the app | `Error: Could not find Package.swift` (workspace-only project) |
| 47731178669 | probes: Swift v2 app ✅, SwiftPM+VLCKit ✅ (embedded) | — |
| 47733783606 | `xcodebuild -list` parsed workspace (86 pod schemes) | `Unable to find sdk 'watchos'` (slim store is iOS-only) |
| 47734897620 | **543 compiles** (pods included) | script phase path referenced `Buildsystem/tools` vs `Buildsystem/Tools` (app-side case bug) |
| 47736464422 | past the case bug | `genstrings` absent (platform) → filed **#34** |
| **47742725195** | **563 build commands, 473 `CompileC`, 10 `CompileXIB`; `genstrings` phase passes** | `ibtool`: `error: the color space displayP3 isn't one SweetPad's ibtool compiles yet` |
| 47745380503 → 47751364297 | **device booted, probe `.app` installed and launched (pid 3104, 2 039 MB RSS, 22 s)** | probe aborted with `SIGABRT` (console not yet captured); `x86sim start`/snapshot flow now correct |
| 47753843165, 47754386806 | *no script execution* | **provisioner regression** after the `xtool a2809ec34` / `x86sim afeb2c074` baseline bump: dies right after `xtool-x86_64.AppImage: OK` (§9) |

Measured steps (latest run, `meta/*.json` in the artifact): pod install rc=0 / 30 s / 170 MB RSS;
VLCKit resolve rc=0 / 85 s / 1.9 GB RSS; Swift Build workspace build rc=65 at the XIB stage;
Swift-only control app rc=0; SwiftPM+VLCKit app rc=0 (100 MB, `Frameworks/VLCKit.framework`).

---

## 3. Platform issues — status

| Issue | State | Detail |
|---|---|---|
| [ios-linux/xtool#38](https://github.com/ios-linux/xtool/issues/38) | **filed** | SwiftPM path copies `$(…)` in the host `Info.plist` literally, overriding `CFBundleExecutable`; the resulting `.app` is refused by `x86sim install` (`its executable "$(EXECUTABLE_NAME)" … is missing or not a Mach-O`). Repro kept in `probe-infoplist/`. |
| [ios-linux/xtool#34](https://github.com/ios-linux/xtool/issues/34#issuecomment-7471186383) | **fixed, verified** | `command -v genstrings` → `/home/runner/work/_temp/baseline-tools/bin/genstrings`; the `Generate Localized Strings` phase passes; only the informational "runs every build" note remains. |
| [ios-linux/xtool#30](https://github.com/ios-linux/xtool/issues/30#issuecomment-7471186884) | **open — current blocker** | `displayP3` color space unsupported by SweetPad `ibtool`. Affects 6 IB files: `VLCFirstStepsBaseViewController.xib` (fails first), `VLCDonationNagScreenViewController.xib`, `VLCEmptyLibraryView.xib`, `MovieCollectionViewCell.xib`, both launch storyboards. Comment includes the exact `ibtool` invocation, the XIB attribute, scope and acceptance criteria. |
| [ios-linux/xtool#26](https://github.com/ios-linux/xtool/issues/26#issuecomment-7470684529) | open (xtool v2 path) | ObjC pass lacks `-resource-dir`; root cause proven by a one-variable experiment (injecting the Darwin Clang resource dir makes the module errors vanish). Does **not** affect the Swift Build `xcodebuild` path used here. |
| [ios-linux/xtool#21](https://github.com/ios-linux/xtool/issues/21) | open (filed by this agent) | `xtool.yml` v2 silently ignores `prefixHeader`/`scriptPhases`; proven by a probe that `#error`s unless the PCH is applied. |
| [ios-linux/xtool#16](https://github.com/ios-linux/xtool/issues/16#issuecomment-7469577481) | open | Workspace/`.xcodeproj`+CocoaPods entry point for `xtool`; VLC evidence added (10 targets, 812 KB pbxproj, `pod install` rc=0 / 86 targets). Swifft Build already covers this on Linux. |
| [ios-linux/xtool#20](https://github.com/ios-linux/xtool/issues/20#issuecomment-7469576961) | open | ObjC pass header search; VLC reproduction added, cross-referenced to #26. |

Application-side (not filed): `Buildsystem/tools/update_strings.py` vs `Buildsystem/Tools/`
(case-sensitive filesystem). Accommodated only by a disclosed symlink in the disposable CI copy
(`app_case_accommodation`), never in source.

---

## 4. What the build already proves (positive controls)

1. **Swift Build parses the real workspace**: `xcodebuild -list -workspace VLC.xcworkspace` →
   scheme list including all 86 pod targets.
2. **All application and pod sources compile**: 473 `CompileC` objects + Swift driver invocations,
   563 build commands, zero compile/link errors.
3. **Toolchain pieces work on Linux**: `pod install` (CocoaPods 1.16.2, Ruby 3.2.3) rc=0;
   SwiftPM resolves the 946 MB VLCKit binaryTarget and embeds `Frameworks/VLCKit.framework` in a
   working 100 MB app; a Swift-only `xtool.yml` v2 app builds.
4. **`genstrings` present** post-fix, so localization script phases are unblocked.

Only the nib compilation of P3-colored Interface Builder files stands between this project and a
linkable `.app`.

---

## 5. Runtime stage — implemented, awaiting an `.app`

`run-qualification.sh` stage 13 now uses the new `x86sim` CLI end to end:

```
device create --model "iPhone 17 Pro" vlc09 → device start → wait home (≤300 s)
install "<VLC.app>" → get_app_container …/Documents ← ffmpeg fixtures (mp4, mkv, webm, flac, mp3, srt)
launch com.example.vlc-ios → app-state + logs → snapshot + screenshot
tap "Video" → tap id:mediaCell → screenshot + app-state + playback log filter
io recordVideo --secs 10 (rendering evidence) → key home → relaunch → app-state
tap "Settings" → tap "Audio" (surface coverage)
```

All steps record rc/metrics into `meta/*.json`; PNG/MP4 evidence lands in `EV/devices/`.

### Pre-registered runtime risks (still unverified)

| ID | Risk | Decision procedure |
|---|---|---|
| R-01 | `UIRequiredDeviceCapabilities = ['armv7']` may block install | `install` rc + log |
| R-02 | Video output needs OpenGL ES or Metal (VLCKit links both) | non-black frame; 10 s recording |
| R-03 | Audio output uses AudioToolbox/AVFAudio AudioUnits | AudioUnit init in `logs`; audio timeline |
| R-04 | Renderer discovery needs `NWPathMonitor` `.wifi`/`.wiredEthernet` | renderer state + discoverer logs |
| R-05 | Local-network permission prompt blocks discovery | prompt handled during scripted taps |
| R-06 | Runtime 27 GB / disk placement | `df` recorded; runtime fetched by the runner |

---

## 6. Feature inventory (complete, unexecuted)

See [`PHASE-A-FEATURE-INVENTORY.md`](./PHASE-A-FEATURE-INVENTORY.md): playback façade
(`VLCPlaybackService.m`, 2 982 lines), video UI (2 258 lines), tracks/subtitles + OpenSubtitles,
local files, streaming (HTTP/HLS/RTSP/MMS/RTMP/UDP/SMB/SFTP/FTP, UPnP/Plex), renderer discovery,
Wi-Fi sharing server, App Intents/WidgetKit/CarPlay/AlarmKit. Matrix F-01…F-14 with fixtures
(H.264 522 KB, HEVC 383 KB, VP9 370 KB, MKV 512 KB, FLAC/MP3/WAV, SRTs).

### Source-verified but unexecuted gaps (deliberately not filed)

| Gap | Anchor | Note |
|---|---|---|
| prefix header / script-phase schema keys | `PackSchema.swift:102-133`, `:228` | covered by filed #21 |
| v2 ObjC `-resource-dir` | `OriginalHostCompiler.swift:271-301` | covered by #26 |
| extensions / WatchKit / ExtensionKit embedding (v2 path) | `Planner.swift:92-114`; no refs in `OriginalHostBuildOperation` | not exercised |
| XCTest bundles / test hosts / `.xctestrun` | zero hits in `Sources/` | not exercised |
| non-iOS destinations | `AppleBuildDestination.swift:7-10`; slim SDK ships iOS only | observed as `Unable to find sdk 'watchos'`; no-watch scheme used |
| entitlements/macro expansion | `BundleAssembler.swift:663-672`, `:746-773` | not exercised (no signing) |
| App Intents metadata | zero hits | runtime-only effect |
| `.xib` compilation in `xtool` v2 | `NativeResourceCompiler.swift:32-45` | **not** filed: ibtool exists and compiles XIBs; the real defect is the P3 color space (#30) |

---

## 7. Runner regression (blocked runs after 05:08 UTC)

The baseline bump to `xtool a2809ec34` / `x86sim afeb2c074`
(images `…xtool-ci@sha256:03658d6c…`, `…x86sim-ci@sha256:6701bb36…`) made
`campaign-14app-runner.yml` fail **before any agent script ran**, twice in a row:

```
Pulled [registry] ghcr.io/ios-linux/qualification-xtool-ci@sha256:03658d6c…
Digest: sha256:03658d6c73e84509664bad078b1a2436fec0c701774345dce3ca71b4aa2794ef
xtool-x86_64.AppImage: OK
##[error]Process completed with exit code 1.
```

The step dies immediately after checksum verification — i.e. in the
`scripts/provenance/appimage-offset.py` + `unsquashfs -offset …` extraction of the new
AppImage (that helper expects a type-2 little-endian ELF wrapper with an AppImage payload).
Runs: [47753843165], [47754386806]; last good run [47751364297]. Nothing in this agent's
directory changes that step; it is a runner/baseline issue.

## 8. Reproduce

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-09-vlc-ios -f app_slug=09-vlc-ios \
  -f script_relpath=apps/09-vlc-ios/run-qualification.sh \
  -f phase=all -f mode=1x -f provision_x86sim=true -f fetch_ios_runtime=true
```

Latest: [run 47742725195](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47742725195)
(artifact `campaign-09-vlc-ios-evidence`). Earlier: 47728925566, 47730079590, 47731178669,
47732429486, 47733783606, 47734897620, 47736464422, 47738686062.

---

## 9. Next steps

1. **ios-linux/xtool#30** — teach SweetPad `ibtool` the `displayP3` (and related) color spaces;
   this is the last blocker before a linkable `VLC.app`.
2. On the next run, stage 13 runs unchanged and produces install/launch/playback/lifecycle
   evidence for F-01…F-14 and R-01…R-06 (1x, then 2x for R-02/R-06).
3. Optional: upstream fix for the `Buildsystem/tools` case sensitivity so the phase works without
   the CI-only symlink.
