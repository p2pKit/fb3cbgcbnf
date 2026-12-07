# Debug builds of apps with app extensions fail: `ld64.lld: error: TODO: support aliasing to symbols of kind 3`

**Component:** `xtool` (Swift Build / `ld64.lld` toolchain shim on Ubuntu 24.04)
**Pinned revision:** `ios-linux/xtool@4af76c8807293861beb9fe948b781477ec3d35bf`, LLVM/Clang/lld **20**
**Application:** Ice Cubes `Dimillian/IceCubesApp@98098b9c4b5928f89f338203193c2bf40ab7f38c` (5 targets: app + 4 `.appex`)
**Run:** `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml`, app `05-ice-cubes`

## Expected
`xcodebuild -configuration Debug -sdk iphonesimulator` links the app and its four extensions and
produces a `.app` (it does so successfully in `-configuration Release`, see #2 in the campaign report).

## Actual
The Debug build of every extension fails at the debug-dylib link step:

```
Ld .../Build/Products/Debug-iphonesimulator/IceCubesActionExtension.appex/IceCubesActionExtension.debug.dylib
  clang -target arm64-apple-ios18.5-simulator -dynamiclib ...
    -Xlinker -alias -Xlinker _NSExtensionMain \
    -Xlinker ___debug_main_executable_dylib_entry_point ...
/home/runner/.../IceCubesApp.xcodeproj: IceCubesActionExtension: ld64.lld: error: TODO: support aliasing to symbols of kind 3
/home/runner/.../IceCubesApp.xcodeproj: IceCubesActionExtension: ld64.lld: warning: auto-linked framework not found for -framework CoreAudioTypes
/home/runner/.../IceCubesApp.xcodeproj: IceCubesActionExtension: ld64.lld: warning: auto-linked framework not found for -framework UIUtilities
/home/runner/.../IceCubesApp.xcodeproj: IceCubesActionExtension: clang: error: linker command failed with exit code 1
** BUILD FAILED **
```

## Reproduction
```bash
# ubuntu-24.04, pinned baseline: xtool 4af76c88 + xcode 27.2 slim SDK + x86sim swiftbuild
git clone https://github.com/Dimillian/IceCubesApp && cd IceCubesApp
git checkout 98098b9c4b5928f89f338203193c2bf40ab7f38c
printf 'DEVELOPMENT_TEAM = QUALIFY00\nBUNDLE_ID_PREFIX = com.example.icecubes.qualification\n' > IceCubesApp.xcconfig
xcodebuild -project IceCubesApp.xcodeproj -scheme IceCubesApp -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= \
  BUNDLE_ID_PREFIX=com.example.icecubes.qualification DEVELOPMENT_TEAM= build
```

## Root cause / analysis
Xcode 16+ builds extension **Debug** products as a `.debug.dylib` plus a thin launcher, and links the
dylib with `-alias _NSExtensionMain ___debug_main_executable_dylib_entry_point`. `ld64.lld` 20
implements `-alias` only for defined symbols and aborts with `TODO: support aliasing to symbols of
kind 3` (kind 3 = undefined/section-less symbol). This is a linker-capability gap, not an app bug.

Workarounds already evaluated:
- `ENABLE_DEBUG_DYLIB=NO` on the Debug invocation: **isolates** the failure (the rest of the Debug
  build proceeds); it is a build-setting override, not a fix, and it changes the Debug product shape.
- `-configuration Release` is unaffected (no debug dylib) — that is how the campaign obtained a
  complete Release `.app`/`.ipa`.

## Suggested fix (in our fork)
1. Teach the `ld64.lld` shim to emit the alias for undefined symbols (GNU-alias semantics), **or**
2. make the Swift Build/`xcodebuild` wrapper force `ENABLE_DEBUG_DYLIB=NO` for
   `com.apple.product-type.app-extension` targets until lld supports it.

## Impact
Phase B: every Debug simulator build of a multi-target app with extensions fails; Debug runtime
qualification is impossible without a setting override. Release is unaffected.
