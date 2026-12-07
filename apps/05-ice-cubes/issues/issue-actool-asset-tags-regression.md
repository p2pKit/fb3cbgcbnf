# Regression: `actool` rejects `--print-asset-tag-combinations` without `--compile` — every build with an asset catalog fails in ~20 s

**Component:** `actool` shipped by the pinned toolchain (`x86sim` build `ab4f73675` / `xtool` `01c30fb46`, artifact `qualification-*-ci@sha256:…` from run 47887580979)
**Runner:** `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml`
**Run:** 47887580979 (app `05-ice-cubes`)
**Severity:** build-blocking for **every** app that has `.xcassets` / Icon Composer assets

## Expected
`xcodebuild -configuration Debug -sdk iphonesimulator … build` compiles the asset catalogs and links the app
(this same command passed with `xtool 4912891` / `x86sim c9f3034c3` in runs 47744072616, 47749369569, 47791872914, 47800440919).

## Actual
The build fails during asset-tag discovery, before compiling anything else:

```
error: Failed to read asset tags: The command
  `(cd …/work/ice && env -i …/SweetPad/Tools/3632f8cded8ad021/actool \
      --print-asset-tag-combinations --output-format xml1 \
      …/AppIcon.icon \
      '…/IceCubesApp/Resources/Preview Assets.xcassets' \
      …/IceCubesApp/Assets.xcassets \
      …/AlternateIcons/AppIconAlternate1.icon \
      …/AlternateIcons/AppIconAlternate2.icon \
      …/AlternateIcons/AppIconAlternate46.icon)`
  exited with status 1. The command's standard output was:
: error: --compile is required
** BUILD FAILED **
```

* Debug simulator: failed after **25 s**, Release simulator **17 s**, Release device **17 s** — deterministic, three for three.
* The same project and the same settings built successfully minutes earlier on the previous toolchain, so
  this is a regression of the tool bump, not an app change (the app checkout is byte-identical,
  `98098b9c…`).

## Reproduction
```bash
# inside campaign-14app-runner (new actool)
cd <app-checkout>
xcodebuild -project IceCubesApp.xcodeproj -scheme IceCubesApp -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
# -> actool … --print-asset-tag-combinations … : error: --compile is required
```

## Root cause (probable)
Two changes landed together in this bump: `actool` now requires `--compile` for invocations it used to
answer in "print tags" mode, **and** the build started passing Icon Composer `.icon` bundles
(`AppIcon.icon`, `AlternateIcons/*.icon`) to it. Either way the emitted command line is not one the
shipped `actool` accepts.

## Suggested fix
* Teach `actool` to answer `--print-asset-tag-combinations --output-format xml1` without `--compile`
  (previous behaviour), **or**
* have the Swift Build shim translate the tags query into a `--compile`-based invocation, and keep
  `.icon` bundles out of the tag list until they are supported.

## Impact
Blocks all three build configurations of any app with asset catalogs, i.e. essentially every app in
the campaign. Phases C–E cannot run because no `.app` is produced.
