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
| **Build** | **PASS** — `** BUILD SUCCEEDED **` for `VLC-iOS-no-watch` (Debug, arm64 simulator); 168 MB bundle, installed and launched on the device (rc=0) | Real workspace build now compiles the whole project (**563 build commands, 473 `CompileC` objects, all 86 pod targets**) and stops in Interface Builder compilation: SweetPad `ibtool` rejects `displayP3` (`ios-linux/xtool#30` comment). |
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
| 47753843165, 47754386806 | *no script execution* | provisioner regression during the `xtool a2809ec34` rollout: died right after `xtool-x86_64.AppImage: OK` (since fixed by the runner pin `2aa80ec`) |
| **47759903293 / 47764001367** (pin `xtool d3a10c399`, `2aa80ec`) | **probe `.app` installed (rc=0) and launched (pid 3667); `#38` verified fixed** | probe aborts early with `SIGABRT` (§5); job exits 1 only in the runner's cleanup (`rm: cannot remove …/x86sim/cache/a64prefix-vlc09`, root-owned JIT cache) |
| **47991352499** (pin `x86sim a426d4fe99`, `xtool 280c93a8c`, runner `8c49bcf`) | **the application links**: `Ld …/VLC-iOS-no-watch.app/VLC-iOS-no-watch` succeeded and the app's own nibs are in the bundle; `--reference-external-strings-file` and `<webView>` errors are both gone | the normalizer's re-invocation drops the compile pair → `error: ibtool: --compile needs OUT.nib and IN.xib` in `[CP] Copy Pods Resources` (the final build step). Reported on #85 with the exact command and a fix suggestion. |
| **47986148089** (pin `xtool 280c93a8c` / OAM v1.5.0-x86sim.4, `x86sim 1cb644c6`) | **macros fixed**: `AudioEntities.swift` compiles, **0** macro errors; **984** object compilations, **21** `CompileXIB`, **8** `Ld` steps | last blocker is now `[CP] Copy Pods Resources`: `<webView>` in ADAL's iPad storyboard + `--reference-external-strings-file` rejected by the pinned `ibtool` → filed **#85** |
| **diag run 47981358649** (round 6, both macros live) | **fix identified**: R6c/R6d give `rc=0`, **0 errors, 0 warnings**; R6a (`@Property` on all) also `rc=0`. Passing variants share one property: **no `@AppIntents.EntityProperty` is injected on entity-typed stored properties** (`SongEntity.artists`, `SongEntity.album`, `AlbumEntity.artists`). R6b (explicit `EntityProperty`) and R6f (partial `@Property`) still fail; R6e proves plain `Sendable` is not the trigger | VLC never reads `$artists`/`$album` (scan: none) and its own `@Property` uses are all on primitives, so a type-driven skip is behaviour-preserving. |
| **diag run 47979191166** (round 5 micro-bisect) | minimal trigger refined: the two errors appear in **every** variant that keeps `@AppEntity` live *and* declares **any** conformance extension for the union — including an **empty body** (`extension AudioItem: _IntentValueRepresentable, AppUnionValue {}`); they vanish when `@AppEntity` is replaced by a manual extension | so the trigger is the mere co-existence of the union's conformance extension and the generated `@AppEntity` extensions in one file (a Swift conformance-lookup cycle), not the body, ordering, splitting or `Cases`. Manual variants' extra errors are noted as non-comparable. |
| **diag run 47977981042** (round 4 matrix) | **single trigger isolated**: `@UnionValue` in the same file. v1_full rc=1/2 errors; v1_emit_module rc=1/2; **v2 no-MediaIntents rc=1/2** (import innocent); **v3 no-UnionValue rc=0/0**; v4 reversed order rc=1/2 | union expansion requires entities to be `_IntentValue` (`asIntentValue` returns them) while entities get `_IntentValue` only via `AppEntity`→`AppValue`, creating a macro-order cycle that also breaks `EntityProperty`. Fix: emit a direct `_IntentValueRepresentable` witness per `@AppEntity` type. Repro kept as `evidence/repro-AppIntents-union-appentity.swift`. |
| **diag runs 47975477400 / 47976290210 / 47977048638** (no runtime, no xcodebuild) | **ground truth captured** for #58: SDK declares `AppValue : … _IntentValue …`, `AppEntity : AppValue`, `_IntentValueRepresentable : _IntentValue`, and `EntityProperty where Value.ValueType : _IntentValueRepresentable`; the `@AppEntity` expansion emits only `AppEntity` + `AssistantSchemaEntity`, never `_IntentValueRepresentable` | 3 repro shapes (plain / +defaultQuery / +custom init) all pass, so the trigger is structural (`IndexedEntity`/`@Property` or module context). Fix recommendation: emit `_IntentValueRepresentable` for `@AppEntity` types (additive, satisfies EntityProperty + Array/Optional wrappers). |
| **47971854299** (pin `xtool 488bc795 / OAM v1.5.0-x86sim.3`, `x86sim 1cb644c6`, runner `3462441`) | **`@UnionValue` fixed** (0 errors, was 4) | exactly 2 errors left, both `@AppEntity`: `EntityProperty` requires `_IntentValue` for `AlbumEntity` (`SongEntity.album: AlbumEntity?`) and `ArtistEntity` (`SongEntity/AlbumEntity.artists: [ArtistEntity]`). Interface check still shows both protocols declared. Reported on #58. |
| **47965660286** (pin `xtool 4ce75f63c / OAM v1.5.0-x86sim.2`, `x86sim e8e1e2a61`) | **resource blocker solved**: job completes in ~17 min and uploads with `-jobs 2`, `SWIFT_DRIVER_JOBS=2`, explicit modules off, `DEBUG_INFORMATION_FORMAT=dwarf`, single arch | 4 macro errors persist (`AudioItem`/`PlaylistOwner` lack `_IntentValue`; `EntityProperty` requires it for `AlbumEntity`/`ArtistEntity`). SDK interface declares both protocols and both macros, so the expansion is not synthesising the conformance — reported on #58 with the interface counts. |
| **47927762301** (pin `xtool 9944ec859`, `x86sim 92ccf0760/170f6313`, `actool 70171ac75`) | **asset catalogs green** (`#74` + `#61` verified: no crash, both `actool` phases complete for `Images.xcassets` + 3 `.icon` bundles, extension catalog too); build reaches Swift compilation | `@AppEntity`/`@UnionValue` expansion errors: `'init()' is unavailable`, `EntityProperty` requires `_IntentValue` (`AlbumEntity`, `ArtistEntity`), `AudioItem`/`PlaylistOwner` missing `_IntentValueRepresentable` — reported on #58 |
| **47913956875** (pin `xtool 9944ec859`, `x86sim d4bf17790`) | `build_variant=default`, **zero Icon Composer / asset-symbol / macro errors** | `actool` now aborts later with `Fatal error: … PNG.PNG.LexingError.invalidSignature([56,66,80,83,0,1,0,0])`: the application ships `Resources/iOS/Images.xcassets/MovieController/MiniPlayer/playNextInQueue.imageset/playNextInQueue@2x.png` whose bytes are **8BPS (Photoshop)**, not PNG. Filed **#74** (per-asset diagnostic + format sniffing); an app-side asset bug that macOS actool tolerates. |
| **47900814429** (pin `xtool f2b975aa7`, `x86sim be371ece5`) | **Icon Composer fixed** (`build_variant=default`, zero `Icon Composer` errors) and **`AppIntentsMacros` now loads** (19 references) | one error left: `keyword 'repeat' cannot be used as an identifier here` — macro-generated code fails to escape VLC's ``case `repeat` `` (`AudioIntents.swift`); reported on #58 |
| **47832372503** (pin `xtool 138ac0b76`, `x86sim 506cdeb8a`) | default build still fails on `VLC26.icon` (`unsupported Icon Composer fill "automatic"`), although the fix is in the pinned toolchain | **root cause found**: `xcodebuild` executes `DerivedData/…/SweetPad/Tools/3431e045868cd24b/actool`, not the provisioned `$ACTOOL_BIN`, so the native fix is not in the binary that runs (reported on #55). With icons excluded, Swift compilation reaches `AudioEntities.swift` and stops on App Intents macros (**#58**). |
| **47817933318 / 47822085970** (pin `x86sim 7a134e6e1`) | **PR #64 and #65 verified**: `ibtool_retries=7`, `compilexib=21`, **`ibtool_first_attempt_errors=0`**, **`swiftpm_module_errors=0`** — all 7 SwiftPM products resolve | new blocker: `actool` rejects the Icon Composer bundle (`unsupported Icon Composer fill "automatic"`), filed as **#55**; icon-fallback variant 1 (`APPICON=AppIcon`) broke the share extension ("no app icon set named AppIcon") and is being replaced |
| **47813723378** (pin `x86sim 585058e79`) | ibtool A/B matrix: **a_rc=0, b_rc=0, c_rc=0, d_rc=0** — minimal, exact xcodebuild-style, no-`ipad`, and no-partial-plist invocations all succeed | build still fails on `MarqueeLabel` / `PCloudSDKSwift` module resolution only (PIF gap, PR #65) |
| **47785909863 / 47803137515** (pins `x86sim c598f9007` / `585058e79`) | **21 `CompileXIB`, 6 successful `retried sweetpad compile with normalized xib`, 528 object compilations** | the two `/* com.apple.ibtool.errors */` lines are **first-attempt stderr printed before the successful normalized retry** (coordinator audit + my own log re-check). Real failure: `unable to resolve module dependency: 'PCloudSDKSwift' / 'MarqueeLabel'`, `'XKKeychain/XKKeychain.h' file not found` — the project links its 7 SwiftPM packages only via `PBXFrameworksBuildPhase.files[].productRef` with zero `packageProductDependencies`, so the PIF dependency graph omits them (x86sim PR #65). |

Measured steps (latest run, `meta/*.json` in the artifact): pod install rc=0 / 30 s / 170 MB RSS;
VLCKit resolve rc=0 / 85 s / 1.9 GB RSS; Swift Build workspace build rc=65 at the XIB stage;
Swift-only control app rc=0; SwiftPM+VLCKit app rc=0 (100 MB, `Frameworks/VLCKit.framework`).

---

## 3. Platform issues — status

| Issue | State | Detail |
|---|---|---|
| [ios-linux/xtool#38](https://github.com/ios-linux/xtool/issues/38#issuecomment-7474454975) | **fixed, verified** | On pin `xtool d3a10c399` the macro probe's built plist reads `CFBundleExecutable = 'VLCKitMacroProbe'`, `CFBundleIdentifier = 'com.example.macroprobe'`, versions `1.0.0`/`1`; `unexpanded references: []`; install succeeds. (Originally: `its executable "$(EXECUTABLE_NAME)" … is missing or not a Mach-O`.) |
| ~~filed~~ | | | SwiftPM path copies `$(…)` in the host `Info.plist` literally, overriding `CFBundleExecutable`; the resulting `.app` is refused by `x86sim install` (`its executable "$(EXECUTABLE_NAME)" … is missing or not a Mach-O`). Repro kept in `probe-infoplist/`. |
| [ios-linux/xtool#34](https://github.com/ios-linux/xtool/issues/34#issuecomment-7471186383) | **fixed, verified** | `command -v genstrings` → `/home/runner/work/_temp/baseline-tools/bin/genstrings`; the `Generate Localized Strings` phase passes; only the informational "runs every build" note remains. |
| [ios-linux/xtool#55](https://github.com/ios-linux/xtool/issues/55#issuecomment-7484634143) | **filed — fix not reaching the build** | Native `CatalogMerge` fix is pinned, but `xcodebuild` runs SweetPad's extracted `…/SweetPad/Tools/3431e045868cd24b/actool` instead of the provisioned one; verification comment shows both paths and proposes honouring `$ACTOOL_BIN`/invalidating the tool cache. |
| [ios-linux/xtool#74](https://github.com/ios-linux/xtool/issues/74#issuecomment-7498195063) | **fixed, verified** | Asset catalogs compile with no crash and no diagnostics; both `actool` invocations complete for the app and the share extension. |
| [ios-linux/xtool#58](https://github.com/ios-linux/xtool/issues/58#issuecomment-7506237803) | **fixed, verified, closed** | `v1.5.0-x86sim.4` unqualified-`@Property` fix matches the predicted R6a; VLC compiles all App-Intents files with zero macro errors. |
| [ios-linux/xtool#85](https://github.com/ios-linux/xtool/issues/85#issuecomment-7506992406) | **open — one sub-issue left** | On `x86sim a426d4fe99` the flag is accepted and `<webView>` is no longer an error, but the rewritten invocation loses `--compile OUT.nib IN.xib` (`ibtool: --compile needs OUT.nib and IN.xib`). App executable links; only `[CP] Copy Pods Resources` fails. |
| ~~filed~~ | | `ibtool` in the CocoaPods resource phase: `<webView>` element unsupported and `--reference-external-strings-file` rejected (ADAL pod storyboards). |
| ~~previous~~ | | `@AppEntity` expansion requires a default `init()` and does not synthesise `_IntentValue` for `AlbumEntity`/`ArtistEntity`; `@UnionValue` misses `_IntentValueRepresentable` for `AudioItem`/`PlaylistOwner`. Comment includes the declarations, the divergence from Apple's expansion and acceptance criteria. |
| ~~superseded~~ | | `actool` crashes (`PNG.LexingError.invalidSignature`, 8BPS bytes) on VLC's mislabeled `playNextInQueue@2x.png`; needs format sniffing + a diagnostic naming the asset, not a Swift fatal error. Note the sibling issue **#61**: VLC's `.icon` bundles also use SVG (needs `rsvg-convert`), so that may surface next. |
| [ios-linux/xtool#58](https://github.com/ios-linux/xtool/issues/58#issuecomment-7494973485) | **fixed for VLC** | Macro loader works on `xtool f2b975aa7` (19 references); the `repeat` error was the asset-symbol generator (**#73**), now fixed. |
| ~~previous~~ | | Macros load on `xtool f2b975aa7`; remaining error is keyword escaping in generated code for ``case `repeat` `` (`Sources/App/iOS/AudioIntents.swift`), with no source location. Comment includes the trigger, proposed escaping fix and acceptance criteria. |
| ~~previous~~ | | `@AppIntent`/`@AppEntity` macro expansion: `plugin for module 'AppIntentsMacros' not found`; 576 references in the icon-off build, failing `AudioEntities.swift` first. |
| ~~previous~~ | | `actool`: Xcode 26 Icon Composer `.icon` bundles fail with `unsupported Icon Composer fill "automatic"` (`Resources/iOS/VLC26.icon`). Reproduced twice; includes the workaround currently used (`ASSETCATALOG_COMPILER_APPICON_NAME=` + `EXCLUDED_SOURCE_FILE_NAMES=…icon`) and acceptance criteria. |
| [ios-linux/xtool#30](https://github.com/ios-linux/xtool/issues/30#issuecomment-7481089744) | **resolved for VLC — earlier "2 hard errors" was a misread** | Correction comment posted: the IB errors were first-attempt stderr; 6 normalized retries returned 0 and the build reached 528 object compilations. Relevant remaining IB work is only the stderr leak (x86sim PR #64). |
| ~~superseded~~ | | On `x86sim c598f9007` the SweetPad fallback normalized **9 of 13** XIBs (warnings only). Two still hard-fail: `the color space displayP3 isn't one SweetPad's ibtool compiles yet` (retry wrapper described as matching "encodes yet") and `<userGuides> in <view> 1 isn't something SweetPad's ibtool compiles yet` (element unmodelled). Verification comment posted with counts, exact strings and acceptance criteria. |
| ~~previous~~ | | `displayP3` color space unsupported by SweetPad `ibtool`. Affects 6 IB files: `VLCFirstStepsBaseViewController.xib` (fails first), `VLCDonationNagScreenViewController.xib`, `VLCEmptyLibraryView.xib`, `MovieCollectionViewCell.xib`, both launch storyboards. Comment includes the exact `ibtool` invocation, the XIB attribute, scope and acceptance criteria. |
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

## 5. Build + first launch of the real application (run 48009528615)

| Item | Value |
|---|---|
| Pin | `main@78ee3b8`, `x86sim 0c490fe537`, `xtool 280c93a8c` |
| Build | **`** BUILD SUCCEEDED **`**, `xcodebuild_build_rc = 0` |
| Product | `VLC-iOS-no-watch.app`, **168 MB** (copied to `app-copy/VLC.app` before the simulator boot) |
| Install | `install_rc = 0` — the VLC icon appears on the simulator Home Screen (`@e11 icon "VLC"`) |
| Launch | `launch_rc = 0`, **pid 4042** |
| Fixtures | 9 files copied into the app's `Documents` |
| Outcome | **`SIGABRT` before `main`**: os_log ends at `main bundle CFBundle … (executable, loaded) getting handle 0xfffffffffffffffb`, `crash_info: (none populated across 1213 loaded images)` |
| UI | snapshot shows SpringBoard, not the app → F-01 (launch) fails |

### Entitlements hypothesis tested and excluded (run 48027627572)

| Step | Result |
|---|---|
| Build (`CODE_SIGNING_ALLOWED=NO`) | `** BUILD SUCCEEDED **` (rc=0) |
| Ad-hoc signing of the product with the App Group (`rcodesign sign --entitlements-xml-file`, `group.com.example.vlc-ios`, `get-task-allow`) | rc=0, nested bundles + main executable signed |
| Install | rc=0, and x86sim reports **`devapp: ad-hoc signed; entitlements kept for 1 binary`** → the entitlement survives installation |
| Launch | rc=0, **`SIGABRT` again**, os_log identical (`main bundle … getting handle 0xfffffffffffffffb`, then nothing) |

So a missing `com.apple.security.application-groups` is **not** the cause of the abort. (Note: build-time
signing is impossible on this toolchain — `libbox-ios-sdk-v2.a: not a Mach-O file` — because the
signing step also tries to codesign pod static archives; the harness therefore signs the product
afterwards, which x86sim preserves.)

This is the first end-to-end evidence for the real application: the platform builds, packages, installs
and starts VLC; it then aborts during load-time initialisation of the 1 213 images (VLCKit + 86 pod
targets + Swift runtime). The identical signature was observed earlier for the standalone
VLCKit-linked probe app, while the plain SwiftUI probe was never launch-tested — the natural next
diagnostic is that A/B (Swift-only app vs VLCKit-loaded app) to separate "VLCKit load" from
"simulator dyld/loader".

## 5b. Earlier runtime stage with a VLCKit-linked probe

The device stage works end to end: `x86sim device create/start` (named `vlc09`, iPhone 17 Pro,
402×874 pt), springboard reached, `.app` installed (`rc=0`), launched (`pid 3667`), app-state,
os_log and crash records collected, screenshots taken, device shut down and deleted.

**Runtime observation (probe, not an app verdict).** The probe that links and embeds VLCKit
4.0.0-a27 starts and then aborts after a few seconds, reproducibly across three runs
(pids 3104, 3511, 3667):

```
app-state: com.example.vlckitspmprobe (VLCKit Probe): installed, not running
           last exit: SIGABRT
SIGABRT (code -6) … abort → libarm64jit.so → guest pthread thunk
os_log:    "Using ~iphone resources"
           "main bundle CFBundle … VLCKitProbeLib.app> (executable, loaded) getting handle …"
           (no application log line follows)
```

os_log ends at the main-bundle handle, before `didFinishLaunching`; the process had reached
~2 GB RSS while loading. This is consistent with an early failure while bringing up the 100 MB
dynamic VLCKit framework (its dependencies include VideoToolbox, AudioToolbox, OpenGLES,
Metal), but the current evidence does not attribute it. Next step would be a loader/dyld-level
trace (`x86sim log stream`, `DYLD_PRINT_LIBRARIES`) on the same probe.

### Awaiting the real application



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

## 7. Resource envelope on the 16 GB runner

Two consecutive runs (23:30Z, 00:40Z) died after ~66 min with **"The hosted runner lost
communication with the server"** and no artifacts. The job now completes reliably (~17 min
build) with:

* `xcodebuild -jobs 2`, `SWIFT_DRIVER_JOBS=2`, `IDEBuildOperationMaxNumberOfConcurrentCompileTasks=2`
* `ONLY_ACTIVE_ARCH=YES`, `DEBUG_INFORMATION_FORMAT=dwarf` (no `dsymutil` over the large bundle)
* probe suite gated behind `QUAL_PROBES=1` (already established), so the run is clone → pods →
  workspace build → stage 13
* `SWIFT_ENABLE_EXPLICIT_MODULES=YES` **must stay on** for this project: with `NO`, the
  CocoaPods bridging-header PCH imports `XKKeychain` from a module map that is not in the PCH
  job's loaded set and the build fails with
  `module 'XKKeychain' … is not defined in any loaded module map file`

## 8. Runner cleanup (fixed by device teardown)

The earlier `rm: cannot remove …/x86sim/cache/a64prefix-vlc09` failure at job exit is gone once
the script deletes the device (`x86sim device delete vlc09 --stop`) — run 47785909863 finished
**green** at the job level.



On the current pin the script completes (`=== 11. verdict ===`, evidence written) but the
workflow exits 1 in its cleanup:

```
rm: cannot remove '/home/runner/work/_temp/campaign-private/x86sim/cache/a64prefix-vlc09/…'
```

The device's JIT cache contains files the runner user cannot delete. The script now shuts the
device down **and** deletes it (`x86sim device delete vlc09 --stop`) before exiting, as a
mitigation; the runner side may still need `sudo` in its wipe step.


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

## 9. Reproduce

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

## 10. Next steps

1. **Launch-time abort (open, needs one A/B run)** — Swift-only app vs VLCKit-linked app on the same
   device to attribute the `SIGABRT` to VLCKit's load-time initialisers or to the simulator loader.
2. **ios-linux/xtool#30** — two follow-ups after the first fix:
   (a) make the retry wrapper match the messages the binary actually emits
   (`… compiles yet`, not only `… encodes yet`), or branch on the error class instead of prose;
   (b) tolerate `<userGuides>` in `<view>` (strip with a warning).
   After those, the same command should produce `VLC.app` and stage 13 runs unchanged.
2. On the next run, stage 13 runs unchanged and produces install/launch/playback/lifecycle
   evidence for F-01…F-14 and R-01…R-06 (1x, then 2x for R-02/R-06).
3. Optional: upstream fix for the `Buildsystem/tools` case sensitivity so the phase works without
   the CI-only symlink.
