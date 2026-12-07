# VLC for iOS — Phase A Feature Inventory

**Application:** VLC for iOS (`https://github.com/videolan/vlc-ios`, official mirror of `code.videolan.org/videolan/vlc-ios`)
**Pinned revision:** `7d44018ecc91962a4a46e0cdc0703bfe518b7ce5` (`master`, fetched 2026-12-07)
**License:** GPLv2-or-later / MPLv2 dual (`COPYING`), public repository, no private dependency or secret required to *read* the source.
**App version in tree:** `MARKETING_VERSION = 4.0.0`, `CURRENT_PROJECT_VERSION` between `715` and `735` per target.
**Bundle identity:** `com.example.vlc-ios` (`BUNDLE_IDENTIFIER_PREFIX=com.example` in `Buildsystem/SharedConfig.xcconfig`), app group `group.com.example.vlc-ios`.
**Deployment target:** iOS 15.0 (also tvOS 15 / watchOS 8 / visionOS 1 via the same project).

This file is the Phase A (source & feature inspection) artifact. Every claim below is
traceable to a path at the pinned revision.

---

## 1. Repository shape

| Measure | Value | Evidence |
|---|---|---|
| Tracked files | 2 213 | `git ls-files | wc -l` |
| Swift sources | 267 | `git ls-files '*.swift'` |
| Objective-C sources | 218 `.m` (0 `.mm`, 0 `.c`) | `git ls-files '*.m'` |
| Headers | 228 `.h` | `git ls-files '*.h'` |
| Storyboards / XIBs | 2 / 33 | `git ls-files '*.storyboard' '*.xib'` |
| Localizations | 113 `.lproj`, 387 `.strings`, 25 MB of `Resources/` | `Resources/` |
| Asset catalogs | 5 `.xcassets` trees (892 asset entries) | `find -name '*.xcassets'` |
| Build system | `VLC.xcworkspace` + `VLC.xcodeproj` + CocoaPods 1.16.2 + SwiftPM | `VLC.xcworkspace/contents.xcworkspacedata`, `Podfile`, `Package.resolved` |
| Native targets | 10 (5 app, 3 extension, 2 test bundles) | `project.pbxproj` `PBXNativeTarget` |

### Native targets (from `project.pbxproj`)

| Target | Product type | Notes |
|---|---|---|
| `VLC-iOS` | application | Main iOS app, embeds watch app + share/widget extensions |
| `VLC-iOS-no-watch` | application | Same app without the watch bundle (used for CI/local builds) |
| `VLC-tvOS` | application | tvOS client, embeds `TopShelf` |
| `VLC-watchOS` | application | watchOS app |
| `VLC-visionOS` | application | visionOS client |
| `VLC-ShareExtension` | app-extension | Share sheet target |
| `MediaLibraryWidgetExtension` | app-extension | WidgetKit extension |
| `TopShelf` | app-extension | tvOS Top Shelf |
| `VLC-iOSTests` | unit-test bundle | `Buildsystem/Testing/Unit/*` |
| `VLC-iOSUITests` | ui-testing bundle | `Buildsystem/Testing/UI/*` |
| `VLC-iOS-Screenshots` | ui-testing bundle | Fastlane screenshot automation |

Build phases per app target: `Sources`, `Frameworks`, `Resources`, plus *script* phases
`Generate Localized Strings` (`python3 Buildsystem/tools/update_strings.py`), `Run SwiftLint
Script` (`swiftlint --config Buildsystem/swiftlint.yml`), `[CP] Check Pods Manifest.lock`,
`[CP] Copy Pods Resources`, `Embed Watch Content`, `Embed Foundation Extensions`,
`Embed ExtensionKit Extensions` — 13 `PBXShellScriptBuildPhase` objects in total.

---

## 2. Dependency graph (the part that matters for a Linux build)

### 2.1 VLCKit 4.0.0-a27 — binary SwiftPM package (the multimedia engine)

`VLC.xcodeproj/project.pbxproj` pins `XCRemoteSwiftPackageReference "VLCKit"` →
`https://code.videolan.org/videolan/VLCKit.git`, `exactVersion 4.0.0-a27`;
`VLC.xcworkspace/xcshareddata/swiftpm/Package.resolved` pins revision
`b6c74182c7b73b497b0072ac6730a290508881ec`.

VLCKit's own `Package.swift` at that tag declares a **single `binaryTarget`**:

```
url: https://download.videolan.org/cocoapods/unstable/VLCKit-4.0-20261203-1741.zip
checksum: 0b64fb3008c1a4d8d8733d96e3ac726522fc814a4f026a0b1ac94bbd7bb4533d
platforms: iOS 15, macOS 12, tvOS 15, watchOS 8, visionOS 1
```

Machine-probed properties of that artifact (see
`evidence/vlckit-4.0.0-a27-probe.json`, produced by `scripts/probe-vlckit.py` using HTTP
range requests only — the 946 MB zip is never downloaded):

| Property | Value |
|---|---|
| ZIP size | 946 104 876 bytes (0.95 GB); 3.04 GB uncompressed |
| xcframework slices | `ios-arm64`, `ios-arm64_x86_64-simulator`, `tvos-*`, `watchos-*`, `xros-*`, `macos-arm64_x86_64` |
| Simulator slice | fat Mach-O with **x86_64 + arm64** (both present, so an x86_64 emulated simulator is architecturally supported) |
| `LC_BUILD_VERSION` | platform `iOSSimulator`, `minos 15.0.0`, SDK `26.2.0` |
| Simulator binary size | 103.5 MB uncompressed (43.4 MB compressed); single dylib, no loadable plugin `.dylib`s inside the slice |
| Linked Apple frameworks | `AVFoundation`, `AVKit`, `VideoToolbox`, `CoreMedia`, `CoreVideo`, `AudioToolbox`, `AVFAudio`, `OpenGLES`, `Metal`, `CoreImage`, `CoreText`, `CoreGraphics`, `QuartzCore`, `CFNetwork`, `Security`, `UIKit`, plus `libc++`, `libbz2`, `libiconv`, `libobjc`, `libSystem` |

**Consequence for qualification:** VLC's decode and display path is *entirely* inside this
binary blob. Playback requires, at minimum, working `VideoToolbox` (H.264/HEVC hardware
decode), `AudioToolbox`/`AVFAudio` (audio output units), `CoreMedia`/`CoreVideo`
(`CVPixelBuffer` / `IOSurface`), and a video output that goes through **OpenGL ES** or
**Metal**. Those are exactly the subsystems an emulated Linux simulator is most likely to
get wrong, and they cannot be compiled from source in this repository.

### 2.2 VLCMediaLibraryKit 0.15.0-b4

`Package.resolved` pin `c02223bbc717afbcfbf210480bf9729f20d45543`; used by 8 Swift files
(`import VLCMediaLibraryKit`) for the SQLite-backed media library (`VLCMLMedia`,
`VLCMLPlaylist`, `VLCMLAlbum`, …). Second binary/derived Swift package.

### 2.3 Other SwiftPM packages (source packages)

`CocoaHTTPServer` (Wi-Fi upload server), `InAppSettingsKit`, `GRKArrayDiff`, `MarqueeLabel`,
`OBSlider`, `XKKeychain`, `pCloudSDKSwift`. These compile from source but are resolved by
SwiftPM through `xcodebuild`.

### 2.4 CocoaPods (`Podfile`, lock 1.16.2) — cloud storage logins

`GoogleAPIClientForREST/Drive 4.2`, `GoogleSignIn 9.2`, `GTMAppAuth 5.0`, `ADAL 1.2.10`
(git, `code.videolan.org`), `OneDriveSDK 1.3.0` (git), `ObjectiveDropboxOfficial 7.4.2`,
`box-ios-sdk-v2 1.2.3` (git fork), plus transitive `AppAuth`, `AppCheckCore`,
`GTMSessionFetcher`, `Promises*`, `RecaptchaInterop`, `Base32`. `use_modular_headers!`,
`inhibit_all_warnings!`, a `post_install` hook that rewrites `ARCHS`, `SUPPORTED_PLATFORMS`,
`IPHONEOS_DEPLOYMENT_TARGET=15.0`, `CLANG_CXX_LIBRARY=libc++` for every Pods target.
CocoaPods integration exists **only** as `Pods/Pods.xcodeproj` + `[CP]` script phases
referenced from `VLC.xcworkspace`; `Pods/` is `.gitignore`d.

---

## 3. Feature inventory by qualification focus area

### 3.1 Playback engine and controls — `Sources/Playback/` (80 files)

* `VLCPlaybackService.m` (2 982 lines) is the single playback façade over `VLCMediaPlayer`
  and `VLCMediaListPlayer`: `playMedia`, `togglePlayPause`, `stopPlayback`, `setPlaybackRate`
  (clamped `kVLCPlaybackRateMinimum…Maximum`), `seekBy`, `position`, `remainingTime`,
  `mediaPlayerState`, `currentVideoPlaybackOptions`, `-setVideoOutputView:` (drawable is a
  plain `UIView`, `_actualVideoOutputView`), audio/subtitle delay in milliseconds
  (`currentAudioPlaybackDelay`, `setSubtitleDelay:`).
* `VideoPlayerViewController.swift` (2 258 lines) — the video UI: scrub bar
  (`videoPlayerScrubBar` accessibility id), play/pause (`playPause`), more options
  (`moreOptions`), close (`closePlayback`), brightness/volume gestures, PiP, external
  display, playback speed, sleep timer, A-B repeat, bookmarks, equalizer, video filters
  (`VLCAdjustFilter`), playback delay panel.
* `AudioPlayerViewController.swift` + `MiniPlayer-iOS` — audio-only UI, mini player.
* `VLCPlayerDisplayController.m`, `PictureInPictureMediaController.swift`,
  `VLCExternalDisplayController.m` (external display scenes).
* `VLCRemoteControlService.m` — `MPRemoteCommandCenter` / `MPNowPlayingInfoCenter`
  integration (lock screen, headphones, CarPlay now-playing).
* `GameControllerManager.swift` — MFi/gamepad input.
* `VLCRendererDiscovererManager.swift` — **renderer/casting**: enumerates
  `VLCRendererDiscoverer.list()` (Chromecast + UPnP per VLCKit module bank), starts
  discoverers only when `NWPathMonitor` reports `.wifi`/`.wiredEthernet` and a non-empty
  gateway list, and assigns `playbackController.renderer`.

### 3.2 Tracks, subtitles, metadata — `Sources/Playback/Subtitles Downloading/`, `OS Integration/`

* Text/audio/video track enumeration and selection through `[_mediaPlayer textTracks]`,
  `videoTracks`, `audioTracks`, plus a "download subtitles" row (`return textTracks.count + 3`).
* External subtitle injection via media option `kVLCSettingSubtitlesFilePath`
  (`addOptions:@{kVLCSettingSubtitlesFilePath: subtitleURL.absoluteString}`).
* Online subtitle search: `VLCOpenSubtitlesDownloader.m` (OpenSubtitles XML-RPC/HTTP),
  `VLCOSOFetcher.m` (OpenSubtitles.org legacy fetcher); both perform network requests and
  hash the media file to match subtitles.
* Subtitle/audio delay persisted per media in the media library
  (`VLCMLMetadataTypeSubtitleDelay`, `…AudioDelay`).

### 3.3 Local media and file exchange

* `Resources/iOS/Info.plist`: `UIFileSharingEnabled = true`,
  `LSSupportsOpeningDocumentsInPlace = true`, background modes `audio`, `fetch`,
  `processing`, `NSAppTransportSecurity.NSAllowsArbitraryLoads = true`.
* Document-based import: `Sources/Cloud/Document Picker`, share extension
  (`Sources/ShareExtension`), iTunes/Finder file sharing, drag & drop
  (`Sources/Extensions/UIKit`).
* Library scanning of the app container via VLCMediaLibraryKit; thumbnails cache
  (`Sources/Helpers/Thumbnail Cache`).
* ⚠ `UIRequiredDeviceCapabilities = ['armv7']` is still declared for a modern arm64-only
  app. Whether an emulated simulator enforces this capability at install time is a
  first-class checkpoint for the runtime phase (see `checkpoint.json` → `R-01`).

### 3.4 Streaming and network sources — `Sources/Network/` (173 files)

* "Open network stream" (`Sources/Network/Open Network Stream`) for arbitrary URLs:
  HTTP(S), HLS, DASH, RTSP, MMS, RTMP, UDP/RTP, SMB, SFTP, FTP — mirrored in
  `CFBundleURLTypes` (`rtsp`, `mms`, `mmsh`, `udp`, `rtp`, `rtmp`, `sftp`, `ftp`, `smb`,
  `vlc`, `vlc-x-callback`).
* Local network discovery: UPnP/DLNA (`VLCLocalNetworkServiceBrowserUPnP`), Plex, SMB,
  SFTP, FTP, NFS browsers built on libvlc media discoverers; Bonjour services
  `_googlecast._tcp`, `_smb._tcp`, `_http._tcp`, `_plexmediasvr._tcp`, … declared in
  `NSBonjourServices` with `NSLocalNetworkUsageDescription`.
* Downloads: `VLCMediaFileDownloader.m`, `VLCSubscriptionCacher.m` (podcast feeds).

### 3.5 Wi-Fi sharing / remote control — `Sources/WiFi Sharing/` (11 files)

* `VLCHTTPUploaderController.m` + `VLCHTTPUploaderController` start an embedded HTTP server
  on the LAN (CocoaHTTPServer) serving an upload web page, plus a QR code
  (`VLCQRCodeGenerator.m`) and a WebSocket endpoint (`VLCPlayerControlWebSocket.m`) that can
  drive playback from a browser.

### 3.6 Platform integration surfaces

| Surface | Location | Qualification relevance |
|---|---|---|
| App Intents / App Shortcuts | 12 Swift files (`import AppIntents`, e.g. `PlayPauseIntent.swift`, `VideoIntents.swift`, `AppShortcuts.swift`) | Intents metadata extraction at build time; shortcut registration at runtime |
| WidgetKit | `MediaLibraryWidget/`, `MediaLibraryWidgetExtension` | Extension embedding + app-group container |
| CarPlay | `Sources/CarPlay`, `CPTemplateApplicationScene` | Scene role in `Info.plist` |
| AlarmKit | `Sources/Network/Radio/VLCRadioAlarmService.swift` | New OS-only framework |
| LocalAuthentication | passcode / Face ID gate (`kVLCSettingPasscodeEnableBiometricAuth`) | Biometrics unavailable in emulation |
| CoreSpotlight, WatchConnectivity, WatchKit | indexing, watch remote | |
| Photos/PhotosUI, MediaPlayer, AVFoundation/AVKit | metadata, system player bridges | |
| External display scenes | `UIWindowSceneSessionRoleExternalDisplay[NonInteractive]` | |

### 3.7 Existing automated tests (app-owned, read-only)

* Unit: `PlaylistExpansionTests.m` (565 lines), `GoogleDriveShortcutTests.m`,
  `PreferenceSettingTests.swift` (+ `PreferenceSettingTestsSuccess.plist`),
  `URLHandlerTests.swift`.
* UI: `VLCTestMenu.swift` (tab navigation + cloud/local-network sheets), `TestHelper.swift`,
  `XCUIElement+Helpers.swift`; `VLCScreenshots`/`take-screenshots.sh` for Fastlane.
* Accessibility identifiers that a UI-test driver can rely on
  (`Sources/Helpers/VLCAccessibilityIdentifier.swift`): `video`, `audio`, `songs`,
  `artists`, `albums`, `genres`, `folders`, `mediaCell`, `playlist`, `podcasts`,
  `localNetwork`, `onAir`, `settings`, `local`, `cloud`, `stream`, `downloads`, `favorite`,
  `playPause`, `videoPlayerScrubBar`, `moreOptions`, `closePlayback`, `done`, `addServer`.

---

## 4. Feature matrix targeted for Phases C–E

| # | Capability under test | Fixture / driver | Pass condition |
|---|---|---|---|
| F-01 | Launch + first-run UI | app launch, `settings` tab, `video` tab | App reaches tab bar; no dyld/framework error in log |
| F-02 | H.264/AAC MP4 decode + video output | `fixtures/h264_aac_480p.mp4` | `mediaPlayerState == playing`, position advances, non-black frame |
| F-03 | HEVC decode | `fixtures/hevc_aac_480p.mp4` | Same as F-02 (VideoToolbox path) |
| F-04 | VP9/WebM software decode | `fixtures/vp9_opus_webm.webm` | Same as F-02 (avcodec path, CPU) |
| F-05 | Multi-track MKV (2 audio + 2 subtitles) | `fixtures/multitrack.mkv` | Track selector lists 2 audio + 2 text tracks |
| F-06 | Playback controls | accessibility `playPause` | Pause freezes position, resume advances |
| F-07 | Seeking | scrub bar drag | Target within ±2 s; no stall > 3 s |
| F-08 | Subtitle rendering + external subtitle | `fixtures/multitrack.mkv`, `fixtures/external.srt` | Text track selected, delay control works, no crash |
| F-09 | Local file import/listing | copy fixtures into app container | Files appear under Video/`mediaCell`; playable |
| F-10 | Local HTTP stream | `python3 -m http.server` on loopback, open URL | Stream plays, seeks within buffered window |
| F-11 | Audio-only playback (background audio mode) | `fixtures/audio.flac`, `fixtures/audio.mp3` | Audio player UI, `MPNowPlayingInfoCenter` populated |
| F-12 | Renderer discovery | local network monitor + `VLCRendererDiscoverer` | Discoverers start without crash; graceful "no renderer" state (no Chromecast device in CI — absence is expected, crash is not) |
| F-13 | Wi-Fi sharing HTTP server | open Wi-Fi sharing screen | Server binds, QR shown; loopback GET returns upload page (best effort) |
| F-14 | Lifecycle stability | background/foreground, rotation, PiP toggle | No crash, playback resumes |

Fixtures are generated locally with `ffmpeg` (`scripts/make-media-fixtures.sh`) so no
external media service is contacted; all clips are ≤ 6 s, ≤ 1 MB, and synthesized or
public-domain.

---

## 5. Known platform-relevant risks identified during inspection

1. **Native multimedia stack is a closed binary.** No decodable source in-repo; any decode
   failure is either `x86sim` framework emulation or `VLCKit` itself — attribution requires
   the load-command/framework evidence in §2.1 plus simulator logs.
2. **Video output requires GL/Metal.** `VLCKit` links `OpenGLES` and `Metal`;
   `metal2vulkan`/lavapipe must serve both, and a CPU-only software rasteriser will be slow
   at 2x fidelity.
3. **Audio output requires AudioToolbox/AVFAudio AudioUnits**, not plain `AVAudioPlayer`.
4. **Renderer discovery gated on network path type** (`NWPathMonitor` must report
   `.wifi`/`.wiredEthernet`); an emulated NIC that reports `.other` silently disables
   Chromecast/UPnP discovery — a configuration artifact, not an app bug.
5. **`UIRequiredDeviceCapabilities = armv7`** may block `install` on emulated devices.
6. **`NSLocalNetworkUsageDescription`** triggers the iOS local-network permission prompt,
   which must be granted by the test driver for discovery features.
7. **Build side**: 946 MB binary package + 3 GB extraction, against a runner with ~14 GB on
   `/` and ~27 GB simulator runtime — disk planning is mandatory (see
   `BUILD-SYSTEM-AUDIT.md` §6).
