# Kira Manga — Feature Coverage Inventory (Phase A)

Pinned source: `kira-manga/kira-app` @ `e1b93382d4df46a510fc22105dfad0917c8763d2`
(`main`, authored 2026-10-21T17:37:18Z, commit `fix(details): keep safe-area clearance at the scroll end [skip both]`).
Version: app `1.0.5` (`gradle.properties` `kira.appVersion`), iOS marketing version `1.0.7` (`iosApp/project.yml`).
Bundle id: `me.manga.kira` (Release), `me.manga.kira.debug` (Debug host).

Every row is derived from source in the pinned checkout, not from the project's own prose. Where the two
disagree, source wins and the disagreement is noted in `BUILD-ANALYSIS.md`.

## 0. Scope reality for a Linux-hosted simulator run

Three hard preconditions gate *content* features on any host, macOS included:

1. **Source activation link.** `:ui/.../sourceaccess/StartReadingScreen` + `StartReadingViewModel`
   (`OnActivate` → `ActivateSourceAccessUseCase`) gate all catalog browsing behind a pasted/claimed
   activation link. Debug iOS registers no URL schemes (`iosApp/Info-Debug.plist` has no
   `CFBundleURLTypes`), so the link must be pasted into the on-screen field.
2. **Source-config backend.** `KIRA_SOURCE_CONFIG_BASE_URL` (repo variable `https://api.kiramanga.me`)
   plus pinned X.509 keys (`KIRA_SOURCE_CONFIG_PINNED_KEYS`) sign the revision-6 bundled floor and the
   `/api/v2/source-config/manifest` refresh. Offline, the app must fall back to the bundled 12-source floor.
3. **Third-party origins.** The 12 active generic sources (Azora, Mangamello, Mangamello Plus, SwatManga,
   Lekmanga, Team X, DilarV2, 3asq, Demonicscans, Mangabuddy, Zazamanga, Tapas) are live scrapers against
   external sites; they are network-, geo- and anti-bot-dependent and are not under campaign control.

Consequence for qualification: a run without an issued activation link can still exercise **onboarding,
theming, language, library/history/downloads/statistics/backup/settings surfaces and all persistence**, but
**cannot** open a real manga. Content-path rows below are labelled `ACTIVATION` and are `UNVERIFIED` unless a
link is supplied at dispatch time (`activation_link` input).

## 1. Navigation surface (24 routes, `composeApp/.../navigation/Screen.kt`)

| ID | Route key | Screen implementation | Entry point | Content needed |
|---|---|---|---|---|
| F-01 | `Screen.Welcome` | `ui/welcome/WelcomeScreen.kt` | cold start, onboarding step 1 | no |
| F-02 | `Screen.Theme` / `ThemeRework` | `ui/themepicker/ThemeScreen.kt` | onboarding step 2, Settings → Theme | no |
| F-03 | `Screen.StartReading` / `Sources` | `ui/sourceaccess/StartReadingScreen.kt` | onboarding step 3, Home locked prompt | activation link |
| F-04 | `Screen.RepoSettings` | `RepoSettingsScreenRoute` | onboarding step 4 | no |
| F-05 | `Screen.Home` | `ui/home/HomeScreen.kt` (+ `FeaturedCarousel`, `HomeFeedRow`, `HomeFeedGridCard`, `SourceTabsRow`) | bottom bar | ACTIVATION |
| F-06 | `Screen.Library` | `ui/library/LibraryScreen.kt` (+ options sheet, empty content, source brand) | bottom bar | no (populated by content) |
| F-07 | `Screen.History` | `ui/history/HistoryScreen.kt` | bottom bar | no |
| F-08 | `Screen.Updates` | `ui/updates/UpdatesScreen.kt` (+ `UpdatesRowActions`) | bottom bar | ACTIVATION |
| F-09 | `Screen.Setting` | `ui/settings/SettingsScreen.kt` | bottom bar | no |
| F-10 | `Screen.MangaDetails` / `MangaDetailsRework` | `ui/details/DetailsScreen.kt` | Home/Library/Search row tap | ACTIVATION |
| F-11 | `Screen.ChapterImagesFragment` / `ChapterImagesRework` | Compose reader `ui/reader/ReaderScreen.kt`; **iOS ships the native UIKit reader** (`iosApp/iosApp/NativeReader/`) through `ReaderHostSwitch` | Details → chapter row | ACTIVATION |
| F-12 | `Screen.WebView` | `core/webview/WebViewHost.ios.kt` (WKWebView) + `CloudflareChallengeSolver` | reader "Open in WebView", source browser | ACTIVATION |
| F-13 | `Screen.DownloadsRework` | `ui/downloads/DownloadsScreen.kt` | Settings → Downloads; chapter download row | ACTIVATION |
| F-14 | `Screen.BackupRework` | `ui/backup/BackupScreen.kt` | Settings → Backup; Library scoped export | no |
| F-15 | `Screen.WhatsNewScreen` / `WhatsNewRework` | `ui/whatsnew/WhatsNewScreen.kt` | post-update gate, Settings → What's new | network (backend `whats-new` JSON) |
| F-16 | `Screen.StatisticsRework` | `ui/statistics/StatisticsScreen.kt` | Settings → Statistics | no |
| F-17 | `Screen.AboutRework` | `ui/about/AboutScreen.kt` | Settings → About | no |
| F-18 | `Screen.LanguageRework` | `ui/language/LanguageScreen.kt` (11 locales) | Settings → Language | no |
| F-19 | `Screen.ComplaintRework` | `ui/complaint/ComplaintScreen.kt` (+ action dialogs, status chips) | Settings → Feedbacks and complaints | backend + Firebase (Release) |
| F-20 | `Screen.ComplaintAdminRework` | `ui/complaint/admin/AdminComplaintScreen.kt` | Settings → admin section when `Admin.isAdmin` | backend (admin) |
| F-21 | `Screen.SourceCatalogDiagnostics` | `ui/sourcecatalog/SourceCatalogDiagnosticsScreen.kt` | Settings → Source catalog | no |
| F-22 | `Screen.CrashDiagnostics` | `ui/diagnostics/CrashDiagnosticsScreen.kt` | Settings → crash diagnostics section (debug) | no |
| F-23 | Search (route-less surface invoked from Home/Library) | `ui/search/SearchScreen.kt` (+ filter sheet, drafts) | Home/Library search icon | ACTIVATION |
| F-24 | Source management | `ui/sources/SourcesScreen.kt` | Settings → Sources | no |

## 2. Functional feature matrix

Statuses here are the **qualification intent**; measured results live in `REPORT.md` §5 and are all
`UNVERIFIED` while the build lane is blocked.

| ID | Feature | Source of truth | Simulator-testable | Method |
|---|---|---|---|---|
| F-01 | First-run onboarding wizard (Welcome → Theme → Sources → Library) | `WelcomeScreen`, `ThemeSelectionScreenRoute`, `StartReadingScreenRoute` | yes | AX labels + taps, cold launch, restart to prove one-time gate |
| F-02 | Theme picker: Light / Dark / System / pure-black AMOLED, custom theme | `ThemeScreen`, `SettingsScreen` (`PURE_BLACK`, `THEME_CUSTOM`) | yes | toggle + screenshot luminance probe |
| F-03 | Source activation (paste link, invalid-link error, locked Home prompt) | `StartReadingViewModel`, `ActivateSourceAccessUseCase` | yes (invalid path); valid path needs link | text insert + assert `start_reading_invalid_link` |
| F-04 | Home feed: per-source tabs, featured carousel, rows, grid, fast scroller | `HomeScreen`, `SourceTabsRow`, `VerticalFastScroller` | ACTIVATION | AX tree + swipe + scroll-then-assert |
| F-05 | Search: query, filter sheet (genres/status/etc.), drafts, result grid | `SearchScreen`, `SearchFilterSheet` | ACTIVATION | text insert + filter toggles + result count |
| F-06 | Details: cover hero, metadata, chapter list, bookmark, share, download batch | `DetailsScreen` | ACTIVATION | AX labels, tap chapter, long-press sheet |
| F-07 | **Native iOS reader**: continuous/webtoon + paged, RTL/LTR/vertical modes, pinch zoom, scrubber, next/prev chapter, open-in-WebView | `iosApp/iosApp/NativeReader/*` + `ReaderViewModel`, `ReaderNativeBridge` | ACTIVATION + harness factory | image-load assertions, mode picker, swipe paging, 2× zoom |
| F-08 | Image loading pipeline (Coil 3.5.0, `PlatformNetworkFetcher.ios.kt`, decode hints) | `composeApp/iosMain/.../images/` | ACTIVATION | cover grid renders; no placeholder after load |
| F-09 | AVIF decode (ImageIO) and WebP encode (vendored libwebp, CBZ) | `platform/iosMain/image/IosAvif*`, `cbz/IosLibWebpEncoder` | yes for encode path via download; decode needs AVIF content | Mach-O `libwebp.a` presence + download+CBZ verification |
| F-10 | Chapter downloads: background `NSURLSession` engine, CBZ finalize, cancel/retry/delete, resume | `data/download/.../BackgroundUrlSessionDownloadRepository`, `platform/.../download/*` | PARTIAL in harness (no `AppDelegate` background hooks) | enqueue → assert row states; cancel → assert cleanup |
| F-11 | Library: categories, sort/filter sheet, downloaded-only, incognito reading | `LibraryScreen`, `LibraryOptionsSheet`, `SettingsScreen` toggles | yes (empty/library states) | toggle + assert empty state + persisted |
| F-12 | Reading history + "continue reading" | `HistoryScreen` | no (needs content) | row presence after read |
| F-13 | Updates feed (new chapters, mark read) | `UpdatesScreen`, `UpdatesRowActions` | ACTIVATION | row actions |
| F-14 | Statistics (8 aggregates) | `StatisticsScreen` | yes (zeros) | AX values after seeding a read |
| F-15 | Backup export/import (full + scoped), merge semantics | `BackupScreen`, `IosBackupAcquisition`, `MangaBackupPolicy` | yes (file picker path is iOS-native) | export → re-import → assert library unchanged |
| F-16 | Settings toggles: downloaded-only, incognito, pure black, Kira compressor/LPM, navigation rows | `SettingsScreen` (`SettingsToggle`) | yes | toggle + relaunch → assert persisted |
| F-17 | Language: 11 locales, RTL (ar), live switch | `LanguageScreen`, `LocalAppLocale.ios.kt` | yes | switch to ar → assert mirrored layout + persisted |
| F-18 | What's new (pager, images, video, fullscreen) | `WhatsNewScreen` | network-dependent | pager swipe, dismiss |
| F-19 | Complaints / feedback (Firestore-backed; disabled in Debug iOS) | `ComplaintScreen`, `FirebaseServiceAvailability.ios.kt` | negative path only | submit in Debug → explicit failure message |
| F-20 | Admin complaints dashboard | `AdminComplaintScreen` | no (admin gate + backend) | — |
| F-21 | Source catalog diagnostics (provenance, revision, checksums) | `SourceCatalogDiagnosticsScreen` | yes | AX read of tier/revision |
| F-22 | Crash diagnostics harness | `CrashDiagnosticsScreen` | no (Release Crashlytics only) | — |
| F-23 | Cloudflare challenge solver / WebView recovery (two solver round-trips) | `CloudflareChallengeSolver`, `WebViewScreenRoute` | ACTIVATION | WebView opens, returns latched request |
| F-24 | Push deep links / FCM / FIAM | `AppDelegate` (Release only), `PushDestination`, `IosPushBridge` | no (no APNs on simulator; Debug compiles it out) | — |
| F-25 | Background library refresh (`BGAppRefreshTask`) | `AppDelegate` + `IosLibraryRefreshBridge` | no (BGTaskScheduler discretionary on simulator) | — |
| F-26 | Screenshot/page export to Photos (`NSPhotoLibraryAddUsageDescription`) | `ScreenshotProvider.saveBitmapBytesToGallery`, `ImageBitmapPngEncoder.ios.kt` | yes (add-only prompt) | tap export → assert prompt/failure path |
| F-27 | Persistence: Room 11 (`data/local`), DataStore prefs, Keychain | `DatabaseBuilder.ios.kt`, `SharedPrefsHelper`, `platform/Security` | yes | write → terminate → relaunch → assert |
| F-28 | Orientation + safe-area handling (portrait/landscape, scroll-end clearance) | `Info-Debug.plist` orientations, `KiraPageInsets`-style modifiers | yes | `device.rotate` + AX frame checks |
| F-29 | App lifecycle: cold/warm launch, background/foreground, terminate/relaunch | `iOSApp.swift`, `IosBackgroundBridge` | yes | UITA `app.launch`/`app.terminate` + `app.status` |
| F-30 | Accessibility tree quality (Compose semantics → AX) | whole UI | yes | AX dump: every interactive node has a label |

## 3. Apple framework / capability surface (for x86sim gap analysis)

From `iosApp/iosApp/*.swift` (13 `UIKit`, `SwiftUI`, `ImageIO`, `zlib`, `CryptoKit`, `BackgroundTasks`,
`UserNotifications`, `Darwin`, plus `FirebaseCore/Crashlytics/Messaging`) and the 110 `iosMain` Kotlin files
(`platform.Foundation/UIKit/CoreFoundation/CoreGraphics/Security/ImageIO`, `NSURLSession` background sessions):

| Capability | Where | Simulator expectation |
|---|---|---|
| SwiftUI `@main` + `UIApplicationDelegateAdaptor` | `iOSApp.swift` | present |
| UIKit native reader (UICollectionView/scroll, gestures, `UIActivityIndicatorView`) | `NativeReader/*` | present |
| `WKWebView` + JS challenge bridge | `WebViewHost.ios.kt` | present (WebKit verified in baseline) |
| Background `NSURLSession` + `BGTaskScheduler` (`BGProcessingTask`, `BGContinuedProcessingTask` iOS 26+) | `AppDelegate`, `IosBackgroundScheduler` | install OK; discretionary scheduling not exercised on simulator |
| `UNUserNotificationCenter` local notifications | `AppDelegate` delegate | local notifications present; remote push absent (no APNs) |
| Keychain (`SecItem*`) | `platform/Security` | present |
| ImageIO (`CGImageSource*`, AVIF) | `IosAvifImageSource` | runtime-dependent on ImageIO AVIF support |
| Photos add-only | `NSPhotoLibraryAddUsageDescription` | prompt present; write may be denied headless |
| StoreKit review request | `:platform` StoreKit facade | no-op/no store in simulator |
| CryptoKit + vendored libwebp/zlib | `NativeReader`, `IosLibWebpEncoder` | present |

No `NetworkExtension`, no app extensions, no widgets, no App Intents, no HealthKit, no camera/mic — the
framework surface is deliberately small and inside the baseline's verified set, **except** Firebase
(iOS-SDK SwiftPM) which is host-build-only and not needed by Debug behaviour.

## 4. Deferred / explicitly out-of-scope areas (owner-decided)

From `docs/HANDOFF.md` §11 and `iosApp/README.md`: Desktop product gaps, Android-only AdMob/WorkManager
stack, the 33 unconverted legacy sources, physical-device-only checks (push delivery, background download
completion across suspension, Photos export), and Stage-0 download/backup hardening flagged `NOT_RUN` by the
app owner. These are **not** qualification failures and are recorded as `source_inapplicable` / `UNVERIFIED`.
