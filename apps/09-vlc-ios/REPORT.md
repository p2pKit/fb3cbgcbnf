# VLC for iOS — Qualification Report

**Agent:** 09 (independent, read-only)
**Application:** VLC for iOS — `https://github.com/videolan/vlc-ios` (public mirror of `code.videolan.org/videolan/vlc-ios`)
**Pinned revision:** `7d44018ecc91962a4a46e0cdc0703bfe518b7ce5` (`master`, fetched 2026-12-07)
**License:** GPLv2-or-later / MPLv2 (`COPYING`), public, no private dependency or credential needed to read the source
**Platform baseline:** `xtool 4af76c8807293861beb9fe948b781477ec3d35bf`, `x86sim 0b82626e615b3f3547b6d52e8d2c9a41e78e8391`, `metal2vulkan e6a538c6b`, `ui-test-actions eb4aa1116513de6228b23a599782a7a2c2e16f41`, Xcode `27.2 / 27B52`, iOS Simulator `24B8117`, Swift `6.4.3`, LLVM/Clang `20`, free `ubuntu-24.04` GitHub-hosted runner
**CI runs:** [qualify-09-vlc-ios #47725774628](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47725774628) (first Phase A push) and [#47726213496](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726213496) (final report commit) — both `preflight` + `phase-a` green; `build`/`runtime` skipped by design because the SDK secrets are absent.

---

## 1. Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | **BLOCKED** | Two independent blockers: (1) the Apple SDK cannot be provisioned because `QUALIFICATION_COMPONENT_AGE_IDENTITY` and `IOS_LINUX_GHCR_TOKEN` are not configured in `p2pKit/fb3cbgcbnf`; (2) structurally, `VLC-iOS` is a CocoaPods `.xcworkspace`/`.xcodeproj` app with a prefix header and 13 script phases — there is no Linux build entry point (`xcodebuild` absent, no `Package.swift`), and the pinned `xtool` manifest schema cannot express the project faithfully. |
| **Runtime** | **NOT EVALUATED** | No `.app` was produced, so `x86sim` install/launch/lifecycle could not be exercised. |
| **Feature** | **STATICALLY ASSESSED, NOT RUNTIME-VERIFIED** | Complete source-level inventory of the multimedia path, playback controls, seeking, subtitles, local files, streaming and renderers; every runtime checkpoint is defined but unexecuted. |
| **Overall** | **BLOCKED (no defect confirmed, no issue filed)** | VLC for iOS cannot be qualified on this baseline until the Apple SDK is provisioned **and** a supported build entry point exists for CocoaPods/Xcode projects. |

No platform defect was filed: `BASELINE.md` §6 requires a reproduced failure with logs and an identified responsible component, and no build ever reached a runnable state.

---

## 2. What actually ran

Everything below executed on GitHub-hosted `ubuntu-24.04` in the pinned environment; **no local builds, tests or simulators** were run, per campaign policy.

| Job | Result | Evidence |
|---|---|---|
| `preflight` | success, 3–5 s | secret/variable presence table; missing: `QUALIFICATION_COMPONENT_AGE_IDENTITY`, `IOS_LINUX_GHCR_TOKEN` |
| `phase-a` | success, 30–36 s (two runs) | pinned checkout verified (`7d44018e…`), static audit, VLCKit artifact probe, 10 ffmpeg fixtures with verified checksums, driver self-check |
| `build` | **skipped** (`needs.preflight.outputs.sdk_secrets == 'true'` was false) | — |
| `runtime` | **skipped** (`needs.build.outputs.app_ready == 'true'` was false) | — |

Artifact: `vlc-ios-phase-a` (`phase-a-audit.json`, `vlckit-artifact-probe.json`, `uitest-self-check.json`, `fixtures/`).

---

## 3. Phase A — source and feature inspection

### 3.1 Shape of the project (verified at the pinned SHA)

| Item | Value |
|---|---|
| Tracked files | 2 213 |
| Swift / Objective-C / headers | 267 / 218 / 228 (0 `.mm`, 0 `.c`) |
| Storyboards / XIBs | 2 / 33 |
| Localizations | 113 `.lproj`, 387 `.strings`, 25 MB `Resources/` |
| Asset catalogs | 5 trees |
| Native targets | 10 — apps: `VLC-iOS`, `VLC-iOS-no-watch`, `VLC-tvOS`, `VLC-watchOS`, `VLC-visionOS`; extensions: `VLC-ShareExtension`, `MediaLibraryWidgetExtension`, `TopShelf`; tests: `VLC-iOSTests`, `VLC-iOSUITests`, `VLC-iOS-Screenshots` |
| Build system | `VLC.xcworkspace` (+ `Pods/Pods.xcodeproj`), `VLC.xcodeproj`, CocoaPods 1.16.2, SwiftPM |
| Script build phases | 13 (`Generate Localized Strings`, `Run SwiftLint`, 4 × `[CP]`, `Embed Watch Content`, `Embed Foundation Extensions`, `Embed ExtensionKit Extensions`) |
| Deployment target | iOS 15.0 |
| Bundle id | `com.example.vlc-ios` |

### 3.2 The multimedia engine is a closed binary

`VLC-iOS` consumes **VLCKit 4.0.0-a27** as a SwiftPM `binaryTarget`
(`b6c74182c7b73b497b0072ac6730a290508881ec`). Instead of downloading the 946 MB archive,
`scripts/probe-vlckit.py` read its ZIP central directory and the simulator slice's Mach-O
load commands over HTTP range requests (`evidence/vlckit-artifact-probe.json`):

| Property | Value |
|---|---|
| Archive | 946 104 876 bytes, 3.04 GB uncompressed, 991 entries |
| Slices | `ios-arm64`, `ios-arm64_x86_64-simulator`, tvOS/watchOS/visionOS/macOS |
| Simulator slice | fat **x86_64 + arm64**; `MH_DYLIB`; 103.5 MB; `LC_BUILD_VERSION` = iOSSimulator, **minos 15.0.0**, SDK 26.2.0 |
| Linked frameworks | `AVFoundation`, `AVKit`, `VideoToolbox`, `CoreMedia`, `CoreVideo`, `AudioToolbox`, `AVFAudio`, `OpenGLES`, `Metal`, `CoreImage`, `CoreText`, `CoreGraphics`, `QuartzCore`, `CFNetwork`, `Security`, `UIKit` |
| Second engine | VLCMediaLibraryKit 0.15.0-b4 (`c02223bb…`) for the SQLite media library |

Consequence: decode (`VideoToolbox`/avcodec inside the blob), audio output
(`AudioToolbox`/`AVFAudio` AudioUnits) and video output (`OpenGLES` **or** `Metal`) all depend
on the emulated simulator implementing these subsystems — they cannot be compiled or
substituted in this repository.

### 3.3 Feature areas inventoried

* **Playback** — `VLCPlaybackService.m` (2 982 lines) façade over `VLCMediaPlayer`/`VLCMediaListPlayer`; video UI in `VideoPlayerViewController.swift` (2 258 lines) with scrub bar, speed, sleep timer, A-B repeat, bookmarks, equalizer (`VLCAudioEqualizer`), video filters (`VLCAdjustFilter`), audio/subtitle delay, PiP, external display.
* **Seeking** — `seekBy`, `position`, deferred position restore, scrub bar accessibility id `videoPlayerScrubBar`.
* **Subtitles** — text-track enumeration/selection (`textTracks`), external subtitle injection via `kVLCSettingSubtitlesFilePath`, OpenSubtitles/OSO fetchers, per-media delay persistence.
* **Local files** — `UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`, document picker, share extension, library scan; files land in the app container `Documents/`.
* **Streaming** — HTTP(S)/HLS/DASH, RTSP, MMS, RTMP, UDP/RTP, SMB, SFTP, FTP via URL schemes and "Open network stream"; UPnP/DLNA/Plex/SMB browsing; downloads.
* **Renderers** — `VLCRendererDiscovererManager` enumerates `VLCRendererDiscoverer.list()` (Chromecast + UPnP) and only starts when `NWPathMonitor` reports `.wifi`/`.wiredEthernet` with a gateway.
* **Wi-Fi sharing** — embedded `CocoaHTTPServer` upload page, QR code, WebSocket player control.
* **Platform surfaces** — App Intents (12 files), WidgetKit extension, CarPlay scene, AlarmKit radio alarm, LocalAuthentication passcode gate, `MPRemoteCommandCenter`/`MPNowPlayingInfoCenter`.

Full detail, file references and a 14-row feature matrix (F-01…F-14) are in
[`PHASE-A-FEATURE-INVENTORY.md`](./PHASE-A-FEATURE-INVENTORY.md).

---

## 4. Build verdict — BLOCKED

### 4.1 Blocker 1: the Apple SDK cannot be provisioned (primary, immediate)

`gh secret list -R p2pKit/fb3cbgcbnf` is **empty**; only
`vars.QUALIFICATION_COMPONENT_REGISTRY_REF` is set
(`ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`).

Without these two repository secrets nothing can compile for Apple:

```
QUALIFICATION_COMPONENT_AGE_IDENTITY   # age identity that decrypts the Xcode 27.2 OCI package
IOS_LINUX_GHCR_TOKEN                   # read:packages on ghcr.io/ios-linux
```

The failure points are explicit in the shared provisioners:
`shared/provision-baseline.sh` line 34 (`: "${GH_TOKEN:?…}"`) and
`shared/setup/receive-xcode-registry.sh` line 6 (`: "${PACKAGE_AGE_IDENTITY:?…}"`).
The workflow therefore detects the condition in `preflight`, runs the entire Phase A
evidence path, and skips `build`/`runtime` with a warning annotation instead of failing
opaquely. This is the exact prerequisite to unblock: **provision those two secrets.**

### 4.2 Blocker 2: no Linux build entry point (structural, survives secrets)

Even with the SDK provisioned, `VLC-iOS` has nothing for Linux to build:

* **No `Package.swift`** anywhere in the tree — `xtool dev build` has no graph to plan.
* **`xcodebuild` does not exist on Linux**, and the project's only entry point is
  `xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS …` (exactly what upstream's
  `Buildsystem/gitlab-ci.yml` runs on macOS runners).
* **CocoaPods integration is mandatory**: 7 pods + 8 transitive, `use_modular_headers!`, a
  `post_install` hook rewriting `ARCHS`/`ARCHS`/`SUPPORTED_PLATFORMS`, and `[CP]` script
  phases wired into the app target through `Pods/Pods.xcodeproj` (generated, `.gitignore`d).
* **Prefix header** `Sources/Headers/VLC-iOS-Prefix-Header.pch` plus a bridging header and
  `gnu++20`/`libc++`/`GCC_ENABLE_CPP_EXCEPTIONS` per configuration.
* **Six SwiftPM source packages** (`CocoaHTTPServer`, `InAppSettingsKit`, `GRKArrayDiff`,
  `MarqueeLabel`, `OBSlider`, `XKKeychain`, `pCloudSDKSwift`) resolved by `xcodebuild`'s
  SwiftPM integration, plus VLCKit/VLCMediaLibraryKit binary packages.
* **113 localizations**, 892 asset entries, 33 XIBs, 3 embedded extensions, WatchKit and
  ExtensionKit embedding, `AppIntents` metadata, and two XCTest bundles with test hosts.

**External-manifest feasibility (pinned `xtool` v2 schema, verified field by field in
`Sources/PackLib/PackSchema.swift`):** the schema can express sources, asset catalogs,
storyboards, strings, Info.plist, entitlements, prebuilt `.xcframework`s and a shallow
`extensions[]` list — but it has **no** field for a prefix header, per-configuration
Objective-C/C++ settings, CocoaPods products, SwiftPM source packages, script phases, WatchKit
embedding, or XCTest hosts. `Sources/PackLib/XcodePacker.swift` only *generates* a throwaway
project from a SwiftPM plan (host-side); it never consumes an existing `project.pbxproj`.

Therefore a faithful Linux build would require re-describing an 812 KB project while
inventing replacements for the PCH, the pods and the script phases — i.e. modifying
app-owned build configuration, which the campaign forbids. The honest classification is
**blocked by unsupported build system**, not "failed build". The annotated record is
[`manifests/xtool-09-vlc-ios.yml`](./manifests/xtool-09-vlc-ios.yml) (explicitly marked
non-runnable; it was never executed and no claim of success is made anywhere).

### 4.3 Disk budget (recorded for whoever unblocks this)

0.95 GB VLCKit zip → ~3.0 GB extracted; multi-GB decrypted Xcode store; ~0.4 GB CocoaPods;
on the runtime phase the simulator needs ~27 GB steady / ~45 GB peak, which the hosted
runner's ~14 GB root filesystem cannot hold (`x86sim` docs: "on GitHub's hosted runners
`/mnt` has the room, the home directory does not"). The workflow therefore puts simulator
data on `/mnt` (`X86SIM_DATA=/mnt/x86sim`).

---

## 5. Runtime verdict — NOT EVALUATED

No `.app` exists, so `x86sim` install/launch/lifecycle, UITA interaction, and the 1x/2x
performance runs could not be performed. The workflow's `runtime` job is written and gated on
`build.outputs.app_ready`, so it will run unchanged once a `.app` is produced.

Six runtime checkpoints were derived from the source and linkage evidence and are pre-registered
so that results (when obtainable) are attributable:

| ID | Risk | How it will be decided |
|---|---|---|
| R-01 | `UIRequiredDeviceCapabilities = ['armv7']` in `Resources/iOS/Info.plist` may make an emulated arm64/x86_64 install fail | `x86sim install` result + install log |
| R-02 | Video output needs OpenGL ES or Metal (`VLCKit` links both); `metal2vulkan`/lavapipe must serve VLC's vout | first frame non-black at 1x and 2x, plus vout log lines |
| R-03 | Audio output uses AudioToolbox/AVFAudio AudioUnits, not `AVAudioPlayer` | AudioUnit initialisation in log; non-zero audio timeline |
| R-04 | `NWPathMonitor` must report `.wifi`/`.wiredEthernet`; otherwise renderer discovery silently never starts | renderer button state + `VLCRendererDiscoverer` log lines |
| R-05 | `NSLocalNetworkUsageDescription` triggers the local-network prompt before discovery works | UITA alert handling on first launch |
| R-06 | 27 GB runtime + 1 GB VLCKit on a 14 GB root filesystem | `df` before/after; data dir on `/mnt` |

These are **pre-registered expectations, not findings**. None is claimed as a platform defect.

---

## 6. Feature verdict — statically assessed, not runtime-verified

| Feature under test | Static assessment | Runtime status |
|---|---|---|
| F-01 Launch + tab UI | Standard UIKit scene manifest (`VLCAppSceneDelegate`, CarPlay/external-display roles) | not run |
| F-02 H.264/AAC decode + display | VideoToolbox + GL/Metal inside VLCKit | not run |
| F-03 HEVC decode | same path, `hvc1` fixture ready | not run |
| F-04 VP9/WebM software decode | CPU-bound avcodec inside VLCKit; heaviest at 2x | not run |
| F-05 Multi-track MKV | `textTracks`/`videoTracks`/`audioTracks` selection present | not run |
| F-06 Play/pause | accessibility id `playPause` | not run |
| F-07 Seeking | `seekBy`/`position` + `videoPlayerScrubBar` | not run |
| F-08 Subtitles | text tracks, external SRT injection, OpenSubtitles fetchers (network) | not run |
| F-09 Local files | `UIFileSharingEnabled` + Documents scan; driver copies fixtures into the container | not run |
| F-10 Local HTTP stream | URL schemes + `VLCMedia(url:)`; loopback server in the driver | not run |
| F-11 Audio-only (FLAC/MP3) | audio player UI + `MPNowPlayingInfoCenter`, background mode `audio` | not run |
| F-12 Renderer discovery | `VLCRendererDiscoverer` gated on network path type (R-04) | not run |
| F-13 Wi-Fi sharing server | embedded CocoaHTTPServer + QR + WebSocket | not run |
| F-14 Lifecycle | background audio/fetch/processing declared | not run |

Delivered test assets for these rows: `scripts/make-media-fixtures.sh` (real run produced
6 s H.264 522 KB, HEVC 383 KB, VP9 370 KB, multi-track MKV 512 KB, FLAC/MP3/WAV, SRTs — all
checksummed and ≤ 2 MB) and `scripts/uitest-vlc-ios.py` (UITA + `x86sim` driver covering
launch, local-file playback, position advance, pause/resume, track panel, subtitles, stream
server, lifecycle probe; action names are discovered from `capabilities` rather than assumed).

---

## 7. Issue filing — none

All six `BASELINE.md` criteria were applied and none can be satisfied:

1. **Reliably reproduced** — nothing failed that belongs to the platform; no build was attempted to completion.
2. **Relevant logs** — the only logs are "SDK secrets missing" (a campaign configuration state, not a platform bug) and static analysis.
3. **App-side/harness errors ruled out** — n/a.
4. **Compared with baseline/minimal repro** — n/a.
5. **Responsible component identified** — none of `xtool`, `x86sim`, `metal2vulkan`, `ui-test-actions` produced a failure.
6. **Duplicate check** — performed (`gh issue list -R p2pKit/fb3cbgcbnf`), but vacuous without a confirmed defect.

The `xcodebuild`-less build system is a **documented platform limitation** in `BASELINE.md` §4
("`.xcodeproj`/`.xcworkspace` projects require … OR must be honestly documented as blocked"), not
a defect to report.

---

## 8. Reproduce / continue

```bash
# Phase A only (no secrets needed; runs in CI on push to agent-09-vlc-ios)
gh workflow run qualify-09-vlc-ios --ref agent-09-vlc-ios     # after the file is on the default branch
gh run watch

# local inspection (no builds, no simulator)
bash apps/09-vlc-ios/scripts/audit-static.sh <clean vlc-ios checkout> evidence/phase-a-audit.json
python3 apps/09-vlc-ios/scripts/probe-vlckit.py --output evidence/vlckit-artifact-probe.json
bash apps/09-vlc-ios/scripts/make-media-fixtures.sh evidence/fixtures
```

**To move past BLOCKED:**

1. Add the two repository secrets (`QUALIFICATION_COMPONENT_AGE_IDENTITY`, `IOS_LINUX_GHCR_TOKEN`) — the `build` job then runs, provisions pinned `xtool` + the slim Apple SDK, and records xcodebuild/Pod/`xtool` attempts as evidence.
2. Provide a supported build entry point for CocoaPods/Xcode-project apps (real `project.pbxproj` + CocoaPods support in `xtool`, or an upstream `Package.swift`). Without it, expectation is a documented structural block rather than a `.app`.
3. On the first `.app`, the `runtime` job and `scripts/uitest-vlc-ios.py` execute the F-01…F-14 matrix unchanged at 1x, then 2x for R-02/R-06 measurements.

---

## Appendix A — evidence files

| File | Content |
|---|---|
| `evidence/phase-a-audit.json` | pinned SHA, structural checks, counts, targets, dependency pins |
| `evidence/vlckit-4.0.0-a27-probe.json`, `evidence/vlckit-artifact-probe.json` | VLCKit artifact size, slices, fat header, `LC_BUILD_VERSION`, dylib list |
| `evidence/fixtures/` (CI artifact) | generated media + `SHA256SUMS` + `fixture-report.txt` |
| `evidence/uitest-self-check.json` | driver contract check (11 accessibility ids, fixtures present) |
| `checkpoint.json` | machine-readable phase state, risks, verdicts |
| CI run `47725774628` | `preflight` + `phase-a` logs and the `vlc-ios-phase-a` artifact |

## Appendix B — pinned inputs used for every claim

* Application: `videolan/vlc-ios` @ `7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
* VLCKit: `4.0.0-a27` / `b6c74182c7b73b497b0072ac6730a290508881ec`, artifact
  `VLCKit-4.0-20261203-1741.zip` (`sha256 0b64fb30…`), probed read-only
* `xtool` schema: `ios-linux/xtool@4af76c88` `Sources/PackLib/PackSchema.swift`,
  `Planner.swift`, `XcodePacker.swift`, `OriginalHostCompiler.swift`
* `x86sim` CI contract: `ios-linux/x86sim@0b82626e6` `docs/CI.md`, `docs/USAGE.md`
* `ui-test-actions@eb4aa111…`: `docs/clients.md` verb surface, `examples/ios.yml`
