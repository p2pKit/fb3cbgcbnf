# Release builds with localized App Shortcuts fail: `appintents-phrases.json` missing from the Darwin SDK

**Component:** `xtool` Darwin SDK artifact bundle (`xtool sdk install --slim` / the encrypted Xcode 27.2 store)
**Pinned revision:** `ios-linux/xtool@4af76c8807293861beb9fe948b781477ec3d35bf`, Xcode **27.2 / 27B52**
**Application:** Ice Cubes `Dimillian/IceCubesApp@98098b9c4b5928f89f338203193c2bf40ab7f38c`
(`IceCubesAppIntents/AppShortcuts.swift` declares localized App Shortcut phrases)
**Run:** `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml`, app `05-ice-cubes`

## Expected
`xcodebuild -configuration Release -sdk iphonesimulator|iphoneos` completes; the final
`AppIntentsSSUTraining` step consumes the SDK's phrase catalogue and finishes.

## Actual
The whole app links, all four `.appex` embed and pass `ValidateEmbeddedBinary`, dSYMs are generated —
then the last post-processing step fails:

```
AppIntentsSSUTraining (in target 'IceCubesApp' from project 'IceCubesApp')
  .../shims/apple-tool-lines/appintentsnltrainingprocessor \
     --infoplist-path ".../Ice Cubes.app/Info.plist" ... --archive-ssu-assets
2026-12-07 01:53:49.639 appintentsnltrainingprocessor: Starting AppIntents SSU YAML Generation
error: appintentsnltrainingprocessor: localized App Shortcuts require appintents-phrases.json
       in the Darwin SDK; import the SDK from a 'sweetpad sdk export' made on a Mac
** BUILD FAILED **
```

Observed on both `-sdk iphonesimulator` and `-sdk iphoneos` (identical error). The app binary,
`PlugIns/*.appex`, `Metadata.appintents/` and `.dSYM` are all produced before the failure.

## Reproduction
```bash
# pinned baseline (xtool 4af76c88 + Xcode 27.2 slim SDK)
git clone https://github.com/Dimillian/IceCubesApp && cd IceCubesApp
git checkout 98098b9c4b5928f89f338203193c2bf40ab7f38c
printf 'DEVELOPMENT_TEAM = QUALIFY00\nBUNDLE_ID_PREFIX = com.example.icecubes.qualification\n' > IceCubesApp.xcconfig
xcodebuild -project IceCubesApp.xcodeproj -scheme IceCubesApp -configuration Release \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
```

## Root cause / analysis
`appintentsnltrainingprocessor` (Xcode 27's SSU/NL asset generator) loads
`appintents-phrases.json` from the SDK. The campaign's encrypted "slim" Darwin SDK does not contain
it, so **any** app with localized App Shortcuts cannot finish a Release build, on device or simulator.
This is an SDK-artifact-completeness gap; the app builds correctly otherwise.

## Suggested fix (in our fork)
Ship `appintents-phrases.json` (and the sibling NL/SSU assets it references) inside
`darwin.artifactbundle/Developer/Platforms/*/…` during `xtool sdk install --slim` extraction, or
provide it via the `sweetpad sdk export` path the error names. A temporary, explicitly-labelled
mitigation is to skip the `AppIntentsSSUTraining` task for qualification builds — that changes
nothing in the shipped binary but must not be reported as a clean build.

## Impact
Phase B: Release builds of this app report failure although the product is complete; any app using
localized App Shortcuts is affected. Phase C–E can still run on the complete `.app`.
