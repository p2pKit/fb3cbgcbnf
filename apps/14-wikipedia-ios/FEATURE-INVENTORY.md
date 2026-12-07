# Feature Inventory — Wikipedia for iOS

Revision `b64bc6201c60bef3b4687aaae47d3f77185a5be1` (MIT). Counts are produced by
`apps/14-wikipedia-ios/audit/inventory.py`; every path below exists in that
checkout. "Runtime probe" states what Phases C–E can and cannot observe given the
build boundary documented in `BUILD-AUDIT.md`.

---

## 1. Swift ⇄ Objective-C interoperability

| Fact | Value |
|---|---|
| Objective-C implementation files | 165 `.m` |
| Objective-C headers | 174 `.h` |
| Objective-C LOC | 28,303 |
| Swift files / LOC | 1,670 / 274,335 |
| Bridging headers | `Wikipedia/Code/Wikipedia-Bridging-Header.h` (48 lines), `WikipediaUnitTests/Code/WikipediaUnitTests-Bridging-Header.h` |
| Modular framework | `WMF` (`WMF Framework/WMF.h` umbrella) |
| `.m` files importing `<WMF/...>` | 73 |
| `SWIFT_VERSION` | 5.0 project-wide (packages pin `swiftLanguageModes: [.v5]`) |

Representative mixed-language subsystems: `WMF Framework/MWKDataStore*` (Obj-C
Core Data store), `Wikipedia/Code/WMFLanguagesViewController.m` (consumed by
Swift `WMFLanguagesViewController+Extensions.swift`), `WMF Framework/WMFTheme`
(Obj-C theme constants feeding Swift `Theme.swift`), and
`Wikipedia/Code/WMFWebView.h` bridging `WKWebView` into Swift article code.

**Runtime probe:** the harness links the Swift packages but not the `WMF`
framework; the interop boundary itself is only exercised by a full app build,
which is blocked. Reported as *not exercised*, not as *broken*.

---

## 2. Complex native UI

- 834 files under `Wikipedia/Code`, 369 Swift files in `WMFComponents/Sources`.
- 17 storyboards, 52 XIBs, 5 asset catalogs.
- Mixed UIKit and SwiftUI: across the four local packages 148 files import
  `UIKit` and 216 import `SwiftUI` (repo-wide: 358 and 275); `WMFComponents`
  defaults every declaration to `@MainActor` via Swift
  `.defaultIsolation(MainActor.self)` (Package.swift:32).
- Four themes: `default`, `sepia`, `dark`, `black` (`WMF Framework/Theme.swift`).
- Column/flow layouts: `ColumnarCollectionViewLayout*.swift`; custom
  `UILabel`/`UITextView` accessibility containers (`LabelGroupAccessibilityElement.swift`).

**Runtime probe:** the harness renders a SwiftUI `List` with sections,
`NavigationStack`, custom accessibility elements, and an RTL row — enough to
exercise layout, text rendering, and semantic tree exposure, but not the app's
collection-view layouts.

---

## 3. WebKit article rendering (Page Content Service)

The article view is a `WKWebView` fed by Wikimedia's Page Content Service (PCS)
HTML, with a JS ⇄ native message bridge and a custom URL scheme handler.

| Component | Path |
|---|---|
| Article controller | `Wikipedia/Code/ArticleViewController.swift` (registers `setURLSchemeHandler(_:forURLScheme:)` at line 266) |
| Scheme handler | `Wikipedia/Code/SchemeHandler/SchemeHandler.swift` (`WKURLSchemeHandler`, PCS + offline cache) |
| JS bridge controller | `Wikipedia/Code/ArticleWebMessagingController.swift` |
| Script injection | `Wikipedia/Code/ActionHandlerScript.swift` |
| Reference/popover | `Wikipedia/Code/ReferenceShowing.swift`, `WMFReferencePanels.storyboard` |
| Offline HTML cache | `WMF Framework/PermanentlyPersistableURLCache.swift` |
| UI-test accessibility injection | `Wikipedia/Code/PageContentService+UITestAccessibilityScript.swift` |
| Files touching `WKWebView` | 24 |
| Files touching PCS | 19 |

**Runtime probe:** a `WKWebView` inside the app is the only way to observe PCS
rendering; blocked with the app. On Linux, WebKit availability is claimed by the
baseline (`BASELINE.md` §4); this qualification cannot confirm it for this app.

---

## 4. Networking

- `WMFData` service layer: `WMFBasicService` + `mediaWikiService` accessed via
  `WMFDataEnvironment.current` (`WMFData/Sources/WMFData/Service`).
- Legacy fetchers: `WMF Framework/MediaWikiFetcher.swift`, `Fetcher.swift`,
  `WMFFeedContentFetcher.swift`, `RelatedSearchFetcher.swift`,
  `WMFOnThisDayEventsFetcher.swift`, `MWKLanguageLinkFetcher.m`.
- Custom `URLCache` subclassing for permanent article/image caching
  (`PermanentlyPersistableURLCache.swift`, `Session.swift`).
- Deterministic fixtures for UI tests: launch argument
  `-WMFTestHTTPClientProfile` (`fixture-strict` default, `e2e` opt-in), plus
  `-WMFUITestOfflineRequests`.

**Runtime probe:** no network is required by the harness; the app's networking is
architectural review only. Live Wikipedia servers are never contacted.

---

## 5. Multilingual content

| Fact | Value |
|---|---|
| Languages in `Wikipedia/Code/wikipedia-languages.json` | 358 |
| Chinese variants in `wikipedia-language-variants.json` | 26 (`zh-Hans`, `zh-Hant`, `zh-cn`, `zh-tw`, `zh-hk`, …) |
| Native localisation bundles (`WMFLocalizations` package) | 117 `.lproj` |
| App localisation bundles (`Wikipedia/Localizations`) | 165 `.lproj` |
| `.strings` / `.stringsdict` | 512 / 120 |
| Language picker | `WMFLanguagesViewController.m` + `.xib`, `SearchLanguagesBarViewController.swift` |
| Language links | `MWKLanguageLinkController.m`, `MWKLanguageLinkFetcher.m` |
| Accept-Language mapping | `WMF Framework/MediaWikiAcceptLanguageMapping.json` |

**Runtime probe:** the harness counts `.lproj` bundles at runtime inside the linked
packages and asserts they are present in the built bundle — a real, observable
check of SwiftPM resource handling for the 117-bundle package.

---

## 6. Right-to-left layouts

- Dedicated scheme `RTL.xcscheme` with launch arguments `-AppleLocale he_IL` and
  `-AppleLanguages (he)`.
- RTL localisations shipped: Arabic (`ar`), Hebrew (`he`), Persian (`fa`), Urdu
  (`ur`), Yiddish (`yi`) — plus RTL-script variants inside other bundles.
- UI test plan ships a **`Hebrew (Sepia)`** configuration and a
  **`Vietnamese (Black)`**, **`German (Dark)`** configuration
  (`Test Plans/UITests.xctestplan`).
- App-level locale switching through `-WMFResetPreferredLanguages` and
  `-WMFUITestLanguageCode`.

**Runtime probe:** the harness renders Arabic and Hebrew strings inside an
explicitly right-to-left environment and exposes them as labelled elements, so
the UITA tree can confirm RTL text shaping and mirrored layout without the app.

---

## 7. Search

- `SearchViewController.swift`, `SearchResultsViewController.swift`,
  `SearchResultsLoader.swift`, `SearchResultsMapper.swift`,
  `SearchTabCoordinator.swift`, `SearchSettingsCoordinator.swift`,
  `SearchInstrumentation.swift`, `SearchLanguagesBarViewController.swift`.
- Semantic-search additions: `ArticleViewController+SemanticSearch.swift`,
  `WMFData/Sources/WMFData/Data Controllers/Semantic Search`.
- Recent searches persisted in Obj-C: `MWKRecentSearchList.m`.

**Runtime probe:** search needs the app; the harness has no search surface. The
UITA script's search scenario is ready and will run only if a real `.app` build
ever exists.

---

## 8. Image handling

- `SDWebImage` 5.21.3 as the async image pipeline; `ImageCacheController.swift`,
  `ImageCacheDBWriter.swift`, `ImageFetcher.swift`, `ImageDownload.swift`.
- Galleries: `MediaListGalleryViewController.swift`, `WMFImageGalleryViewController`.
- Animated GIFs via `FLAnimatedImage+SafeForSwift.m`.
- Article images: `ArticleFullWidthImageCollectionViewCell.swift`,
  `ArticleRightAlignedImageCollectionViewCell.swift`.

**Runtime probe:** the harness checks that the `SDWebImage` classes are registered
in the linked runtime and that a compiled `Assets.car` exists in the bundle.

---

## 9. Offline reading

- Reading lists: `ReadingListsController.swift`, `ReadingListsCoordinator.swift`,
  `ReadingListDetailViewController.swift`, `ReadingListsCollectionViewCell.swift`,
  `ReadingListImporter.swift`, `ShareReadingListCoordinator.swift`.
- Article cache: `ArticleCacheController.swift`, `ArticleCacheDBWriter.swift`,
  `CacheController.swift`, `PermanentlyPersistableURLCache.swift`.
- Background refresh: `UIBackgroundModes = fetch, processing`
  (`Wikipedia/Wikipedia-Info.plist`), `BackgroundFetcher.swift`.
- Persistence: 8 Core Data models + 1 mapping model; 71 Swift files import
  `CoreData`; no direct `SQLite3` usage (Core Data only).

**Runtime probe:** the harness attempts to load a compiled Core Data model
(`.momd`) from any nested bundle and reports entity count or the load error. This
is the single most useful empirical signal available without the app: SwiftPM on a
non-Apple host has no `momc`, so a `.xcdatamodeld` resource may reach the bundle
uncompiled.

---

## 10. Accessibility

- 159 files reference `UIAccessibility` / `accessibilityLabel` /
  `accessibilityIdentifier`; 28 files use `UIFontMetrics` / Dynamic Type.
- Custom container elements (`LabelGroupAccessibilityElement.swift`,
  `ExploreCardCollectionViewCell.swift`).
- Web-content accessibility injection for UI tests
  (`PageContentService+UITestAccessibilityScript.swift`, `aria-label` +
  `data-wmf-uitest-accessibility-label`).
- UI test target: 35 Swift files, 147 unit-test source files, 4 test plans.

**Runtime probe:** the harness exposes every probe row as a single accessibility
element with a stable identifier and a `PASS/FAIL/INFO` label; the UITA scenario
reads those labels back and also computes a labelled/interactive-node ratio from
the live tree.

---

## 11. Deterministic launch surface (for future app-level runs)

15 test-only launch arguments exist, including `-WMFAppThemeName`,
`-WMFTestHTTPClientProfile`, `-WMFUITestLanguageCode`, `-WMFUITestReadingListsSeed`,
`-WMFUITestOfflineRequests`, `-WMFSuppressHomeOnboardingForTesting`,
`-WMFResetPreferredLanguages`. These are the hooks a future app-level
qualification should use for theme, locale, offline, and onboarding determinism —
they are recorded here so that work is not re-derived.
