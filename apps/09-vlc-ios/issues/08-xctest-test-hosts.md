# [xtool] XCTest bundles and test hosts are unsupported: no `.xctest`, no `TEST_HOST`, no `.xctestrun`

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P2 (blocks any unit/UI test qualification and the app's own test targets)
**Blocking scope:** test (and therefore the runtime verification of app-owned tests)
**Status:** CONFIRMED capability gap (source-verified)

---

## Summary

xtool can build applications and (in the SwiftPM path) app extensions, but it cannot build a
test bundle: there is no `.xctest` product type, no `TEST_HOST`/`BUNDLE_LOADER` support, and no
`.xctestrun` generation. The pinned SDK *does* contain XCTest (it is copied in by the SDK
installer), so the missing piece is the build/test harness, not the framework.

## Evidence (pinned revision, 193 Swift files)

```text
xctestrun                     0 hits
test-host / TEST_HOST         0 hits
BUNDLE_LOADER                 0 hits
.xctest                       0 hits
unit-test / ui-testing        0 hits
```

* The only `XCTest` references are in the SDK installer, which copies the frameworks into the
  artifact bundle: `Sources/XToolSupport/SDKBuilder.swift:708-737`
  (`XCTest.framework`, `XCTestCore.framework`, and a TODO about excluding dylibs while keeping
  "the XCTest ones").
* Product types are limited to application/app extension:
  `Sources/PackLib/XcodePacker.swift:108` derives `app` or `appex`; `Planner.ProductType` has
  `.application` and `.appExtension` only (`Sources/PackLib/Planner.swift:341-352`).

What VLC for iOS declares: `VLC-iOSTests` (`com.apple.product-type.bundle.unit-test`, sources in
`Buildsystem/Testing/Unit`: `PlaylistExpansionTests.m`, `GoogleDriveShortcutTests.m`,
`PreferenceSettingTests.swift`, `URLHandlerTests.swift`) and `VLC-iOSUITests`
(`com.apple.product-type.bundle.ui-testing`, `Buildsystem/Testing/UI/VLCTestMenu.swift`), both
with a test host, plus `VLC-iOS-Screenshots`.

Downstream consequence: `x86sim test --xctestrun <file>` (documented CI path) requires an
`.xctestrun` that only an Xcode build produces today, so even with a built app there is no
supported way to run this project's tests on the Linux simulator.

## Proposed solution

1. Add a `test` product kind: build `<Name>.xctest` (bundle with `CFBundlePackageType = BNDL`,
   `WRAPPER_EXTENSION = xctest`), linking XCTest from the SDK bundle.
2. Support `testHost`/`bundleLoader` and `TEST_TARGET_NAME`, injecting the host app's
   `@executable_path`/`__TESTHOST__` rpath so the bundle loads inside the app process.
3. Generate an `.xctestrun` (or the equivalent `x86sim` descriptor) describing test host,
   bundle, environment and arguments; document the `x86sim test` invocation.
4. For UI test bundles, allow `testTargetApp` to point at the app built by xtool.

## Acceptance criteria

* `xtool test --triple arm64-apple-ios-simulator` builds `VLC-iOSTests.xctest`, links it against
  the app, emits an `.xctestrun`, and `x86sim test --xctestrun …` executes the four VLC test
  classes with per-test results (JUnit XML optional).
* A deliberately failing assertion exits non-zero and reports the failing test name.
* `TEST_HOST` resolution is verified by loading the bundle in the host app (no
  "image not found" / missing symbol errors).
* UI test bundles run through the same path (XCUITest driver provided by `ui-test-actions` or
  `x86sim test`), at least for a single launch-and-assert scenario.

## Duplicate check

No existing issue at filing time.
