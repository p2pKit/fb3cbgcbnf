## Root cause isolated: the compile step is missing `-resource-dir` (the link step passes it) — one-variable proof included

Independent reproduction from **VLC for iOS** (`videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`, 218 `.m` + 228 `.h`) agrees with the error class above, and adds the missing piece: this is **not** a clang-version wall. Supplying the Darwin Clang resource directory to the compile makes the module errors disappear completely.

### A. Reproduction (same error, plain UIKit/Objective-C, no third-party headers)

`xtool dev build --triple arm64-apple-ios-simulator -c debug` on a v2 manifest whose only source is
`main.m` (`#import <UIKit/UIKit.h>` + `#import <VLCKit/VLCKit.h>`):

```
While building module 'UIKit' imported from .../Probe/main.m:13:
.../iPhoneSimulator27.2.sdk/usr/include/DarwinFoundation1.modulemap:306:8: error:
  module '_c_standard_library_obsolete' requires feature 'found_incompatible_headers__check_search_paths'
/usr/lib/llvm-20/lib/clang/20/include/float.h:36:17: note: submodule ... implicitly imported here
fatal error: could not build module '_Builtin_float'
```

Runs [47728925566](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728925566),
[47732429486](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732429486) — three
independent ObjC probes, identical failure, ~1 s each.

### B. One-variable experiment: same probe, `-resource-dir` injected

```
CCC_OVERRIDE_OPTIONS="+-resource-dir=$SWIFT_SDK_BUNDLE/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang" \
  xtool dev build --triple arm64-apple-ios-simulator -c debug
```

```
### Adding argument -resource-dir=.../XcodeDefault.xctoolchain/usr/lib/swift/clang at end
Compiling original host 'VLCKitProbe' for arm64-apple-ios15.0-simulator...
```

No module-map error at all; the Objective-C translation units compile (including the
`#import <VLCKit/VLCKit.h>` line) and the build advances into my own probe sources.

### C. Where the flag is missing

`Sources/PackLib/OriginalHostCompiler.swift`:

| Function | Passes `-resource-dir`? |
|---|---|
| `baseCompilerFlags` (Swift, ~L91-94) | yes — `request.destination.swiftResourcesPath` |
| `buildClangLinkArguments` (ObjC link, ~L198-200) | yes — `request.destination.clangResourceDirPath` |
| **`compileObjCSource` (ObjC compile, ~L271-301)** | **no** — only `-target`, `-isysroot`, `-fobjc-arc`, `-fmodules`, `-iframework`, `-F`, `-c/-o` |

The compile therefore uses host clang 20's resource directory
(`/usr/lib/llvm-20/lib/clang/20/include`), whose `float.h` is pulled into the SDK's module graph
and produces the feature-requirement error. clang 20 does **not** accept
`-fmodule-feature=found_incompatible_headers__check_search_paths` ("unknown argument"), so the
resource directory is the lever, not a feature flag or a newer Apple clang.

### D. Proposed fix (one line, parity with the link step)

```swift
// compileObjCSource
if let clangResourceDir = request.destination.clangResourceDirPath {
    args += ["-resource-dir", clangResourceDir]
}
```

### E. Acceptance criteria

* The minimal UIKit-only `.m` manifest compiles without `CCC_OVERRIDE_OPTIONS`.
* Verbose clang output for the ObjC compile shows `-resource-dir` pointing inside the Darwin
  toolchain, matching the link line.
* A Swift-only v2 control app still builds (it does today: `SwiftProbe.app`, rc=0, run
  [47730079590](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730079590), so
  the Swift path must not regress).
* VLC's `Sources/Playback/Control/VLCPlaybackService.m` and
  `Sources/WiFi\ Sharing/VLCHTTPUploaderController.m` compile.

Artifacts: `campaign-09-vlc-ios-evidence` on the runs above (`logs/06-probe-build.log`,
`logs/06b-probe-rd.log`, `meta/*.json` with wall/CPU/RSS per step), mirrored under
`p2pKit/fb3cbgcbnf:apps/09-vlc-ios/`.
