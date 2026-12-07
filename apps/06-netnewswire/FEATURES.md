# NetNewsWire — Feature Inventory & Simulator Coverage Plan

**Pinned revision:** `70d7fd2ff0be060d0dee5cc2a1caade89ada8827`
This inventory drives Phase D of `REPORT.md`. Nothing below is reported as tested until a run records it.

## A. Feature inventory

### 1. Subscription and feed management
| Feature | Implementation | iOS surface | Simulator plan |
|---|---|---|---|
| Add RSS/Atom feed by URL | `iOS/Add/AddFeedView.swift`, `Account`/`FeedFinder` | toolbar **Add** → **Add Feed**, `URL` text field, **Add** | required: local HTTP RSS + Atom |
| Add folder | `iOS/Add/AddFolderView.swift` | **Add** → **Add Folder** | optional |
| Choose destination account/folder | `AddFeedContainerPickerView.swift` | **Choose Folder** | local account only |
| Feed refresh | `AccountManager`, `FeedFinder`, `RSWeb` | pull-to-refresh, 15-minute foreground refresh | required |
| Delete / rename feed or folder | `MainFeedCollectionViewController` context menu | long-press / swipe | optional |
| OPML import | `Shared/Importers`, `OPMLFile` | Settings → Accounts → **Import Subscriptions** | presence; round-trip if document picker works |
| OPML export | `Shared/Exporters`, `OPMLFile` | Settings → Accounts → **Export Subscriptions** | presence; round-trip optional |
| Default subscriptions on first run | `DefaultFeedsImporter`, `DefaultFeeds.opml` (force-unwrapped) | automatic | required: app must not crash |

### 2. Parsing
| Feature | Implementation | Plan |
|---|---|---|
| RSS 2.0 | `Modules/RSParser` + `Tidemark` | required: 3-item local RSS |
| Atom 1.0 | `Modules/RSParser` | required: local Atom document |
| JSON Feed / RSS-in-JSON | `Modules/RSParser` | static fixture available; not in the happy-path journey |
| Relative URL normalization | `RSParser`, `FeedFinder` | fixture `/feed-with-relative-links.xml` |
| HTML metadata / feed discovery | `Modules/HTMLMetadata`, `FeedFinder` | optional: add site URL instead of feed URL |

### 3. Reading
| Feature | Implementation | Plan |
|---|---|---|
| Timeline list | `iOS/MainTimeline`, `Shared/Timeline` | required |
| Article detail | `iOS/Article/ArticleViewController.swift` | required |
| WebKit rendering | `ArticleWebView.swift`, `Shared/Article Rendering` (`WKWebView`, `WKUserContentController`, custom scheme handlers) | required: verify `NNW-WEBKIT-OK-2026` or the article paragraph in the AX tree |
| Reader view / extractor | `ArticleExtractorButton.swift`, `ArticleExtractor` | optional |
| Read / unread | `ArticleStatus`, `MarkReadBehavior` | required: toolbar **Mark Article Unread** |
| Star / unstar | `ArticleStatus` | required: toolbar **Star Article** |
| Smart feeds (Today, All Unread, Starred) | `Shared/SmartFeeds` | required: **Starred** persistence check |
| Search (Here / All Articles) | `MainTimelineViewController` `UISearchController`, `ArticlesDatabase` FTS | required: search “Swift Concurrency” |
| Themes | `ArticleThemesManager`, 10 `.nnwtheme` bundles | required: select **Sepia**, screenshot |
| Text size / layout | `ArticleTextSize`, Timeline settings | optional |
| Share / open in Safari | `UIActivityViewController`, `SFSafariViewController` | optional |

### 4. Accounts and synchronization
| Feature | Implementation | Simulator applicability |
|---|---|---|
| Local (on-device) account | `Modules/Account/LocalAccount` | required (default) |
| Feedbin | `Account/Feedbin` | network credentials absent — not testable |
| Feedly | `Account/Feedly` (OAuth) | credentials absent — not testable |
| NewsBlur | `Modules/NewsBlur` | credentials absent — not testable |
| Reader API (FreshRSS/The Old Reader/etc.) | `Account/ReaderAPI` | credentials absent — not testable |
| Miniflux | `Account/Miniflux` | credentials absent — not testable |
| CloudKit sync | `Modules/CloudKitSync`, `Account/CloudKit` | **platform boundary**: no production iCloud account in the Linux simulator; UI presence only |

### 5. Persistence
| Store | Implementation | Plan |
|---|---|---|
| Feed/article database | SQLite via vendored FMDB (`Modules/RSDatabase`), `ArticlesDatabase` | required: feed + read/star state survive terminate/relaunch |
| Sync state | `Modules/SyncDatabase` | implicit |
| Settings | `AppDefaults` (`UserDefaults`) | theme/search settings persist |
| Keychain credentials | `Modules/Secrets`, `CredentialsManager` | local account only; keychain groups are ad-hoc on simulator |
| App Group container | `Shared/ShareExtension/*File`, `WidgetDataEncoder` | guarded; `SKIP_APP_GROUP_ACCESS` suppresses extension container startup |

### 6. Extensions, intents, and system integration
| Feature | Implementation | Status in this qualification |
|---|---|---|
| Share Extension | `iOS/ShareExtension`, `NetNewsWire iOS Share Extension` target | **not built** by external manifest — out of scope |
| Widget | `Widget/`, `NetNewsWire iOS Widget Extension` target | **not built** — out of scope |
| App Intents / Shortcuts | `iOS/AppIntents` | compiled into host, but no Shortcuts harness |
| Deep links `feed:`/`feeds:`/`netnewswire:` | `iOS/Resources/Info.plist` | optional manual URL check |
| Background refresh | `BGTaskSchedulerPermittedIdentifiers`, `UIBackgroundModes` | launch/background lifecycle only; no real APNs |
| Notifications | `UNUserNotificationCenter` | permission dialog may appear; not a pass criterion |

### 7. Settings
`iOS/Settings/SettingsView.swift` exposes: General, Accounts, Appearance, Articles, Timeline, Sidebar, Activity Log, Error Log, Dinosaurs, About. Required checks: the settings screen opens and the Appearance/Accounts rows exist; theme selection works.

### 8. Non-goals for simulator qualification
Camera/Bluetooth/NFC/Secure Enclave/APNs production/StoreKit production/CloudKit production are unavailable by platform design and are not scored as failures.

## B. Functional journey (executed by `uitests/run_uitests.py`)

1. Install and cold-launch the app; first-run sidebar appears.
2. Add `http://<runner-ip>:<port>/feed.xml` through the UI.
3. Feed appears in the sidebar and its three items in the timeline.
4. Open **Local Article One**; WebKit content is observed (AX text or screenshot evidence).
5. Star the article; cell label gains `Starred,`.
6. Mark it unread; cell label gains `Unread,`.
7. Search `Swift Concurrency`; only the matching article remains.
8. Open Settings → Appearance; select **Sepia**.
9. Background/foreground; UI remains live.
10. Terminate/relaunch; the feed and starred state persist.
11. Stability loop: 10 × terminate/launch + background/foreground, recording latencies and failures.
12. OPML import/export row presence (round-trip only if the document picker is drivable).

Each step records `pass` / `fail` / `blocked` with elapsed milliseconds; a `blocked` step is never counted as a pass.

## C. Performance surfaces (Phase E)

| Metric | Method | Honest limitation |
|---|---|---|
| Boot | wall clock around `x86sim-ci.sh prepare` / `boot` | includes runtime/cache state; record cold vs cached |
| Cold launch | `app.launch` → first sidebar element | includes JIT translation on first run |
| Warm resume | `app.background` → `app.foreground` → sidebar element | |
| Article open | tap article → article marker present | |
| Search latency | search text insert → filtered result | |
| FPS proxy | `x86sim io recordVideo` during the journey, frame count from `ffprobe` | display-pipeline capture cadence, not an instrumented app render loop |
| CPU / RAM | host `ps` sampler over simulator/app processes | host-visible process accounting only |
| Stability | 10 relaunch/background cycles, zero crash/ANR-equivalent failures | |
