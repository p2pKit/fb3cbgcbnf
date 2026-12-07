# `actool` cannot decode HEIC assets on the runner: `heif-convert … Unsupported feature: Unsupported codec`

**Component:** `actool` + the runner's `libheif` (`heif-convert`) stack, pinned toolchain `xtool f2b975aa7388` / `x86sim be371ece51f2`
**Runner:** `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml` (`ubuntu-24.04`)
**Run:** 47887580979 (pre-fix, different error) and **47900806246** (current pin)
**App:** Ice Cubes `Dimillian/IceCubesApp@98098b9c…` — one HEIC asset: `IceCubesApp/Assets.xcassets/avatar.imageset/avatar.heic` (13.9 KB)
**Build-blocking:** yes, for any app whose asset catalog contains HEIC/HEIF

## Expected
`xcodebuild … build` compiles `Assets.xcassets` and links the app.

## Actual
With `#64` fixed (the `--print-asset-tag-combinations`/`--compile` error is gone), the build now stops in
the compile-asset-catalogs step:

```
Swift/ErrorType.swift:254: Fatal error: Error raised at top level: Failed to decode HEIC asset 'avatar'
  file 'avatar.heic': heif-convert exited 1: Could not decode image: 0: Unsupported feature: Unsupported codec
error: Compile asset catalogs failed:
Swift/ErrorType.swift:254: Fatal error: Error raised at top level: Failed to decode HEIC asset 'avatar'
  file 'avatar.heic': heif-convert exited 1: Could not decode image: 0: Unsupported feature: Unsupported codec
** BUILD FAILED **
```

Debug simulator failed after 343 s, Release simulator after 480 s (the failure is late, after most
compilation, because it happens in the asset phase).

## Root cause
`heif-convert` comes from `libheif-examples`. On the runner, libheif has no HEVC decoder plugin
(`libde265` / `libheif-plugin-libde265`), so any HEVC-encoded `.heic` fails with
`Unsupported feature: Unsupported codec`. This is an environment/toolchain gap, not an app issue —
the same asset compiles on macOS with Apple's ImageIO.

## Reproduction
```bash
# on the runner
heif-convert avatar.heic out.png
# -> Could not decode image: 0: Unsupported feature: Unsupported codec
# or, end to end:
xcodebuild -project IceCubesApp.xcodeproj -scheme IceCubesApp -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' build
```

## Suggested fix
* install `libheif-plugin-libde265` (or build libheif with libde265/x265) in the runner's
  `Prepare Linux host toolchains` step, **or**
* ship a prebuilt HEIC decoder with `actool` and prefer it when `heif-convert` lacks HEVC, **or**
* make the asset compiler fall back to a lossless re-encode of the HEIC payload when a decoder is
  unavailable (a HEIC asset can be copied through untouched in many catalogs).

## Impact
Any app with a HEIC/HEIF asset cannot build on the Linux runner, even though everything else in the
asset pipeline now works.
