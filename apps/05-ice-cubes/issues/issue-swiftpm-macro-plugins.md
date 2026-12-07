# `x86sim dev test --xctest` cannot build packages that use Apple SDK macros (`@Model`, `#Preview`): `plugin for module 'SwiftDataMacros' not found`

**Component:** `x86sim` `ab4f73675` (`dev test --xctest` → `swift build --build-tests`)
**Runner:** `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml`
**Run:** 47887580979 · app `05-ice-cubes` (Ice Cubes `98098b9c…`)
**Related:** `ios-linux/xtool#46` (XCTest frameworks) — **that part is fixed**, see below

## Status of #46
With `XTOOL_SDK_ROOT` / `X86SIM_XCTEST_PLATFORMS` exported and the SDK preserving
`Developer/Library/Xcode/Agents`, the suites now get past framework discovery: each one compiles for
60–90 s instead of failing instantly with `no XCTest frameworks for iPhoneSimulator`. **The XCTest
resolution half of #46 is verified fixed.** What fails now is the package build itself.

## Actual
`x86sim dev test --xctest Packages/Models` compiles 126 files, then:

```
error: emit-module command failed with exit code 1 (use -v to see invocation)
…/Packages/Models/Sources/Models/SwiftData/Draft.swift:5:21: error: external macro implementation type
  'SwiftDataMacros.PersistentModelMacro' could not be found for macro 'Model()';
  plugin for module 'SwiftDataMacros' not found
…/Packages/Models/Sources/Models/SwiftData/LocalTimeline.swift:5:21: error: … 'Model()'; plugin for module
  'SwiftDataMacros' not found
(… every @Model type in Models/Sources/Models/SwiftData/*.swift …)
x86sim test: swift build --build-tests failed
```

All six suites (`Models`, `NetworkClient`, `Env`, `StatusKit`, `Account`, `Timeline`) fail the same
way (67–86 s each); `Models` is just the first to compile.

## Root cause
Apple SDK macros (`SwiftData`, `SwiftUI`, `FoundationModels`) are provided by the SDK's
`OpenAppleMacrosServer` plugin executables. The **Xcode project** path wires them explicitly (visible
in the build logs: `-load-plugin-executable …/OpenAppleMacrosServer#SwiftDataMacros`), but the plain
`swift build --build-tests` that `x86sim dev test` runs receives no `-load-plugin-executable` /
`-plugin-path`, so `swiftc` cannot resolve `@Model`.

## Reproduction
```bash
# inside campaign-14app-runner, phone booted, XTOOL_SDK_ROOT + X86SIM_XCTEST_PLATFORMS exported
x86sim dev test --xctest <checkout>/Packages/Models
# -> plugin for module 'SwiftDataMacros' not found -> swift build --build-tests failed
```

## Suggested fix
Pass the SDK macro plugins to the SwiftPM invocation, e.g. add to the test build:
`-Xswiftc -load-plugin-executable -Xswiftc "$SDKROOT/…/OpenAppleMacrosServer#SwiftDataMacros,SwiftUIMacros,FoundationModelsMacros,PreviewsMacros,TipKitMacros"`
(the exact list the xcodebuild path already uses), or set `SWIFT_PLUGIN_PATH`/`-plugin-path` to the
SDK's macro server directory before `swift build`.

## Impact
No SwiftPM/XCTest suite can be built for any package that uses Apple SDK macros — which includes
every app module in this campaign. Packages without macros (pure Foundation) are unaffected.
