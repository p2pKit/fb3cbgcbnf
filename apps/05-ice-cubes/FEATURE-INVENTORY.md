# Ice Cubes — Feature Inventory (Phase A checkpoint artifact)

Application: **Ice Cubes 2.1.7** (`MARKETING_VERSION`), commit `98098b9c4b5928f89f338203193c2bf40ab7f38c`,
AGPL-3.0, `https://github.com/Dimillian/IceCubesApp`.

Purpose of this file: an exhaustive, testable enumeration of user-visible behaviour and the platform capability each
one exercises, so that Phase D/E tests are derived from the app rather than invented. Every row carries a **probe**
column describing how it would be observed through `ui-test-actions` (AX tree / screenshot / logs) and an **auth**
column (`read` = works unauthenticated against a public Mastodon instance, `auth` = requires an OAuth account,
`local` = local-only).

Auth model note: the app is a Mastodon client. Signed-out it still opens a public timeline/search against a chosen
instance; anything that mutates (post, boost, favourite, follow, DM, list/tag management, push registration, account
settings) needs OAuth. Unauthenticated write paths must be recorded as **BLOCKED/UNVERIFIED**, never as failures.

---

## 1. Application shell & navigation

| # | Feature | Source | Capability exercised | Probe | Auth |
|---|---|---|---|---|---|
| 1.1 | Cold launch to timeline tab | `App/Main/IceCubesApp.swift`, `AppView.swift` | app lifecycle, SwiftData container init, `@AppStorage` restore | first AX tree after `app.launch`; process RSS | read |
| 1.2 | Adaptive tab bar (`.sidebarAdaptable`, iOS 27 `defaultTabBarPlacement`) | `AppView.swift:44–52` | SwiftUI TabView + size-class adaptation | AX tree on 402×874 (compact) vs 804×1748 | read |
| 1.3 | Five configurable tabs (timeline / notifications / explore / links / profile) | `Tabs.swift` `iOSTabs` | `@AppStorage` tab choices, `TabPlacement` | change tab, relaunch, confirm persistence | read/auth |
| 1.4 | Sidebar sections on regular width (lists, followed tags, tag groups, local timelines) | `Tabs.swift` `SidebarSections` | iPad layout path | run 2x mode (`804×1748`) and switch `horizontalSizeClass` | read |
| 1.5 | Universal navigation stack + `RouterPath` destinations | `Router/AppRegistry.swift`, `Env/RouterPath` | NavigationStack push/pop, deep value routing | push 3 levels, back gesture, AX tree diff | read |
| 1.6 | Sheet router (compose, report, media, settings modals) | `Tabs/NavigationSheet.swift` | sheet presentation/dismiss, detents | open/close each sheet; `ui.settle` after | read |
| 1.7 | Scene lifecycle → stream start/stop, badge reset | `IceCubesApp.swift:handleScenePhase` | `app.background` / `app.foreground`, WebSocket teardown | background 5 s, foreground, confirm stream reconnect in logs | read |
| 1.8 | Custom URL scheme `icecubesapp://` | `IceCubesApp/Info.plist` | URL handling | `text.insert`/`pointer` cannot test; needs app.deeplink (unsupported by x86sim driver) | read |
| 1.9 | Terminate + relaunch restores tab/timeline/theme | `@AppStorage` throughout | persistence, cold-start state | kill, relaunch, compare AX tree | read |
| 1.10 | Menu commands (`buildMenu` removes document/toolbar menus) | `IceCubesApp.swift:buildMenu` | UIKit menu builder | AX tree of long-press menu | read |

## 2. Timelines & complex lists (headline area)

| # | Feature | Source | Capability exercised | Probe | Auth |
|---|---|---|---|---|---|
| 2.1 | Home timeline list, infinite scroll, lazy rows | `Packages/Timeline/View/TimelineListView.swift`, `TimelineView.swift` | `List`, `ScrollViewReader`, pagination | scroll-to-end repeatedly; measure frame pacing | auth |
| 2.2 | Public/local/federated/trending timelines | `TimelineFilter`, `TimelineTab.swift` | same list machinery, unauthenticated fetch | open public timeline while signed out | read |
| 2.3 | Remote-instance timeline | `AddRemoteTimelineView.swift`, `.remoteLocal` | cross-instance fetch | open remote timeline for a known instance | read |
| 2.4 | Hashtag timeline + tag header | `TimelineTagHeaderView`, `.hashtag` | list + header inset | open `#tag` timeline | read |
| 2.5 | List timelines & list CRUD | `Packages/Lists`, `.list` | nested list view, write ops | view lists signed-out (empty), create list requires auth | auth |
| 2.6 | Tag groups (local SwiftData model) | `EditTagGroupView.swift`, `@Model TagGroup` | SwiftData write + list | create/edit/delete tag group (local, no network) | local |
| 2.7 | Local timelines (SwiftData `LocalTimeline`) | `RemoteTimelinesSettingView.swift` | SwiftData persistence | add/edit/remove a remote timeline entry | local |
| 2.8 | Pinned timeline filters row + scroll-to-top sentinel | `TimelineListView.swift:29–45`, `ScrollToView` | `@AppStorage` array, scroll anchoring | pin a filter, scroll, tap status bar / scroll-to-top | auth |
| 2.9 | Unread-status observer badge ("N new posts") | `TimelineUnreadStatusesObserver` | background refresh while scrolled | scroll down, wait for new posts, tap banner | auth |
| 2.10 | Content filters (hide by keyword/warning) | `TimelineContentFilter.swift` | local filtering logic | add filter word, verify row hidden | local |
| 2.11 | Status row: avatars, media grid, poll, CW, boost/reply/favourite counts | `Packages/StatusKit/**` (76 files) | heavy row composition, remote images | AX tree of one row; screenshot | read |
| 2.12 | Media grid variants (1–4 images, video, GIF, audio) | `DesignSystem/Views/MediaView*` | grid layout + async image load | open a post with 4 images + 1 video | read |
| 2.13 | Swipe actions on rows (configurable) | `SwipeActionsSettingsView`, `.swipeActions` | horizontal gesture recognition | `pointer.swipe` on a row, verify action buttons | auth |
| 2.14 | Context menu on a status | row `contextMenu` | long-press menu | `pointer.long_press` | read |
| 2.15 | Scroll performance with 100+ rows | `TimelineListView` | FPS/latency under load | `performance.observations` during scripted fling | read |

## 3. Async networking & data

| # | Feature | Source | Capability | Probe | Auth |
|---|---|---|---|---|---|
| 3.1 | REST client with JSON decode + typed endpoints | `NetworkClient/MastodonClient.swift`, `Endpoint/` | `URLSession` async/await | observe populated timeline | read |
| 3.2 | WebSocket streaming (user/direct streams) | `Env/StreamWatcher.swift:11`, `makeWebSocketTask` | `URLSessionWebSocketTask` over TLS | log inspection for stream connect; badge updates | auth |
| 3.3 | Pagination (`max_id`/`min_id`) | `TimelineViewModel` actors | sequential requests | scroll to end twice; verify no duplicate rows | read |
| 3.4 | Instance metadata / v2 endpoint negotiation | `MastodonClient.Version`, `InstanceSocialClient` | multiple hosts | open instance info screen | read |
| 3.5 | HTML → attributed text (SwiftSoup) | `Models` + `SwiftSoup` | parsing off main thread | render a post containing links/mentions | read |
| 3.6 | Translation (instance API or DeepL) | `TranslationSettingsView`, `DeepLClient` | 3rd-party HTTPS, needs key | tap Translate (instance-provided works signed-out on some instances) | auth/read |
| 3.7 | AI alt-text / AI prompt (OpenAI + `FoundationModels`) | `OpenAIClient`, `AIPrompt.swift` | 3rd-party HTTPS; on-device model | open editor accessory; `FoundationModels` availability path | auth |
| 3.8 | Error surfaces (offline, 401, 5xx) | `NetworkClient` error mapping | failure UI | `network.profile.set` to block a host, observe error UI | read |
| 3.9 | Image cache / prefetch (Nuke + LRUCache) | `DesignSystem`, `StatusKit` | disk/memory cache | scroll away and back; confirm no re-fetch flicker | read |
| 3.10 | Telemetry (TelemetryDeck) | `Env/Telemetry.swift` | outbound beacon, must not block UI | launch time unaffected; no crash on blocked host | read |

## 4. Image & video presentation

| # | Feature | Source | Capability | Probe | Auth |
|---|---|---|---|---|---|
| 4.1 | Inline async images (avatars, headers, media) | `NukeUI.LazyImage` | ImageIO decode, downsampling | AX tree + screenshot comparison | read |
| 4.2 | Animated GIF playback | `Gifu` (`DesignSystem`) | frame-timed animation | `visual.sample` twice, expect change | read |
| 4.3 | Remote emoji rendering | `EmojiText` (branch pin) | custom text layout with inline images | screenshot of a post with custom emoji | read |
| 4.4 | Full-screen media viewer + zoom/pan | `MediaUIView`, `MediaUIZoomableContainer` | gesture math, `scaleEffect` | `pointer.pinch`, verify zoom state | read |
| 4.5 | Video playback (`AVPlayer`) with autoplay policy | `MediaUIAttachmentVideoView.swift` | AVFoundation decode + audio session | tap play, `performance.observations`, check `isPlaying` UI | read |
| 4.6 | Drag-out / copy / share of media | `MediaUIImageTransferable`, `UIPasteboard` | Transferable, pasteboard | long-press → Copy, then `clipboard` (unsupported on x86sim driver ⇒ screenshot only) | read |
| 4.7 | Quick Look preview | `Env/QuickLook`, `QuickLookToolbarItem` | QLPreviewController | open a file attachment | read |
| 4.8 | Media upload in composer (PhotosPicker) | `Editor/Components/MediaPickerPanelView.swift` | PhotosUI picker (out-of-process) | open picker; x86sim driver surfaces Photos picker (`classify_remote_picker`) | auth |

## 5. Composer & write paths

| # | Feature | Source | Capability | Probe | Auth |
|---|---|---|---|---|---|
| 5.1 | Compose sheet, text editor with focus/undo | `Editor/EditorView.swift`, `UITextView/` | UITextView bridge, keyboard | `text.insert`, `keyboard.press` | auth |
| 5.2 | Autocomplete (mentions/hashtags) | `Editor/Components/AutoComplete/*` | network + overlay list | type `@`/`#`, observe suggestions | auth |
| 5.3 | Character counter / visibility / CW / poll / attachments | `AccessoryView.swift`, `PollView.swift` | complex editor toolbar | toggle each accessory | auth |
| 5.4 | Drafts persistence | `Editor/Drafts` | SwiftData | type, dismiss, reopen | local |
| 5.5 | Publish / reply / edit / delete | `PostingService.swift` | mutating POST | **BLOCKED** (no credentials) | auth |
| 5.6 | Reply-context loading & thread view | `StatusKit/Detail` | nested detail fetch | open a thread | read |

## 6. Notifications & activities

| # | Feature | Source | Capability | Probe | Auth |
|---|---|---|---|---|---|
| 6.1 | Notifications list with filter tabs | `Packages/Notifications` (19 files) | list + segmented control | open tab (empty signed-out) | auth |
| 6.2 | Mentions-only tab | `NotificationsTab(lockedType: .mention)` | same list, locked filter | open mentions tab | auth |
| 6.3 | Conversations / DMs | `Packages/Conversations` | list + detail | open messages tab | auth |
| 6.4 | Push registration + notification service extension | `PushNotificationsService`, `IceCubesNotifications/NotificationService.swift`, `aps-environment` | APNs, UNNotificationServiceExtension (decrypt/format) | **expected platform boundary** — verify registration failure is graceful | auth |
| 6.5 | Badge count handling | `setBadgeCount(0)` on active | UNUserNotificationCenter badge | launch, inspect no error | read |

## 7. Settings & theming (large, high-value test area)

| # | Feature | Source | Capability | Probe | Auth |
|---|---|---|---|---|---|
| 7.1 | Settings root with 8 sections | `SettingsTab.swift:38–45` | Form/List navigation | AX tree enumerate all rows | read |
| 7.2 | Display settings (theme set, color scheme, tint, line spacing, font, avatar shape/position, status style) | `DisplaySettingsView`, `Theme.swift` | live UI mutation, `@AppStorage` | change each, screenshot, relaunch to confirm persist | read |
| 7.3 | 40+ alternate app icons + Icon Composer icon | `IconSelectorView`, `AlternateIcons/` | `setAlternateIconName` | open selector; expect icon grid to render | read |
| 7.4 | Haptics settings | `HapticSettingsView`, `CoreHaptics` | haptic engine (no hardware) | open screen; verify no crash | read |
| 7.5 | Content settings (sensitive media, filters) | `ContentSettingsView` | toggles | toggle + verify timeline rendering change | read |
| 7.6 | Swipe-action configuration | `SwipeActionsSettingsView` | form reordering | reorder, verify row swipe order | read |
| 7.7 | Tab bar entries configuration | `TabbarEntriesSettingsView` | picker → tab bar rebuild | change tab, verify tab bar | read |
| 7.8 | Translation settings (provider, language) | `TranslationSettingsView` | API key entry (secure field) | type into secure field (redaction check) | read |
| 7.9 | Push notification settings | `PushNotificationsView` | permission prompt | open; expect permission alert path | auth |
| 7.10 | Account settings, add account (OAuth web sheet) | `AccountSettingView`, `AddAccountsView`, `AuthenticationServices` | `ASWebAuthenticationSession`/web sheet | **BLOCKED** without credentials; verify sheet opens | auth |
| 7.11 | Support/IAP (RevenueCat), Wishlist (WishKit) | `SupportAppView`, `WishlistView` | StoreKit + proprietary SDKs | open screens; expect graceful failure offline | read |
| 7.12 | About / instance info | `AboutView`, `InstanceInfoView` | static + networked | open both | read |
| 7.13 | Cache management (clear media cache) | `SettingsTab.cacheSection` | disk operations | clear cache, verify timeline reloads images | read |
| 7.14 | Theme survives relaunch & follows system scheme | `Theme.swift` `followSystemColorScheme` | trait collection changes | toggle system appearance (if drivable), relaunch | read |

## 8. Explore, search, profile

| # | Feature | Source | Capability | Probe | Auth |
|---|---|---|---|---|---|
| 8.1 | Explore: trending posts / tags / links | `Packages/Explore` | 3 sub-lists, `Charts` for metrics | open each section | read |
| 8.2 | Search (accounts, hashtags, posts) with debounce | `Explore/Search*` | typed search, cancel | `text.insert`, wait, observe results | read |
| 8.3 | Account profile: header parallax, tabs (posts/replies/boosts/media/favourites) | `Account/Detail/**` (43 files) | nested paged tabs, image header | open profile, swipe between tabs | read |
| 8.4 | Follow/unfollow button states | `FollowButton.swift` | mutating POST | **BLOCKED** | auth |
| 8.5 | Account metrics with Charts | `Account/Metrics/AccountMetricsView.swift` | Swift Charts rendering | open metrics (own account only) | auth |
| 8.6 | Bookmarks / favourites lists | `AccountStatusesListView(mode:)` | paginated list | open (empty signed-out) | auth |
| 8.7 | Lists & followed tags management | `ListsListView`, `FollowedTagsListView` | CRUD | open, expect empty state | auth |

## 9. Accessibility (explicit focus area)

| # | Feature | Source | Probe |
|---|---|---|---|
| 9.1 | AX labels/identifiers on interactive elements | 64 occurrences across 30+ files; e.g. `Tabs.swift` `accessibility.tabs.profile.picker.*` | `tree.snapshot --interactive-only`; every tappable node should have a label |
| 9.2 | Tab bar elements labelled per tab | `Tabs.swift` `title`/`iconName` | snapshot of tab bar |
| 9.3 | Status rows expose composable labels (author, time, counts) | `StatusKit/StatusRow*` | snapshot of one row; check grouping |
| 9.4 | Dynamic Type scaling | `.font()`/`.dynamicTypeSize` usage; `DesignSystem` fonts | set larger content size (if settable) and re-snapshot; check truncation |
| 9.5 | VoiceOver reading order of media grids | media grid `accessibilityElement(children:)` | structural order in AX tree |
| 9.6 | Reduced-transparency / reduce-motion tolerance | materials + animations | visual sample stability |
| 9.7 | Secure-field redaction in AX tree | `TranslationSettingsView` key field, OAuth password | confirm `…` redaction (UITA guarantee) |
| 9.8 | Custom fonts (Atkinson Hyperlegible, OpenDyslexic) registered via `UIAppFonts` | `IceCubesApp/Info.plist` | font picker screen renders both families |

## 10. App extensions, widgets, intents (embedding surface)

| # | Feature | Source | Capability | Probe |
|---|---|---|---|---|
| 10.1 | Widgets: latest posts, mentions, lists, hashtag, account | `IceCubesAppWidgetsExtension` (5 widgets), `WidgetKit` | WidgetKit extension discovery | verify `.appex` embedded & `NSExtensionPointIdentifier` present; Home Screen not drivable ⇒ structural check only |
| 10.2 | Notification service extension | `IceCubesNotifications` | UNNotificationServiceExtension | structural check + graceful absence of APNs |
| 10.3 | Share extension (`NSExtensionActivationRule`) | `IceCubesShareExtension/ShareViewController.swift` | share sheet from Safari/Photos | invoke share sheet on a URL, expect app in list |
| 10.4 | Action extension (JS-based, `Action.js`) | `IceCubesActionExtension` | `NSExtensionJavaScriptPreprocessingFile` | structural check |
| 10.5 | App Intents / App Shortcuts (post, tab, list, timeline filter, inline image) | `IceCubesAppIntents` (10 files), `AppIntents` | metadata extraction | `xtool`/Swift Build may emit AppIntents metadata; verify Shortcuts registration or documented gap |
| 10.6 | App Group + Keychain sharing between app and extensions | entitlements | shared container | verify container access does not crash at launch |

## 11. Explicitly out of scope / expected platform boundaries

| Area | Why | How it must be reported |
|---|---|---|
| APNs push delivery | no Apple push entitlement/service on Linux simulator | **BLOCKED (platform boundary)** |
| CloudKit sync (`iCloud.icecubesapp`) | no iCloud account/entitlement | **BLOCKED (platform boundary)** |
| StoreKit purchases (RevenueCat) | no App Store account; sandbox absent | **BLOCKED**, verify graceful UI |
| WishKit feedback | proprietary SDK, needs network+project | verify graceful UI |
| Camera capture | no camera hardware | **BLOCKED (hardware)** |
| Face ID / biometrics | no Secure Enclave | structural only |
| OAuth sign-in | needs a real account; credentials not available to this qualification | **BLOCKED/UNVERIFIED** |
| Home Screen widgets / Live Activities | not drivable headlessly | structural verification only |

---

## Checkpoint — how this inventory is used

* Phase B uses §1–§2 and §4–§6 to decide which package/target must compile and which `.appex`/resource must exist in
  the built bundle.
* Phase C uses §1.1–§1.3, §1.9 as launch/persistence probes.
* Phase D uses every `read`/`local` row as an executable assertion; `auth` rows are recorded `BLOCKED`/`UNVERIFIED`
  with the exact reason "no Mastodon credentials available to this qualification".
* Phase E uses §2.1, §2.15, §4.5 and §7.2 as the load/perf scenarios.
