## VLC for iOS — workspace + CocoaPods evidence (10 targets, 86 pod targets)

Cross-application data for this issue from **VLC for iOS**
(`videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`), which is the extreme case for
this gap: 10 native targets, an 812 207-byte `project.pbxproj`, a workspace that references
`Pods/Pods.xcodeproj`, and 113 localizations.

### 1. xtool has no entry point (reproduced, twice)

```
$ xtool dev build --triple arm64-apple-ios-simulator -c debug
Error: Could not find Package.swift in this directory.
```

Runs [47728925566](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728925566),
[47732429486](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732429486)
(rc=1 in 0.02 s — no work attempted). With an `xtool.yml` v2 carrying only `host.project`,
the error instead reads `'host.sources' are required … Xcode project phase discovery is not yet
automatic` (`Sources/XToolSupport/OriginalHostBuildOperation.swift:203-207`).

### 2. What the project needs, measured

| Item | Value |
|---|---|
| Native targets | 10 (5 apps incl. tvOS/watchOS/visionOS, 3 extensions, 2 test bundles) |
| Script build phases | 13 |
| Sources | 267 Swift, 218 ObjC, 228 headers |
| Resources | 2 storyboards, 33 XIBs, 113 `.lproj`, 5 `.xcassets`, 892 asset entries |
| Pbxproj size | 812 207 bytes |
| Workspace | `VLC.xcworkspace` → `VLC.xcodeproj` + `Pods/Pods.xcodeproj` |

### 3. CocoaPods itself works on the runner (so this is purely a build-entry-point gap)

```
gem install --user-install cocoapods -v 1.16.2   # Ruby 3.2.3, 28 gems
pod --version                                    # 1.16.2
pod install                                      # rc=0, wall 30.4 s, cpu 13.1 s, peak RSS 170 MB
Pods dir: created   Pods.xcodeproj: created   Pods targets: 86
```

Log: `campaign-09-vlc-ios-evidence` → `logs/04-cocoapods.log`, `meta/04-pod-install.json`.

### 4. What *does* work in the same environment (narrowing the gap)

* Swift-only `xtool.yml` v2 app → `.app` built (rc=0, 8.6–84 s across runs).
* SwiftPM package with a **remote dynamic `binaryTarget`** (VLCKit 4.0.0-a27, 946 MB) →
  `.app` built (rc=0), `Frameworks/VLCKit.framework` embedded, executable links
  `@rpath/VLCKit.framework/VLCKit` (100 MB bundle).

So the missing piece is specifically: driving a `.xcworkspace`/`.xcodeproj` target graph
(sources per target, build settings, script phases, pod targets, extension embedding), not
framework/package handling.

### 5. Related campaign avenue being tested

`x86sim` ships `x86sim tool xcodebuild` on Apple's Swift Build plus
`x86sim dev pod ios install` (`docs/BUILDING-APPS.md` in `ios-linux/x86sim@0b82626e6`).
A `VLC-iOS` scheme build through that path is being attempted here:
https://github.com/ios-linux/ios-linux-qualification/actions/runs/47733783606 —
results (rc, produced `.app`, failures) will be appended to this issue if useful.

### Acceptance criteria this application would need

* `xtool build --workspace VLC.xcworkspace --scheme VLC-iOS` (or an equivalent declarative
  target graph) compiles all 485 Swift/ObjC sources with per-target settings.
* Pods from `Pods.xcodeproj` (86 targets) are compiled and linked, not skipped.
* The three extensions and the watch app are embedded (see the extension-embedding report).
* Failure modes are explicit: an unsupported `.pbxproj` construct must be named, never
  reported as "Could not find Package.swift".
