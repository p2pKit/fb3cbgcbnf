# Home Assistant for Apple Platforms — Feature & Build Inventory

**Application:** Home Assistant for Apple Platforms
**Repository:** `https://github.com/home-assistant/iOS`
**Pinned revision:** `84edcaad60d8507ff41fc28b2f40649eeccb5d72` (`main`, 2026-12-04, "Prompt to trust the server certificate for mTLS servers (#6366)")
**Version in tree:** `MARKETING_VERSION=2026.12.1`, `CURRENT_PROJECT_VERSION=2026`
**License:** Apache-2.0 (`LICENSE.md`), public repository, no submodules
**Deployment targets:** iOS 16.4, watchOS 9.0, macOS 12.0 (Catalyst / Mac bridge), device families 1,2,6

All counts in this file come from `scripts/build-audit.py` run against the pinned
checkout (JSON in `EVIDENCE.md`) and from direct inspection of the paths named
below. Nothing was built for this inventory; it is a source-level description.

---

## 1. Build system

| Fact | Value |
|---|---|
| Project format | `HomeAssistant.xcodeproj` (hand-maintained `project.pbxproj`, 6 882 lines) |
| Workspaces | `HomeAssistant.xcodeproj/project.xcworkspace` (no separate `.xcworkspace`) |
| Package managers | SwiftPM only (35 resolved pins, 110 `XCRemoteSwiftPackageReference`, 95 product dependencies) |
| CocoaPods / Carthage / Tuist / XcodeGen / Bazel | none |
| Ruby tooling | Bundler + Fastlane (`Gemfile`, `.ruby-version`); CI lanes in `fastlane/lanes/` |
| Code generation | SwiftGen 6.5.1 via `Tools/build_tool` / `BuildTools` SwiftPM package; outputs are committed under `Sources/Shared/Resources/Swiftgen/` and `Sources/Shared/Assets/Assets.swift` |
| Linting | SwiftLint 0.54.0 (macOS binary artifact), SwiftFormat 0.53.1, RuboCop, YamlLint |
| Config | `Configuration/HomeAssistant{,.debug,.release}.xcconfig`, `Configuration/Version.xcconfig`; optional untracked `HomeAssistant.overrides.xcconfig` |
| Signing | `DEVELOPMENT_TEAM = QMQYCKL255` with per-team entitlements toggles; simulator builds still require entitlements according to `README.md` |
| Custom build phases | 8 (`Run SwiftGen`, `Enable Special Entitlements` ×3, `Run SwiftLint`, `Swiftlint`, `Fix Xcode 12.5+ Dependency Issues` ×2, SPM acknowledgements); 5 are `alwaysOutOfDate` |

### Targets (19)

| Target | Product type | Purpose |
|---|---|---|
| `App` | application | iOS companion app (SwiftUI lifecycle, `HAApp` + `AppDelegate`) |
| `WatchApp` | application | watchOS app (`HomeAssistantWatchApp`) |
| `Launcher` | application | tiny macOS `LSBackgroundOnly` launcher for the Catalyst app |
| `Shared-iOS` | framework | shared iOS code (`Sources/Shared`, 455 Swift files) |
| `Shared-watchOS` | framework | shared watchOS code |
| `SharedTesting` | framework | shared test doubles |
| `MacBridge` | bundle | AppKit bridge for Catalyst (status item, menus, windows) |
| `Extensions-Widgets` | app-extension | WidgetKit bundle (25 widget kinds, iOS 17/18 bundles) |
| `Extensions-Intents` | app-extension | App Intents / Shortcuts / Control Center intents |
| `Extensions-NotificationService` | app-extension | notification service (attachments, local push) |
| `Extensions-NotificationContent` | app-extension | notification content UI (camera stream, WebRTC) |
| `Extensions-Share` | app-extension | share sheet target |
| `Extensions-Matter` | app-extension | Matter setup-payload commissioning |
| `Extensions-PushProvider` | app-extension | `app-push-provider` NetworkExtension (local push) |
| `Extensions-WatchWidgets` | app-extension | watchOS complications/widgets |
| `Tests-App` | unit-test bundle | app-level tests |
| `Tests-Shared` | unit-test bundle | shared-module tests |
| `Tests-UI` | UI-test bundle | XCUITest E2E flows |
| `HomeAssistant-WatchAppTests` | unit-test bundle | watchOS tests |

### Schemes (20)

`App-Debug`, `App-Release`, `Codegen`, `Extensions-Intents`, `Extensions-Matter`,
`Extensions-NotificationContent`, `Extensions-NotificationService`,
`Extensions-PushProvider`, `Extensions-Share`, `Extensions-Today`,
`Extensions-Widgets`, `Launcher`, `Shared-iOS`, `SharedTesting`, `Tests-UI`,
`Tests-Unit`, `WatchApp`, `WatchApp (Complication)`, `WatchApp (Notification)`,
`WatchWidgetsExtension`.

### Sources

| Module | Swift files | Lines |
|---|---|---|
| `App` | 706 | 88 657 |
| `Shared` | 455 | 65 568 |
| `HADesignSystem` | 290 | 31 333 |
| `Extensions` | 250 | 20 673 |
| `WatchApp` | 117 | — |
| `CarPlay` | 37 | — |
| `HAModels` / `HANetworking` | 65 | — |
| others (`HAIconic`, `Improv`, `Thread`, `MacBridge`, `PushServer`, `WebhookCrypto`, …) | 129 | — |
| **Total (`Sources/`)** | **2 049** | **264 359** |
| `Tests/` | **1 015** | **154 455** |

No Objective-C `.m`/`.mm` and no C `.c` sources; three bridging headers
(`Shared.h`, `SharedTesting`, `WatchApp`) are the only non-Swift compiled inputs.

### Resources

7 asset catalogs (`App`, `Widgets`, `SharedAssets`, `Colors`, `WatchApp`, `WatchWidgets`), 2 Interface Builder files (`LaunchScreen.storyboard`, `NotificationContent/MainInterface.storyboard`), 16 `Info.plist`s, 7 entitlements files.

### Swift packages (35 pins, 13.2.0 Firebase train)

`Alamofire`, `CallbackURLKit`, `GRDB`, `HAKit` (Home Assistant's WebSocket/API kit),
`KeychainAccess`, `ObjectMapper`, `OHHTTPStubs`, `PromiseKit`, `SFSafeSymbols`,
`SwiftNIO`/`swift-sodium` (via `swift-sodium`), `XCGLogger`, `ZIPFoundation`,
`swift-dependencies` + `swift-clocks` + `swift-concurrency-extras`,
`swift-snapshot-testing` + `swift-custom-dump` + `swift-issue-reporting`,
`swift-syntax` 604, `Firebase` 13.2.0 (Core/Messaging/Analytics + binary
dependencies), `GoogleAdsOnDeviceConversion`, `WebRTC` 158, `swift-clocks`,
`sdk-ios` (Sentry, branch `main`).

---

## 2. Focus-area inventory

### 2.1 Native iOS integration

- **Lifecycle:** SwiftUI `@main HAApp` with `@UIApplicationDelegateAdaptor`; scene
  manifest declares a CarPlay `CPTemplateApplicationScene` and five
  `UIWindowScene` configurations (Onboarding, WebView, Settings, About, Assist).
- **Background work:** `UIBackgroundModes` = `fetch`, `location`, `remote-notification`,
  `audio`; `BackgroundRefreshManager`, `LifecycleManager`, zone monitoring.
- **Spotlight / deep links:** `CoreSpotlight`, `NSUserActivityTypeBrowsingWeb`,
  universal links for `home-assistant.io`, `*.home-assistant.io`,
  `my.home-assistant.io`; custom URL scheme via `ENV_URL_HANDLER`.
- **Shared state:** app group `group.<prefix>.homeassistant`, keychain access group,
  shared `UserDefaults`, `Shared-iOS` framework embedded in the app and extensions.
- **macOS:** Catalyst (`SUPPORTS_MACCATALYST = YES`) + `MacBridge` (status item,
  window controls, menu bar commands, update relauncher) + `Launcher` helper.
- **CarPlay:** 37 files, `CPTemplateApplicationScene`, server list, domains, areas,
  entity control (climate, vacuum, locks), quick-access actions, Assist voice session.
- **Siri / Shortcuts:** `com.apple.developer.siri`, Intents extension, App Intents.
- **HealthKit / HomeKit / NFC / WiFi-info:** declared entitlements; used by sensors
  and tag reading (`CoreNFC`, `NFCNDEFReaderSession`).
- **Matter / Thread / Improv:** Matter extension (`MatterSupport`, setup payload),
  Thread credentials (`ThreadNetwork`, `THClient`), Improv BLE provisioning
  (`CoreBluetooth`).
- **Keychain / crypto:** `KeychainAccess`, `swift-sodium` (Ed25519 webhook
  encryption), `WebhookCrypto`, `TokenManager` with refresh/re-auth paths.

### 2.2 WebViews (32 files reference WebKit)

- `WebViewController` (2 000+ lines across 20 `+` extensions) with `WKWebView`,
  `WKNavigationDelegate`, `WKUIDelegate`, `WKScriptMessageHandler`.
- Seven script message channels registered in
  `WebViewController+WebViewSetup.swift`: `getExternalAuth`, `revokeExternalAuth`,
  `externalBus`, `updateThemeColors`, `updateThemeVariables`, `logError`,
  `frontendRestored`.
- Native chrome around the frontend: native tab bar, status bar buttons, pull to
  refresh, toast, Assist zoom origin, restoration state.
- Security: `WebKitEnhancedSecurity`, connection-security-level blocking, client
  certificate import (mTLS), server certificate trust prompt, external auth
  handoff, `WebsiteDataStoreHandler`.
- Themes: the frontend sends theme colours and variables over `externalBus`;
  `FrontendThemeVariable` is persisted in GRDB and re-applied natively.
- `Tests/UI/HomeAssistantUITests.swift` plus E2E flows drive real WebView content.

### 2.3 WebSockets (296 files touch `HAKit`/`HAConnection`/`RetryAwareHAConnection`)

- Transport is `HAKit.HAConnection` (`hakit` pin 0.4.21) with a retry-aware wrapper
  and token refresh; `HomeAssistantAPI` owns `connection`.
- Subscriptions feed `HAPanel`, energy preferences/statistics, entity registries and
  **local push**: `LocalPushManager` subscribes over the WebSocket and shows local
  notifications when the server pushes `mobile_app` notifications while the app runs.
- Alternative transport: encrypted webhook (`Sources/Shared/API/Webhook/`, Sodium),
  with registration/ownership records and retry.
- Tests: `HAAPIStuckWebSocketConnect`, `HAAPITokenFetchFailure`, `LocalPushManager`,
  `LocalPushEvent`, `PeriodicUpdateManager`, `MJPEGStreamerSessionDelegate`.

### 2.4 Simulated location (35 files)

- `LocationManager` (2 000+ lines) with `CLLocationManager`, significant-change and
  standard updates, region/zone monitoring, iBeacon ranging, one-shot location,
  temporary full accuracy (`CLLocationManager+OneShotLocation`,
  `LocationManagerTemporaryFullAccuracy` tests), and `CLLocation+Sanitize`.
- `ZoneManager`, `ZoneManager`-backed automations, `GeocoderSensor` (reverse
  geocoding), `LocationPermissionSensor`, `DeviceTracker` state.
- Permission copy in `Info.plist` covers Always/When-In-Use and temporary accuracy.
- `Tests/UI/BayArea.gpx` and `ZeroLatitude.gpx` are the app's own simulated-location
  fixtures for XCUITest.

### 2.5 Sensors (`Sources/Shared/API/Webhook/Sensors/`)

Active, Activity, AppVersion, AudioOutput, Barometer, Battery, CameraMotion,
CameraStream, Connectivity, DevicePose, Display, Focus/FocusName, FrontmostApp,
Geocoder, HealthKit (steps, distance, floors, sleep, heart rate, workouts),
Hinge, InputOutputDevice, KioskBrightness/Mode/Screensaver/Volume, LastUpdate,
LegacyWatch, LocationPermission, Pedometer, Storage, plus `SensorRegistry`,
`SensorContainer`, `SensorEnablementStore`, `SensorRegistrationVersionStore`,
`SensorUpdateRetry` and per-sensor `*UpdateSignaler` classes.
Registration goes through the `mobile_app` webhook/WebSocket integration and is
versioned so new sensors self-register.

### 2.6 Notifications (25 files + 2 extensions)

- `NotificationManager`, `UNUserNotificationCenter` categories/actions, action
  parsing, critical alerts (entitlement-gated), time-sensitive and communication
  notifications, notification history (GRDB), snooze actions, identifier mapping.
- Local push (WebSocket) with three interface implementations (direct, extension,
  unsupported) and `PushProvider` NetworkExtension.
- Attachments: camera snapshot parser, URL parser, error image, attachment manager.
- `NotificationService` extension decorates/attaches; `NotificationContent`
  extension renders camera streams (MJPEG and WebRTC) and action UI.
- Remote push via Firebase Messaging (`AppDelegate`, `NotificationManager`,
  `PrivacyView`), APNs entitlement `aps-environment`.

### 2.7 Widgets (16 files reference WidgetKit; 25 widget kinds)

`WidgetsKind` enumerates: Assist, OpenPage, Gauge, Details, Scripts, Sensors,
Custom, CommonlyUsedEntities, Areas, Entities, Energy, ControlAutomation,
TodoList, Calendar, ControlScript, ControlScene, ControlAssist, ControlOpenPage,
ControlLight, ControlSwitch, ControlCover, ControlFan, ControlOpenEntity,
ControlOpenCamera, ControlButton, ControlOpenHomeAssistant.
`Widgets.swift` declares `WidgetsBundle17` and `WidgetsBundle18`; iOS 18 Control
Center controls live under `Sources/Extensions/Widgets/Controls/`. Lock-screen
gauge/details widgets, configurable App Intents, `.widgetURL` deep links, GRDB-backed
`CustomWidget` definitions, and a shared `HADesignSystem` renderer.

### 2.8 App Intents (139 files reference `AppIntent`/`AppEntity`/`AppEnum`)

`Sources/Extensions/AppIntents/` implements entity queries for entities, scripts,
cameras, servers and Assist pipelines; control intents (turn on/off, brightness,
temperature, lock, open/close); state and template reading with snippet views;
`UpdateSensorsAppIntent`; `OpenAppSettingsAppIntent`; `FireEventAppIntent`;
`PerformActionAppIntent`; Control Center controls in the widget extension.
Transport is dual: REST and WebSocket (`AppIntentServerAPI+REST`/`+WebSocket`).

### 2.9 Live Activities (25 files)

`ActivityKit` attributes `HALiveActivityAttributes` (push-to-start compatible,
`attributes-type` stable by contract), `LiveActivityRegistry`,
`LiveActivityPushToStartTokenStore`, local-push bridge
(`LiveActivityLocalPushConfirmTracker`, pending start/end), Dynamic Island and
lock-screen views. `NSSupportsLiveActivities` and
`NSSupportsLiveActivitiesFrequentUpdates` are set. iOS 17.2+.

### 2.10 Application extensions

Eight `.appex` targets plus the watch widget extension. Each has its own
entitlements file (`Extension-ios`/`Extension-catalyst`), its own `Info.plist`,
and shares the app group/keychain. `README.md` notes that even simulator builds
use entitlements that normally require code signing.

### 2.11 Watch

`WatchApp` (117 Swift files) with `WatchConnectivity` (43 files),
`HAWatchCommunicationMessages`, complications (`HAWatchComplications`), watch
widgets, watch-specific sensors (`LegacyWatchSensors`), background refresh
scheduler, watch location privacy store, and `HomeAssistant-WatchAppTests`.

### 2.12 Assist / voice

`Sources/Shared/Assist`, `Sources/App/Assist`, `VoiceToolsServer`, speech
recognition/synthesis (13 files), WebRTC (34 files) for camera and Assist
pipelines, Assist intents in widgets and CarPlay.

---

## 3. External requirements and platform coupling

| Requirement | Where | Qualification impact |
|---|---|---|
| Apple Development team / provisioning | `Configuration/*.xcconfig`, `CODE_SIGN_STYLE`, `PROVISIONING_PROFILE_SPECIFIER` | The project as configured cannot sign without a team; compile-only builds need a CLI signing override |
| Entitlements requiring a team | `aps-environment`, HomeKit, HealthKit, NFC, Siri, communication notifications, critical alerts, CarPlay, Matter, Thread, NetworkExtension, app groups, keychain groups | Ad-hoc simulator signing must strip/keep them explicitly |
| APNs / Firebase | `aps-environment`, Firebase Messaging | Remote push cannot be exercised without Apple's push service; local push and `simctl`-style simulated pushes can |
| CarPlay entitlement | `com.apple.developer.carplay-driving-task`, `carplay-voice-based-conversation` | CarPlay UI cannot be launched in a simulator |
| HealthKit / HomeKit / Matter / Thread hardware | entitlements + frameworks | No physical radios in the Linux simulator; API presence and graceful failure only |
| Home Assistant server | onboarding + WebSocket + webhook | Required for every functional test; an isolated instance is provisioned from `.github/e2e/homeassistant` |
| Frontend (`home-assistant/frontend`) | WKWebView loads the server-served frontend | WebView tests depend on the instance serving a current frontend; no frontend source is in this repo |
| SwiftGen outputs | committed under `Sources/Shared/Resources/Swiftgen/` | Present in the checkout, so codegen is not a prerequisite for a source build |
| macOS-only tooling | `swiftlint-0.54.0-macos` binary target; `/usr/libexec/PlistBuddy` in `activate_special_entitlements.sh` | Build phases that invoke them cannot run on Linux |

---

## 4. Qualification surface on the pinned Linux platform

Planned from the source above; each item is only reported as passed/failed once
the corresponding job in `.github/workflows/qualify-13-home-assistant-ios.yml`
has run with the pinned credentials.

| Area | Planned check | Precondition |
|---|---|---|
| Build | Debug + Release simulator `.app` (as configured, then compile-only) | pinned xtool/x86sim/Xcode store |
| Build | arm64 device Release `.app` → unsigned `.ipa` + `.dSYM` | same |
| Tests | `Tests-Unit` on an x86sim device | same + runtime 24B8117 |
| Launch | install, cold/warm launch, background/foreground, terminate | `.app` |
| Onboarding | welcome → manual URL → server login → device name → permissions → frontend | isolated instance |
| WebView | frontend accessibility tree, sidebar, native settings handoff | isolated instance |
| WebSocket | local push subscription, entity/state updates | isolated instance |
| Location | `x86sim location set`, geocoded-location sensor update | instance + granted permission |
| Sensors | battery/geocoded/connectivity sensors registered on the instance | instance |
| Notifications | simulated push, permission sheet, notification rendering | instance + simulator push |
| Widgets / Live Activities / App Intents | extension presence, widget rendering, intent registration | simulator extension hosting (empirical) |
| Themes | light/dark switches with screenshots | `.app` |
| Performance | cold/warm launch, memory, 1x vs 2x fidelity | `.app` |
| Not testable | CarPlay, HealthKit/HomeKit hardware, NFC, Matter/Thread radios, APNs production, watchOS pairing fidelity | hardware/entitlement boundaries, not app defects |
