## VLC for iOS — independent reproduction of the Objective-C pass flag gap

Adding crossed-application evidence from **VLC for iOS** (`videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`, 218 `.m` + 228 `.h` sources), which hits the same
`compileObjCSource` path. The symptom here is broader than framework header search: a
**plain UIKit `.m` file with no prebuilt-framework import fails too**, because the Objective-C
compile never receives a Clang resource directory.

### Reproduction (pinned xtool 4af76c88, Xcode 27.2 / 27B52 slim SDK, ubuntu-24.04)

Minimal `xtool.yml` v2 app whose only source is `main.m`:

```objc
#import <UIKit/UIKit.h>
// no VLCKit, no third-party headers
```

`xtool dev build --triple arm64-apple-ios-simulator -c debug` fails:

```
While building module 'UIKit' imported from .../Probe/main.m:13:
.../iPhoneSimulator27.2.sdk/usr/include/DarwinFoundation1.modulemap:306:8: error:
  module '_c_standard_library_obsolete' requires feature
  'found_incompatible_headers__check_search_paths'
/usr/lib/llvm-20/lib/clang/20/include/float.h:36:17: note: submodule ... implicitly imported here
fatal error: could not build module '_Builtin_float'
fatal error: could not build module '_DarwinFoundation1'
```

Runs: [47728925566](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728925566) (3 independent ObjC probes, identical failure),
[47732429486](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732429486).

### Root cause confirmed by a one-variable experiment

Same probe, same run, with the Darwin Clang resource directory injected through clang's
driver hook (`CCC_OVERRIDE_OPTIONS=+-resource-dir=<bundle>/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang`):

```
### Adding argument -resource-dir=…/XcodeDefault.xctoolchain/usr/lib/swift/clang at end
Producing framework 'VLCKit' for ios_simulator_arm64...
Compiling original host 'VLCKitProbe' for arm64-apple-ios15.0-simulator...   <- proceeds
```

The module errors disappear entirely and compilation advances into my own probe sources. So
the failure is **not** the SDK: it is that the compile step runs host clang 20 with the host
resource dir, pulling `/usr/lib/llvm-20/lib/clang/20/include/float.h` into the SDK's module
graph.

Source: `Sources/PackLib/OriginalHostCompiler.swift`

* `compileObjCSource` (~L271-301) builds `-target`, `-isysroot`, `-fobjc-arc`, `-fmodules`,
  `-iframework`, `-F`, `-c/-o` — **no `-resource-dir`** and no `-include`/`-fmodules` tuning.
* `buildClangLinkArguments` (~L198-200) *does* pass
  `request.destination.clangResourceDirPath` as `-resource-dir`.
* `baseCompilerFlags` (Swift path, ~L91-94) passes `swiftResourcesPath` as `-resource-dir`,
  which is why the Swift-only control app builds fine (`SwiftProbe.app`, rc=0, run 47730079590).

### Proposed fix

Pass the Darwin Clang resource directory to the Objective-C compile as well, i.e. the same
value the link step already uses:

```swift
if let clangResourceDir = request.destination.clangResourceDirPath {
    args += ["-resource-dir", clangResourceDir]
}
```

(plus, if needed for older SDKs, `-fno-modules` fallback; note clang 20 rejects
`-fmodule-feature=…`, so the resource dir is the correct lever.)

### Acceptance criteria

* The minimal UIKit-only `.m` app above compiles and links with no
  `CCC_OVERRIDE_OPTIONS` workaround.
* With `-###`/verbose logging, the clang compile line shows `-resource-dir` pointing inside
  the Darwin toolchain, matching the link line.
* VLC for iOS's Objective-C sources compile: at minimum
  `Sources/App/iOS/VLCAppDelegate.m`, `Sources/Playback/Control/VLCPlaybackService.m`,
  `Sources/WiFi Sharing/VLCHTTPUploaderController.m`.
* The Swift-only v2 control app keeps building (no regression).

Full per-step timings, logs and probe manifests are in the campaign evidence artifact
`campaign-09-vlc-ios-evidence` of the runs above, mirrored in
`p2pKit/fb3cbgcbnf:apps/09-vlc-ios/`.
