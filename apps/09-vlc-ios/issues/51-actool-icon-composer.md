# `actool`: Xcode 26 Icon Composer bundles (`.icon`) fail with `unsupported Icon Composer fill "automatic"`

**Component:** pinned Linux Apple toolchain (`actool`, `x86sim 7a134e6e16` / `xtool d3a10c399`, Xcode 27.2 SDK)
**Priority:** P2 — blocks any app that ships an Xcode 26-style Icon Composer icon
**Status:** reproduced on the campaign runner; deterministic, single error line
**Found by:** Agent 09 — VLC for iOS (`videolan/vlc-ios@7d44018e`)

## Summary

Compiling an asset catalog that references an Icon Composer `.icon` bundle aborts the
`CompileAssetCatalogVariant` task:

```
Resources/iOS/VLC26.icon/icon.json: unsupported Icon Composer fill "automatic"
```

The target fails, so no `.app` is produced. With SwiftPM resolution and Interface Builder
issues fixed (x86sim PRs #64/#65), **this is the only step between the VLC build and a linkable
application**.

## Reproduction

```bash
x86sim dev setup swiftbuild && x86sim dev setup cocoapods
cd vlc-ios && pod install
x86sim tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
  -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO build
```

Failing task (from `logs/12d-xcodebuild-build.log`):

```
CompileAssetCatalogVariant thinned …/VLC-iOS-no-watch.app \
  …/Resources/iOS/VLC26-christmas.icon …/Resources/iOS/Images.xcassets \
  …/Resources/iOS/VLC26-dev-blue.icon …/Resources/iOS/VLC26.icon
```

`Resources/iOS/VLC26.icon/icon.json` begins with a fill specification:

```json
{
  "color-space-for-untagged-svg-colors" : "display-p3",
  "fill-specializations" : [ { "value" : { "linear-gradient" : [ … ] } } ]
}
```

and the project sets `ASSETCATALOG_COMPILER_APPICON_NAME = VLC26` for the iOS targets (the
`.icon` bundle), while also shipping a classic
`Resources/iOS/Images.xcassets/AppIcon.appiconset`.

## Why it blocks rather than degrades

`actool` exits non-zero for the whole variant; excluding just the icon is not possible through
the project (the `.icon` files are target resources) — only a build-setting override makes it
build, which callers should not have to know about.

## Possible fixes

1. Accept the Icon Composer fill kinds Apple's `actool` accepts, at minimum `automatic`
   (and the gradient/`color-space` values already present), emitting the corresponding
   `.icon` output or falling back to a generated app icon with a warning.
2. If a fill kind genuinely cannot be represented, downgrade to a warning **and** still produce
   a valid app icon from the bundle's first drawable, instead of failing the variant.
3. Keep the hard error only for structurally invalid documents, and include file + key path.

## Acceptance criteria

* `VLC26.icon`, `VLC26-christmas.icon` and `VLC26-dev-blue.icon` compile with `rc=0`;
  the produced `.app` has a non-empty app icon (`CFBundleIcons`/`CFBundleIconName` resolving to
  an icon present in the bundle).
* A minimal fixture project with an `.icon` containing
  `"fill-specializations": [{"value": … }]` and a plain `"fill": "automatic"` compiles.
* An unsupported future fill still fails naming file and key path.
* Regression coverage for the three VLC icon bundles in the `x86sim` actool test set.

## Workaround used for qualification (documented, not a fix)

`ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon` + `EXCLUDED_SOURCE_FILE_NAMES=*.icon` lets the app
build with the classic `AppIcon.appiconset`. The campaign script applies this only after the
default build fails with this exact error and records `build_variant=icon-fallback`.

## Duplicate check

`gh issue list -R ios-linux/xtool --state all` before filing: #50 covers an empty-catalog
`Assets.car` failure, #22 covers non-executable staged tools; neither concerns Icon Composer
documents.
