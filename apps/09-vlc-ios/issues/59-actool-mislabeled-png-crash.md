# `actool`: fatal Swift crash on a mislabeled image asset (`PNG.LexingError.invalidSignature`) instead of a per-asset diagnostic

**Component:** Linux `actool` (`ios-linux/x86sim` `tools/dev/actool`, pinned `x86sim d4bf17790` / `xtool 9944ec859`)
**Priority:** P2 — a single malformed asset aborts the whole catalog with no file context
**Status:** reproduced; asset and byte signature identified
**Found by:** Agent 09 — VLC for iOS (`videolan/vlc-ios@7d44018e`)

## Summary

`CompileAssetCatalogVariant` aborts with a Swift top-level fatal error when an asset catalog
contains a file whose contents are not the format its extension claims:

```
Swift/ErrorType.swift:254: Fatal error: Error raised at top level:
PNG.PNG.LexingError.invalidSignature([56, 66, 80, 83, 0, 1, 0, 0])
```

Those bytes are `8BPS 00 01` — a **Photoshop document**, not a PNG. The tool crashes; it does
not say which asset file is at fault, and no catalog is produced, so the whole target fails.

## Reproduction

```bash
x86sim dev setup swiftbuild && x86sim dev setup cocoapods
cd vlc-ios && pod install
x86sim tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
  -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO build
```

Failing task (run [47913956875](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47913956875),
`logs/12d-xcodebuild-build.log`):

```
CompileAssetCatalogVariant thinned …/VLC-iOS-no-watch.app \
  …/Resources/iOS/VLC26-christmas.icon …/Resources/iOS/Images.xcassets \
  …/Resources/iOS/VLC26-dev-blue.icon …/Resources/iOS/VLC26.icon
Swift/ErrorType.swift:254: Fatal error: Error raised at top level:
PNG.PNG.LexingError.invalidSignature([56, 66, 80, 83, 0, 1, 0, 0])
```

The offending file in this application (found by scanning tracked assets for the `8BPS` magic):

```
Resources/iOS/Images.xcassets/MovieController/MiniPlayer/playNextInQueue.imageset/playNextInQueue@2x.png
  first bytes: 38 42 50 53 00 01  …  ("8BPS", Photoshop)
```

It is an application-side asset bug (a PSD exported with a `.png` name) that macOS `actool`
tolerates — ImageIO sniffs the container instead of trusting the extension — so it has never
been caught upstream.

## Why this matters beyond the bad file

* **No attribution:** the crash names no path, so a caller must scan the repository to find the
  culprit (I did, with `od`). A diagnostic like
  `actool: <path>: not a PNG (magic 8BPS, Photoshop)` would have answered it immediately.
* **Crash vs. error:** a `fatalError` also loses partial results and makes CI logs unhelpful.
* **Robustness:** apps in the wild carry mislabeled assets; Apple's tooling survives them.

## Suggested fix

1. Sniff the container format instead of trusting the file extension (PNG/JPEG/HEIF/TIFF/PSD/
   SVG), matching ImageIO's tolerance; decode what is decodable.
2. When a format is unsupported, fail the *asset* with a diagnostic that names the path and the
   detected magic — never abort the process.
3. In multi-catalog invocations, report every offending asset in one pass rather than stopping at
   the first.

## Acceptance criteria

* The reproduction above fails (or succeeds) with a message containing
  `playNextInQueue@2x.png` and `8BPS`, and **no** Swift fatal error / crash.
* A fixture catalog containing (a) a PSD named `.png`, (b) a valid PNG and (c) a valid JPEG
  compiles the valid assets and reports the PSD one.
* A valid catalog still compiles byte-identically (`Assets.car` unchanged for the existing
  regression corpus).

## Note for the application

VLC for iOS itself should rename/re-export that asset upstream; the campaign does not modify
application files, so this run simply cannot proceed past the catalog until the tool tolerates
it.
