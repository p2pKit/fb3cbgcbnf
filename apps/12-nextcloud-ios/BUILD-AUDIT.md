# Nextcloud for iOS — Build-System Audit

**Pinned app:** `nextcloud/ios@3171ade58735a5e376f155e5bdc874d65bc27ea1`
**Pinned platform:** xtool `4af76c8807293861beb9fe948b781477ec3d35bf` · x86sim `0b82626e615b3f3547b6d52e8d2c9a41e78e8391` · Xcode 27.2 / 27B52 · Swift 6.4.3 · iOS 27.2 (24B8117)

This audit is read-only. It was produced by `audit_project.py`, which parses
`Nextcloud.xcodeproj/project.pbxproj` and the pinned xtool source. The machine-readable
result is [`audit.json`](./audit.json); the generated external manifest is
[`xtool.yml`](./xtool.yml).

---

## 1. What the project requires

- **12 native targets:** one application, eight app extensions (seven Foundation extensions and
  one ExtensionKit extension), and three test bundles.
- **Main app target:** 455 Swift sources, 4 Objective-C `.m` sources, one shared
  `.intentdefinition`, 49 localized `Intent.strings` generated-resource references, and 208
  resource entries (26 storyboards, 25 xibs, 98 `.strings`, 49 `.stringsdict`, 2 asset catalogs,
  an Icon Composer `.icon`, and root files such as the Firebase plist).
- **Swift package graph:** 36 resolved pins, 23 of them source-built (NextcloudKit, Realm,
  Realm Core, GRDB, Alamofire, SwiftUI helpers, …) and 13 distributed as binary frameworks
  (Firebase/Google binary distributions, OpenSSL-Package, VLCKit).
- **Mixed-language target:** `SWIFT_INSTALL_OBJC_HEADER = YES`; four Objective-C files import
  `NCBridgeSwift.h`, which imports the Swift-generated `Nextcloud-Swift.h`. One of them also
  includes OpenSSL headers (`<OpenSSL/OpenSSL.h>`, `<openssl/provider.h>`, …).
- **Apple-only build tools:** `intentbuilderc` (`.intentdefinition`), `actool` + Icon Composer
  (`.icon`), Interface Builder for `.xib`, and `xcodebuild build-for-testing` for the test
  bundles.
- **No CocoaPods, Carthage, Tuist, Bazel, or shell build phases.** All third-party code is
  SwiftPM; the Xcode project has zero `PBXShellScriptBuildPhase` entries.

These are good properties for an external build, but the project is still an Xcode project
with extension products and code-generation phases, not a SwiftPM package.

---

## 2. Capability mapping against pinned xtool

| Requirement | Pinned xtool capability | Result |
|---|---|---|
| Declarative host build from an Xcode project | `xtool.yml` v2 `host:` with explicit sources/Info.plist/entitlements | **Supported** (`PackSchema.OriginalHost`, `OriginalHostBuildOperation`) |
| Swift + Objective-C in one host | `OriginalHostCompiler` accepts `.swift`, `.m`, `.mm`, `.c`, a bridging header, and extra flags | **Partially supported** — but see B1 |
| App extensions | `extensions:` exists for the SwiftPM (v1) product planner; the v2 host assembler builds one `.app` | **Not supported for this project** (B3); ExtensionKit explicitly unsupported (`Appex.md:81`) |
| `.xcassets` / `.storyboard` / `.strings` | `NativeResourceCompiler` accepts exactly these three | **Supported** |
| `.xib` | `NativeResourceCompiler` has no xib input (only `.storyboard`) | **Not supported** (B4) |
| `.stringsdict` | Only `.strings` are parsed | **Not supported** (B4) |
| `.intentdefinition` | No intent compiler on Linux | **Not supported** (B2) |
| Icon Composer `.icon` | `iconPath` accepts a PNG; no `.icon` compiler | **Not supported** (B4) |
| SwiftPM source dependencies | v2 `frameworks.producer` is `gradle` or `prebuilt` only | **Not supported as-is** (B5) |
| Binary `.xcframework` dependencies | `prebuilt` producer with `xcframeworkPath`/`frameworkPath` | **Supported in principle** |
| Unit/UI test bundles | No test product in the v2 path; x86sim `test` needs an `.xctestrun`/`.xctest` | **Not supported** (B6) |
| Device `.ipa` / `.dSYM` | `xtool dev build --triple arm64-apple-ios --ipa`, `host.emitDSYM` | **Supported if the host links** |

Citations are from the pinned xtool checkout:

- `Sources/PackLib/OriginalHostCompiler.swift:80-105` — compiler flags; no
  `-emit-objc-header` pass.
- `Sources/PackLib/OriginalHostCompiler.swift:156-185` — Objective-C objects are compiled
  before the Swift link step.
- `Sources/PackLib/NativeResourceCompiler.swift:27-45` — only `.xcassets`, `.storyboard`,
  `.strings`.
- `Sources/PackLib/PackSchema.swift:90-92` — `FrameworkProducerKind = gradle | prebuilt`.
- `Sources/XToolSupport/OriginalHostBuildOperation.swift:125-263` — assembles one app bundle;
  never consumes `schema.extensions`.
- `Documentation/xtool.docc/Appex.md:81` — “xtool doesn't support ExtensionKit yet”.

---

## 3. Blockers (static, with the exact inputs)

### B1 — Swift/Objective-C two-phase build

The app target sets `SWIFT_INSTALL_OBJC_HEADER = YES`. The Objective-C files import the
generated Swift header through `iOSClient/NCBridgeSwift.h`:

```
iOSClient/Networking/E2EE/NCEndToEndEncryption.m
iOSClient/PushNotification/NCPushNotificationEncryption.m
iOSClient/Extensions/UIImage+animatedGIF.m
iOSClient/Utility/NYMnemonic/NYMnemonic.m
```

`NCEndToEndEncryption.m` calls `NCUtilityFileSystem`, a Swift type, so the import is not
optional. The bridging header `iOSClient/Nextcloud-Bridging-Header.h` brings the Objective-C
headers into Swift. Xcode breaks this cycle with two compiler passes: Swift first emits
`Nextcloud-Swift.h`, then Objective-C compiles against it.

Pinned xtool compiles Objective-C first (`OriginalHostCompiler.swift:156-185`) and never emits
the Swift header. The expected first failure is therefore at the Objective-C compile, not at
Swift. This is a structural limitation, not a flag that can be added externally: the generated
header must exist before the Objective-C objects, and producing it requires compiling the Swift
host, which requires the Objective-C modules and all 23 source dependencies.

### B2 — `.intentdefinition` code generation

The app, Widget and WidgetDashboardIntentHandler targets all compile the shared
`Widget/Intent/Base.lproj/Intent.intentdefinition`. Xcode's `intentbuilderc` emits the intent
classes and the localized `Intent.strings` resources. There is no Linux implementation in the
pinned toolchain. Even if B1 were solved, the app target would reference missing generated
types.

### B3 — Extension graph and ExtensionKit

Eight extension bundles must be embedded in `Nextcloud.app/PlugIns` (plus the app's embed
frameworks phases). The v2 host path builds one app and does not read `schema.extensions`; the
v1 SwiftPM planner can create `.appex` products but has no mixed-language host support and
cannot represent this target graph. `BackgroundUploadExtension` is
`com.apple.product-type.extensionkit-extension` (`EXAppExtensionAttributes`,
`com.apple.photos.background-upload`), which the pinned xtool documentation explicitly excludes.

### B4 — Resource compilation gaps

- 25 `.xib` files (cells, headers, footers, pickers) are Interface Builder documents, not
  storyboards. Copying them raw leaves unloadable nibs.
- 49 `Localizable.stringsdict` files (107 total across the repository) carry plural rules; xtool
  has no `stringsdict` compiler.
- `AppIcon.icon` is an Icon Composer bundle (`icon.json` + SVG layers), not a PNG or an asset
  catalog app-icon set. xtool's `iconPath` accepts only a PNG.
- 26 storyboards and 2 asset catalogs are supported.

### B5 — Source-built SwiftPM dependencies

NextcloudKit, Realm/Realm Core, GRDB, Alamofire, LucidBanner, MarkdownKit, SwiftRichString,
SwiftyJSON, SwiftyXMLParser, PopupView, TagListView, TLPhotoPicker, GzipSwift, KeychainAccess,
Mantis, DropDown, EasyTipView, swift-collections, Swifter and the Firebase source package must
be cross-built before the host link. The v2 manifest cannot consume SwiftPM products. A faithful
attempt would require an external dependency staging build (per-package `swift build` for
`arm64-apple-ios-simulator`/`arm64-apple-ios`, module maps, static archives, and Realm Core's
C++ build) and then linking those artifacts through `extraSwiftFlags`/`extraLinkerFlags` or the
`prebuilt` framework entries.

### B6 — Test bundles

`NextcloudUnitTests` contains 36 Swift Testing files that use `@testable import Nextcloud`. The
external host build emits an executable, not a testable module plus `.xctest` bundle. Without
`xcodebuild build-for-testing`, there is no `.xctestrun` for `x86sim test`. UI and integration
test bundles have the same problem. External UITA automation is independent of XCTest and is
still planned for Phases C–E once an app can be launched.

### B7 — Missing Firebase plist

`GoogleService-Info.plist` is referenced from the resource phase with
`sourceTree = SOURCE_ROOT`, but it is not in the repository. Upstream's own `xcode.yml`
downloads Firebase's public mock plist before building. The qualification harness performs the
same download; this is an app CI convention, not a platform defect.

---

## 4. What would be needed to produce a faithful build

1. A two-phase mixed-language compile with `-emit-objc-header` before the Objective-C pass, or
   an upstream SwiftPM/CocoaPods-style module split that removes the cycle.
2. A Linux implementation of `intentbuilderc`, or a pinned generated-source artifact published
   by upstream.
3. App-extension and ExtensionKit support in the external host assembler (or a SwiftPM-native
   project layout).
4. Native `.xib`, `.stringsdict` and Icon Composer support in the resource compiler.
5. A SwiftPM-product producer (or pre-staged cross-built frameworks) for the 23 source packages.
6. A test-bundle product plus `.xctestrun` generation for `x86sim test`.

The concrete platform gaps discovered here are filed as
[ios-linux/xtool#20](https://github.com/ios-linux/xtool/issues/20) (Objective-C header search and
bridging-PCH framework search paths, xtool v2) and
[ios-linux/xtool#30](https://github.com/ios-linux/xtool/issues/30) (Swift Build `ibtool` refuses a
standalone `<barButtonItem>`), with this application as the exact repro.

None of these may be implemented by this qualification effort: the app, xtool, x86sim and
Apple SDKs are read-only. The honest verdict is therefore a build-system block, with the exact
failing stage captured in the Actions evidence.

---

## 5. Empirical build attempt

The centralized `campaign-14app-runner.yml` was dispatched with:

```
agent_branch=agent-12-nextcloud-ios
app_slug=12-nextcloud-ios
script_relpath=apps/12-nextcloud-ios/run-qualification.sh
phase=build
mode=both
provision_x86sim=true
fetch_ios_runtime=false
```

`run-qualification.sh` first tries Apple's open-source Swift Build through
`x86sim dev setup swiftbuild` and a Linux `xcodebuild`; if that does not produce a `.app`, it
falls back to the pinned `xtool.yml` v2 host. The native route reached resource compilation after
resolving the project, SDK, 124-target graph, SwiftPM packages and Realm:

```
CompileXIB .../TLPhotoPicker/.../TLPhotosPickerViewController.xib
error: <barButtonItem> isn't a view SweetPad's ibtool compiles yet
```

That is a new, independent blocker filed as
[ios-linux/xtool#30](https://github.com/ios-linux/xtool/issues/30) (Swift Build `ibtool` content
gap), not a defect of the application. The coordinator’s first fix (x86sim PR #51, `69199475a`)
removed the original `<barButtonItem>` error, but the strip/inject step still leaves an
unresolved connection destination (`sqJ-Z7-zxj`), so the build still stops at the same xib; run
47742681260 records the verification. The xtool fallback then produced this chain:

| Run | Change | Observed failure |
|---|---|---|
| [47727533430](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727533430) | first attempt | harness bug: Firebase mock plist parsed as JSON |
| [47728166043](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728166043) | plist fixed | `'NCEndToEndEncryption.h' file not found` while building the bridging-header PCH; no header search paths |
| [47728847580](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728847580) | header-map paths added | `'OpenSSL/OpenSSL.h' file not found`; binary package was not staged |
| [47729695575](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729695575) | OpenSSL xcframework declared | still `'OpenSSL/OpenSSL.h' file not found`; `swiftc -F` is not forwarded to the Clang importer |
| [47730256347](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730256347) | `-Xcc -F` importer path added | **`no such module 'NextcloudKit'`** after a 5-minute whole-module compile |
| [47732591252](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732591252) | status-reporting fix; same build | same `NextcloudKit` failure (canonical xtool artifact) |
| [47735960273](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47735960273) | native Swift Build `xcodebuild` | `CompileXIB` refuses `<barButtonItem>` in `TLPhotosPickerViewController.xib` (ios-linux/xtool#30) |
| [47742681260](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47742681260) | native, x86sim PR #51 | original error gone; `connection destination sqJ-Z7-zxj isn't in this nib` (same #30) |

The last run is the decisive empirical result: with the bridging header and OpenSSL resolved, the
Swift host cannot see the source-built SwiftPM modules. That is B5, exactly as predicted. The
next structural wall is B1: even if every module were staged, the Objective-C pass in
`OriginalHostCompiler` has no include paths and no generated `Nextcloud-Swift.h`, so the four
Objective-C files cannot compile with the pinned tool. The build therefore cannot reach a `.app`
by any permitted external configuration.

Evidence is preserved in the run artifact `campaign-12-nextcloud-ios-evidence`
(`logs/build-debug-simulator.log`, `build/audit.json`, `build/SUMMARY.md`, `build/xtool-debug.yml`).

---

## 6. Positive findings

- No shell build phases, no CocoaPods/Carthage/Tuist/Bazel: every dependency is declared in
  `Package.resolved`, so the dependency set is reproducible.
- The app entry point is a normal `@main` `UIApplicationDelegate` with a `SceneDelegate`, not a
  custom runtime.
- Deployment target 17.0 is well below the pinned iOS 27.2 runtime.
- The upstream project already has a CI-proven way to create the required Firebase plist and a
  local Nextcloud server; the harness reuses both conventions.
- The app uses standard public frameworks (FileProvider, UniformTypeIdentifiers, QuickLook,
  PDFKit, AVFoundation, BackgroundTasks, LocalAuthentication, Photos, WidgetKit), which are the
  right surface for x86sim verification once the build is unblocked.
