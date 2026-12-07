# Apple `genstrings` is not present anywhere in the pinned toolchain, so localization script phases cannot run

**Component:** pinned Linux Apple toolchain (`xtool 4af76c88` / Xcode 27.2 / 27B52 slim SDK / `x86sim 0b82626e6` on `ubuntu-24.04`)
**Priority:** P2 — blocks any app whose build phases regenerate localized strings (very common in mature ObjC codebases)
**Status:** reproduced twice on the campaign runner; tool absence verified by search

## Summary

Building VLC for iOS through `x86sim tool xcodebuild` (Apple Swift Build) now compiles the
whole project — 543 compile commands including all CocoaPods targets — and stops in the app's
own `Generate Localized Strings` script phase because **Apple's `genstrings` tool is not
installed anywhere in the toolchain**. The phase runs
`python3 Buildsystem/Tools/update_strings.py Resources/en.lproj/Localizable.strings`, which
shells out to `genstrings`.

## Reproduction

Runner: `campaign-14app-runner.yml` (`provision_x86sim=true`), pinned Xcode 27.2 slim SDK.

```bash
x86sim dev setup swiftbuild
x86sim dev setup cocoapods
cd vlc-ios && pod install
x86sim tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
  -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO build
```

Result (`logs/12d-xcodebuild-build.log`):

```
note: Run script build phase 'Generate Localized Strings' will be run during every build ...
FileNotFoundError: [Errno 2] No such file or directory: 'genstrings'
error: Run custom shell script 'Generate Localized Strings' failed:
** BUILD FAILED **
```

Tool search, same environment (`logs/12c4-genstrings.log`):

```
command -v genstrings: absent
search result: absent
```

The search covered the installed Swift SDK bundle, the decrypted `Xcode.app` directory and
`/usr/lib/llvm-20` to depth 8:

```bash
find "$SWIFT_SDK_BUNDLE" "$XCODE_APP_DIR" /usr/lib/llvm-20 -maxdepth 8 -name genstrings -type f
```

Runs:

* [47736464422](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47736464422) — first hit (after the app's `Buildsystem/tools` case-sensitivity issue was accommodated)
* [47738686062](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47738686062) — confirmed absence via explicit search

## Why it matters

`genstrings` is part of Xcode's command-line tooling and is still used by long-lived
Objective-C projects to regenerate `Localizable.strings`. VLC for iOS has 387 `.strings` files
across 113 localizations; its phase regenerates the base strings before the resource copy, so
without the tool the build cannot complete — and no build flag can skip it
(`Based on dependency analysis` is unchecked upstream, so it runs on every build).

This is independent of the earlier workspace/pbxproj gap: the build now reaches this phase, so
providing `genstrings` would let such apps finish.

## Proposed fix

1. Ship Apple's `genstrings` (or a byte-compatible implementation) in the pinned toolchain and
   expose it on `PATH` for build phases — the same way `actool`/`ibtool` are provided.
2. It only needs the documented interface: `genstrings -o <dir> <sources…>` scanning
   `NSLocalizedString`-family macros, producing UTF-16 `Localizable.strings`.
3. Until then, fail with a clear "genstrings is not provided by this toolchain" diagnostic
   rather than a raw `FileNotFoundError` from user code.

## Acceptance criteria

* `xcodebuild … build` inside a phase environment can resolve `genstrings`
  (`command -v genstrings` non-empty) with no extra setup.
* `genstrings -o out A.m` on a file containing
  `NSLocalizedString(@"key", @"comment")` produces `out/Localizable.strings` containing
  `"key" = "key";` (UTF-16, like Apple's).
* VLC for iOS's `Generate Localized Strings` phase succeeds and the build proceeds past it.
* The missing-tool case is reported as a toolchain diagnostic naming `genstrings`.

## Duplicate check

`gh issue list -R ios-linux/xtool --state all` before filing: #15 Metal, #16 workspace builds,
#17 KMP Swift Export, #18 extension debug dylib, #19 AppIntents phrases, #20 ObjC pass flags,
#21 silent unknown manifest keys. None concerns `genstrings`.
