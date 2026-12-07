# Build-System Audit — Wikipedia for iOS on `xtool` (Linux)

Application: `wikimedia/wikipedia-ios` @ `b64bc6201c60bef3b4687aaae47d3f77185a5be1`
(2026-12-04, `Merge pull request #6475 from wikimedia/fix/reading-list-split-toast-crash`).
Platform: `xtool 4af76c8807293861beb9fe948b781477ec3d35bf` + Xcode `27.2 / 27B52`
Darwin SDK, `Swift 6.4.3`, `LLVM/Clang/lld 20`, on `ubuntu-24.04`.

This audit separates three questions that are easy to conflate:

1. what the repository **requires from its build host** (facts, read from the repo);
2. what the pinned **`xtool` fork can express** (facts, read from the pinned source);
3. what therefore **can and cannot be built externally without touching app sources**.

Nothing here is a judgement about code quality. Every claim cites a path in the
pinned app checkout or in the pinned `ios-linux/xtool` tree.

---

## 1. Structure of the build

`Wikipedia.xcodeproj/project.pbxproj` is 15,966 lines and declares **12 native
targets**:

| # | Target | Product type | Role |
|---|---|---|---|
| 1 | `Wikipedia` | `application` | production app |
| 2 | `Alpha` | `application` | internal app variant |
| 3 | `Experimental` | `application` | design-review variant |
| 4 | `WMF` | `framework` | Objective-C + Swift shared framework |
| 5 | `WidgetsExtension` | `app-extension` | WidgetKit extension |
| 6 | `ContinueReadingWidget` | `app-extension` | second WidgetKit extension |
| 7 | `NotificationServiceExtension` | `app-extension` | `com.apple.usernotifications.service` |
| 8 | `Wikipedia Stickers` | `app-extension.messages-sticker-pack` | iMessage sticker pack |
| 9 | `WikipediaUnitTests` | `bundle.unit-test` | hosted unit tests |
| 10 | `WikipediaUITests` | `bundle.ui-testing` | XCUITest target |
| 11 | `localization` | `tool` | macOS command-line localisation tool |
| 12 | `languages` | `tool` | macOS command-line language tool |

Plus **4 local Swift packages** consumed by the project
(`WMFComponents`, `WMFData`, `WMFLocalizations`, `WMFTestKitchen`) and **6 remote
SwiftPM dependencies** pinned in
`Wikipedia.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`:
CocoaLumberjack 3.9.0, HCaptcha 2.13.0, Rive 6.29.0, RxSwift 6.10.2,
SDWebImage 5.21.3, swift-log 1.6.4.

There is **no `Package.swift` at the repository root**: the app itself is only
expressible as an Xcode project. `xcodebuild` does not exist on Linux, so the app
target has to be reproduced either by the pinned fork's *Option A* external
manifest (`xtool.yml` v2 `host:`) or not at all.

### Source and resource surface

| Surface | Count |
|---|---|
| Swift files / LOC | 1,670 / 274,335 |
| Objective-C `.m` / `.h` / LOC | 165 / 174 / 28,303 |
| Targets / schemes | 12 / 14 |
| Storyboards | 17 |
| XIBs | 52 |
| Asset catalogs (`.xcassets`) | 5 |
| **Icon Composer bundles (`.icon`)** | **3** |
| Core Data models (`.xcdatamodeld`) | 8 |
| Core Data mapping models (`.xcmappingmodel`) | 1 |
| `.strings` / `.stringsdict` | 512 / 120 |
| App `.lproj` / package `.lproj` | 165 / 117 |
| Entitlements files | 4 |
| Bundled resources in build phases | 596 |

---

## 2. Host requirements embedded in the project

### 2.1 A macOS-host build step is unavoidable (hard blocker)

The `WMF` framework target — which every app variant links — runs a shell build
phase named **Update Localizations**:

```
project.pbxproj:9077   shellScript = "\"$SRCROOT/scripts/sync_localizations.sh\" \"$SRCROOT\"\n";
```

That script compiles a **macOS** Swift tool during the build:

```bash
# scripts/sync_localizations.sh:25
xcrun --sdk macosx swiftc -Onone \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  "$TOOL_SOURCE_DIR/main.swift" "$TOOL_SOURCE_DIR/localization.swift" \
  -o "$BUILD_DIR/sync_localizations"
"$BUILD_DIR/sync_localizations" "$@"
```

`xcrun --sdk macosx` requires the macOS SDK and a Darwin host toolchain. On
Ubuntu there is no `xcrun`; `BASELINE.md` §4 states `MacOSX.platform` presence in
the encrypted store is itself an open question, and this phase needs the
**macOS** SDK, not the iOS one. It also writes into the repository
(`sync_localizations.sh` regenerates localisation sources), which the read-only
policy forbids us from triggering against the app tree in any case.

The remaining shell phases are benign on Linux (`SwiftLint` — no-ops when absent;
`cp -R` of fixtures; `rm -rf` of six `.lproj` directories), but they are still
Xcode build-phase machinery, not SwiftPM build settings.

### 2.2 The Objective-C core is a modular framework, not loose sources

- `Wikipedia/Code/Wikipedia-Bridging-Header.h:1` is `#import <WMF/WMF.h>` with the
  in-repo comment *"without this, compilation fails with Abort trap: 6"*.
- 73 of the 165 `.m` files import the framework modularly (`#import <WMF/...>`).
- The framework has its own umbrella header (`WMF Framework/WMF.h`), 165 `.m`
  files, 8 Core Data models, an `.xcmappingmodel`, and its own resources.

Any external build must therefore produce a **`WMF.framework` module** first, or
rewrite those imports — and rewriting imports is a source modification, which is
prohibited.

### 2.3 The bundle is assembled by Xcode-specific compilers

| Resource kind | Count | Compiled by |
|---|---|---|
| `.xcassets` | 5 | `actool` |
| `.storyboard` | 17 | `ibtool` |
| `.xib` | 52 | `ibtool` |
| `.xcdatamodeld` | 8 | `momc` |
| `.xcmappingmodel` | 1 | `momc` |
| `.strings` | 512 | `plutil`-style compilation |
| `.stringsdict` | 120 | same |
| `.icon` (Icon Composer) | 3 | Xcode 26+ icon compiler |
| `.stickerpack` | 1 | `actool` sticker pipeline |

### 2.4 Entitlements and capabilities

`Wikipedia/Wikipedia.entitlements` requests `aps-environment`,
`com.apple.developer.associated-domains` (8 domains),
`com.apple.developer.in-app-payments` (Adyen merchant IDs),
`com.apple.developer.usernotifications.time-sensitive`, and three
`com.apple.security.application-groups`. All four targets use
`CODE_SIGN_STYLE = Automatic` with `DEVELOPMENT_TEAM = AKK7J2GV64`.

Unsigned/ad-hoc simulator builds do not need the team, but the app-group and
associated-domain entitlements are what the widget/notification extensions rely
on at runtime; the qualification must therefore report **which** entitlements
survive ad-hoc signing rather than assume none matter.

---

## 3. What the pinned `xtool` fork can express

Read from `ios-linux/xtool@4af76c88`.

### 3.1 Option A v2 schema (`Sources/PackLib/PackSchema.swift`)

`host:` accepts: `project`, `target`, `moduleName`, `executableName`, `sources`,
`assetCatalogs`, `appIcon`, `storyboards`, `stringsFiles`, `stringsOverrides`,
`processedResourcesDirectory`, `bridgingHeader`, `infoPath`,
`infoDefaults/Overrides`, `entitlementsPath`, `entitlementsOverrides`,
`simulatorEntitlementsOverrides`, `deploymentTarget`, versions, `emitDSYM`,
`swiftLanguageMode`, `swiftDefines`, `linkedFrameworks`, `linkedLibraries`,
extra Swift/linker flags.

`frameworks:` entries are **only** `producer: gradle | prebuilt` (Kotlin/Native or
a prebuilt `.xcframework`), and `extensions:` entries reference a **SwiftPM
product** plus an `Info.plist`.

### 3.2 Host source resolution (`Sources/XToolSupport/OriginalHostBuildOperation.swift`)

```swift
guard let explicit = host.sources, !explicit.isEmpty else {
    throw Console.Error(
        "xtool.yml (v2): explicit 'host.sources' are required for Linux compilation " +
        "(Xcode project phase discovery is not yet automatic for '\(host.project ?? "unknown")').")
}
```

The `project`/`target` keys do not drive compilation; an explicit file list is
mandatory and may contain only `.swift`, `.m`, `.mm`, `.c`. **No framework target
is built from sources**, and **no build phase is executed**.

### 3.3 Resource compilation (`Sources/PackLib/NativeResourceCompiler.swift`)

The pinned compiler accepts exactly three resource kinds:

```swift
for path in host.assetCatalogs ?? []        // .xcassets, via actool, --app-icon <name>
for path in host.storyboards ?? []          // .storyboard, via `x86sim tool ibtool` (strict)
for path in host.stringsFiles ?? []         // .strings, via StringsCompiler
```

There is no code path for `.xib`, `.xcdatamodeld`, `.xcmappingmodel`,
`.stringsdict`, `.icon`, `.stickerpack`, or arbitrary `.lproj` copying. A `.xib`
passed as a "storyboard" fails the `input(_:extension:)` guard; a
`.xcdatamodeld` is silently absent from the app bundle.

App icons: `iconPath` in `xtool.yml` is documented as *"must be a png"*, and
`appIcon` requires `assetCatalogs`. The app sets
`ASSETCATALOG_COMPILER_APPICON_NAME = "wikipedia-app-icon"` where
`wikipedia-app-icon.icon` is a `folder.iconcomposer.icon` bundle — an Xcode 26
Icon Composer asset with no PNG fallback in the repository.

### 3.4 Extensions

`Documentation/xtool.docc/Appex.md` shows the supported shape: an extension must
be a **SwiftPM target/product** (`products: [.library(name: "HelloWidget", ...)]`)
declared in `xtool.yml` as `extensions: [{product, infoPath}]`. The app's four
extensions are Xcode targets with their own `Info.plist`, entitlements, XIBs and
storyboards; only the two WidgetKit ones are plausibly re-expressible, and the
Messages sticker pack is not.

---

## 4. Verdict on external buildability

| Attempt | Feasible without editing app sources? | Why |
|---|---|---|
| `swift build` of the 4 local packages | **Yes** (attempted in Phase B) | genuine `Package.swift` manifests; only needs the Darwin SDK |
| App target via `xtool.yml` v2 `host:` | **No** | macOS `xcrun` build phase; modular `WMF` framework cannot be built as `frameworks[]`; 52 `.xib`, 9 Core Data artefacts, 120 `.stringsdict`, 3 Icon Composer bundles unsupported |
| App target with extensions + sticker pack | **No** | extensions must be SwiftPM products; sticker pack unsupported |
| App target `Info.plist` preprocessing | Partially | `$(SIGNING_DISAMBIGUATOR)`, `$(PRODUCT_MODULE_NAME)` substitutions are Xcode build settings; `infoOverrides` can mask them but not reproduce `UISceneDelegateClassName` module rewriting |
| Release `.ipa` + `.dSYM` from the app | **No** | follows from the above; unsigned `.ipa` packaging itself is supported |
| Release `.ipa` + `.dSYM` from the package harness | **Yes** | `xtool dev build --triple arm64-apple-ios --ipa` with `emitDSYM` |

**Conclusion.** The application is **blocked at the build-system level** by
requirements that the pinned toolchain does not express:
(1) a macOS-host build phase inside the linked `WMF` target,
(2) an Objective-C modular framework that the external manifest format cannot
build from sources,
(3) Xcode-only resource compilers for `.xib`, Core Data models, `.stringsdict`,
Icon Composer icons, and the Messages sticker pack, and
(4) app extensions that must be SwiftPM products.

This is a *build-expression* limitation, not evidence of a defect: the same
project builds under Xcode. It is recorded here as the honest scope boundary for
the runtime phases.

### What is still genuinely testable, and is what Phases B–E exercise

1. **The four local Swift packages** build with the pinned Linux toolchain
   (`apps/14-wikipedia-ios/manifest/`): this covers 555 Swift files of the
   application's real data, UI-component, and localisation layers, including
   SwiftUI, UIKit, Core Data (`WMFData.xcdatamodeld` resource), asset catalogs,
   and the `SDWebImage` / `Rive` binary dependencies.
2. **Runtime behaviour** of that linked stack on the iOS 27.2 simulator:
   install, launch, lifecycle, rotation, RTL layout, Dynamic Type, Core Data
   model loading, asset-catalog lookup, localisation bundles, and 1x/2x
   rendering metrics.
3. **The package unit tests** via `x86sim test --spm` (`WMFData`, `WMFComponents`,
   `WMFLocalizations` test targets).
4. **The external-manifest experiment** on the real app target, executed by
   `apps/14-wikipedia-ios/audit/generate_host_manifest.py` +
   `xtool dev build`, whose log is published as evidence of exactly where the
   expression fails.

---

## 5. What the platform actually did (measured, not inferred)

The central runner (`ios-linux/ios-linux-qualification` →
`campaign-14app-runner.yml`) provisioned the pinned toolchain, the decrypted
Xcode 27.2 slim SDK, `xtool`, `x86sim`, `actool` and `ui-test-actions`, then ran
`run-qualification.sh`. Three runs are relevant; the ledger is in `EVIDENCE.md`.

### 5.1 Swift compilation and app assembly work

| Attempt | Result |
|---|---|
| Minimal SwiftPM package with **no** resources (`probe-plain`) | **built in 67 s** → `xtool dev build` produces an `.app` |
| Application package `WMFLocalizations` (117 `.lproj`, strings only) | **built in 113 s** → `WikipediaLocalizationHarness.app` |

That settles the toolchain question: Darwin SDK installation, Swift 6.4.3
cross-compilation, linking with `ld64.lld`, Info.plist generation and `.app`
assembly all function on `ubuntu-24.04`.

### 5.2 Xcode-only resources do not compile

Five 12-line probe packages, each adding exactly one resource kind
(`audit/swb-resource-probe.sh`):

| Probe | Resource | Result | Tool the build asked for |
|---|---|---|---|
| `plain` | none | **pass**, 67 s | — |
| `strings` | `Localizable.strings` | manifest error in the first run (probe bug: `defaultLocalization`), re-run pending | none |
| `assets` | `Assets.xcassets` + 1×1 PNG | **fail**, 2 s | `actool` |
| `xib` | one trivial `.xib` | **fail**, 0 s | `ibtool` |
| `coredata` | one trivial `.xcdatamodeld` | **fail**, 3 s | `momc` |

Identical failure text in all three cases:

```
error: The command `(... /xtool/.xtool-tmp/actool --version --output-format xml1)` failed to launch.
       .../xtool/.xtool-tmp/actool is not an executable file.
error: Could not determine generated file paths for Core Data code generation:
       (... /xtool/.xtool-tmp/momc --dry-run ...) failed to launch.
       .../xtool/.xtool-tmp/momc is not an executable file.
error: Build failed
```

The same three tools are exactly what the application's own packages need:
`WMFComponents/Resources` (asset catalog, XIBs) and
`WMFData/Sources/WMFData/Resources/WMFData.xcdatamodeld`. The full harness
therefore fails in 7 s with the identical message, while the strings-only
harness builds.

`actool` is present in the runner (`ACTOOL_BIN=$RUNNER_TEMP/baseline-tools/bin/actool`,
built from `x86sim/tools/dev/actool`) and `x86sim tool ibtool` exists, yet the
Swift Build path neither resolves nor executes them; `momc` has no Linux
counterpart in the pinned image at all.

### 5.3 The app target remains blocked exactly as predicted

The external Option-A manifest, generated from the real project (889 sources),
fails in **0 seconds**:

```
Compiling original host 'WikipediaQualificationHost' for arm64-apple-ios17.0-simulator...
.../WMF Framework/Localization/WMFLocalization.m:1:9: fatal error: 'WMF/WMFLocalization.h' file not found
Error: exited(1)
```

This is the §2.2 prediction confirmed by the toolchain: the modular `WMF`
framework must exist before the app compiles, and the manifest format cannot
build it.

### 5.4 Revised build verdict

| Slice | Verdict |
|---|---|
| Application-owned package code (strings-only resources) | ✅ **builds** (Debug, arm64 simulator) |
| Packages carrying `.xcassets` / `.xib` / `.xcdatamodeld` | ❌ **blocked** by the Swift Build resource pipeline |
| Full application target | ❌ **blocked** (macOS build phase + modular framework + Xcode-only resources + extensions) |
| Device `.ipa` / `.dSYM` | ❌ not reached (no full app build) |
