# Firefox for iOS — Feature Inventory

**Revision:** `8b3f186d830e52ffa9f2582f00f427d9dff06450` · **Channel:** Fennec (`org.mozilla.ios.Fennec`) · **MPL-2.0**

Scale of the surface under test (counted from the pinned tree: 14,353 blobs):

| Measure | Value |
| --- | --- |
| Swift files | 3,459 (21.8 MB) |
| — app target (`firefox-ios/Client`) | 1,161 |
| — app tests (`firefox-ios/firefox-ios-tests`) | 968 |
| — browser engine package (`BrowserKit/Sources`) | 557 |
| — Rust wrapper (`MozillaRustComponents/Sources`) | 98 |
| Localization `.strings` files | 8,566 across 865 `.lproj` directories |
| Asset catalogs | 19 |
| Storyboards / XIBs | 4 / 1 |
| JavaScript sources (`.js` + `.mjs`) | 65 + 46 |
| HTML test fixtures | 46 |

Each area below lists the implementation surface, the mechanism that a Linux/simulator qualification can actually observe, the fixture that exercises it (`apps/08-firefox-ios/fixtures/`), and the dependencies that can make it fail for reasons unrelated to the area itself.

---

## 1. Web engine (WKWebView)

**Implementation**
- `BrowserKit/Sources/WebEngine/` — the engine abstraction: `Engine.swift`, `EngineSession.swift`, `EngineView.swift`, `EngineSessionDelegate.swift`, `Security/`, `Utilities/`.
- `BrowserKit/Sources/WebEngine/WKWebview/` — the concrete WebKit implementation: `WKEngine.swift`, `WKEngineSession.swift`, `WKEngineWebView.swift`, `WKUIHandler.swift`, `WKNavigationHandler.swift`, `WKContentBlockingSettings.swift`, `WKWebViewProvider.swift`, `DefaultWKEngineConfigurationProvider.swift`, `Alerts/`, `Policy/`, `Scripts/`, `WebServer/`.
- `firefox-ios/Client/Frontend/Browser/BrowserViewController/` — the chrome that hosts the engine.

**Observable behaviour:** a page renders; `document.title`/`location` are correct; layout produces non-empty accessibility nodes; custom user-agent/`WKWebView` configuration survives.

**Fixture:** `fixtures/index.html` (title, user agent), `fixtures/webkit.html` (CSS transform, custom properties, observers, canvas 2D, WebGL/WebGL2, SVG geometry, media element, workers, service-worker registration).

**Dependencies that can mask a real result:** the engine is consumed through the app's own `BrowserKit` package, which is *not* part of the Xcode project's SwiftPM graph but is compiled into `Client` from the repository; a build that cannot compile `Client` never reaches this code.

---

## 2. JavaScript execution and injected user scripts

**Implementation**
- `firefox-ios/Client/Frontend/UserContent/UserScripts/{AllFrames,MainFrame,TranslationsEngine,AddressFormManager}/` — the `.js`/`.mjs` sources.
- `webpack.config.js` — 11 entry points producing `AllFramesAtDocumentStart.js`, `AllFramesAtDocumentEnd.js`, `MainFrameAtDocumentStart.js`, `MainFrameAtDocumentEnd.js`, `WebcompatAllFramesAtDocumentStart.js`, `ProxyLeakGuardAllFramesAtDocumentStart.js`, `NightModeAllFramesAtDocumentStart.js`, `AutofillAllFramesAtDocumentStart.js`, `AddressFormManager.js`, `TranslationsEngine.js`, `translations-engine.worker.js`.
- `firefox-ios/Client/Assets/CC_Script/` — vendored desktop JavaScript (Readability, etc.) rewritten by the `CustomResourceURIWebpackPlugin`.
- `firefox-ios/Client/Frontend/Browser/MetadataParserHelper.swift`, `FirefoxTabContentBlocker.swift` — native consumers of script results.

**Observable behaviour:** ECMAScript feature levels, DOM APIs, events, `fetch`, storage, WebCrypto, workers; and whether the app's injected bridge (`window.__firefox__`) is present on a page.

**Fixture:** `fixtures/js.html` — 24 self-tests including `es2022-at-and-hasOwn`, `crypto-subtle-sha256` (known SHA-256 vector), `fetch-local-json`, `canvas2d-pixels`, and `user-script-bridge-absent` which explicitly reports whether `window.__firefox__` exists.

**Qualification note:** all 11 bundles are `.gitignore`d build outputs of `npm run build`. Any externally assembled bundle that does not run webpack silently loses reading mode, night mode, autofill, translations, proxy-leak guard and the bridge. The fixture makes that visible instead of leaving it implicit.

---

## 3. Tabs

**Implementation**
- `BrowserKit/Sources/TabDataStore/` (tab persistence, SQLite-backed), `BrowserKit/Sources/ToolbarKit/` (tab toolbar).
- `firefox-ios/Client/Frontend/Browser/TabManager*`, `TabsButton`, `TopTabsViewController` (accessibility ids `Top Tabs View`, `TopTabsViewController.privateModeButton`), `firefox-ios/Client/Frontend/Browser/TabTray*`.
- Identifiers used by the suite: `TabToolbar.tabsButton`, `TabToolbar.addNewTabButton`, `MainMenu.newTab`, `MainMenu.newPrivateTab`.

**Observable behaviour:** `target=_blank` and `window.open()` create a new tab instead of replacing the current one; the tabs panel lists both; switching restores the source tab with its scroll/state intact.

**Fixture:** `fixtures/tabs.html` → `fixtures/tabs-dest.html` (`TABS-SOURCE` / `TABS-DEST` markers).

---

## 4. Navigation and history

**Implementation**
- `BrowserKit/Sources/WebEngine/WKWebview/WKNavigationHandler.swift`, `WKEngineSession.swift` (back/forward list model), `EngineSessionBackForwardListItem.swift`.
- `firefox-ios/Client/Frontend/Browser/BackForwardListViewController.swift`, `BackForwardTableViewCell.swift`, `BackForwardListAnimator.swift`.
- `firefox-ios/Client/Frontend/Browser/BrowserViewController/State/` (navigation state machine).
- Toolbar identifiers: `TabToolbar.backButton`, `TabToolbar.forwardButton`, `TabLocationView.reloadButton`, `TabToolbar.stopButton`.

**Observable behaviour:** forward navigation, `history.back`/`forward` through the toolbar, 302 redirects, in-page anchors, form GET submission with query preservation, iframe loading, and a graceful error surface for an unreachable host (`invalid.invalid`).

**Fixture:** `fixtures/nav.html`, `fixtures/nav-b.html`, `/redirect`, `/slow`, `/echo` endpoints in `fixtures/serve_fixtures.py`.

---

## 5. Cookies and web storage

**Implementation**
- `firefox-ios/Client/Frontend/Browser/` (`WKWebsiteDataStore` configuration), `firefox-ios/Providers/RustProtocols/` (places/logins via Rust), `firefox-ios/Storage/`.
- `firefox-ios/Client/Frontend/Settings/ClearPrivateData*` (clearing flows).

**Observable behaviour:** JS cookie write/read/update; server `Set-Cookie` visible to the next request; `localStorage` set/get/remove; `sessionStorage`; IndexedDB open/upgrade/put/get.

**Fixture:** `fixtures/cookies.html`, `/set-cookie` endpoint.

**Qualification note:** cookie *persistence across relaunch* depends on the container's data store and on entitlement-gated keychain access; the suite therefore separates "storage works within a session" from "storage survives a relaunch".

---

## 6. Downloads

**Implementation**
- `firefox-ios/Client/Frontend/Browser/DownloadHelper/` — `Download.swift`, `DownloadHelper.swift`, `DownloadQueue.swift`, `DownloadProgressManager.swift`, `MIMEType.swift`, `DownloadLiveActivityIntent.swift`.
- `firefox-ios/Client/Frontend/Library/Downloads/` — the Downloads panel.
- `firefox-ios/Client/Application/WebServer.swift` — an embedded `GCDWebServer` used by the app itself (localhost, basic auth with a per-session token).

**Observable behaviour:** a `Content-Disposition: attachment` response produces a download entry rather than a rendered document; the HTML `download` attribute renames the file; an inline JSON response still renders.

**Fixture:** `fixtures/download.html`, `/download/sample.bin` (1,041 bytes, `application/octet-stream`), `/download/report.txt` (`text/plain`), `download="renamed.bin"`.

**Dependencies:** the Downloads panel writes into the app container; a bundle assembled outside Xcode may lack the container-provided directories. Recorded as an environment caveat if it appears.

---

## 7. Private browsing

**Implementation**
- `firefox-ios/Client/Frontend/Browser/PrivateModeButton.swift`, `TabManager` private tab groups, `TopTabsViewController.privateModeButton`, `MainMenu.newPrivateTab`.
- `firefox-ios/Client/Application/AppDelegate.swift` + `AppLaunchUtil.swift` (ephemeral data store selection), `TabDataStore` (private tabs are not persisted).

**Observable behaviour:** a private tab starts with empty `localStorage`/cookies, gets a different marker, does not leak that marker back into the normal tab, and does not appear in the persisted tab archive.

**Fixture:** `fixtures/private.html?mode=normal` then `?mode=private` — the page prints `MARKER:` and `PREVIOUS:` so the suite can compare the two tabs without reading app internals.

---

## 8. Permissions

**Implementation**
- `firefox-ios/Client/Frontend/Browser/BrowserPrompts.swift` — `JSPromptAlertController` and the `WKUIDelegate` alert/prompt continuations.
- `firefox-ios/Client/Frontend/Browser/BrowserViewController/` permission decision paths (media capture, geolocation).
- `firefox-ios/Client/Info.plist` usage strings: `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `NSLocationWhenInUseUsageDescription`, `NSPhotoLibraryAddUsageDescription`, `NSFaceIDUsageDescription`, `NSSpeechRecognitionUsageDescription`.
- Local-network prompt suppression is *not* configured (no `NSLocalNetworkUsageDescription`), which matters for a loopback fixture.

**Observable behaviour:** tapping "Request geolocation" produces a visible prompt with Allow/Deny and a resulting coordinate or an explicit error code; notifications and camera requests behave the same way.

**Fixture:** `fixtures/permissions.html` with four explicit buttons and a live result line per API.

**Platform caveat (not an app bug):** the headless simulator has no camera sensor, microphone or GPS. The qualifying question is whether the *prompt lifecycle* works, not whether real sensor data arrives.

---

## 9. Accessibility

**Implementation**
- `firefox-ios/Client/Application/AccessibilityIdentifiers.swift` (1,126 lines) — the identifier contract for the whole app (`AddressToolbar.address`, `TabToolbar.menuButton`, `MainMenu.newPrivateTab`, `TabLocationView.readerModeButton`, …).
- `firefox-ios/Client/Application/ImageIdentifiers.swift`.
- Web content accessibility comes from WebKit's AX tree; native chrome accessibility comes from UIKit.
- `firefox-ios/firefox-ios-tests/Tests/XCUITests/` exercises this on macOS runners.

**Observable behaviour:** roles (`button`, `textfield`, `heading`, `link`, `switch`), explicit labels, `aria-live` updates, dynamic insertion, alt text and icon-button labelling are all exposed through the AX tree the UI driver reads.

**Fixture:** `fixtures/accessibility.html` — labelled inputs, fieldset/legend, radio group, select, range with `aria-valuetext`, `role="switch"`, table with scoped headers, live region, dynamic insertion, `aria-hidden` icon inside an `aria-label` button.

**Qualification note:** this is the one area where the *driver* and the *app* can fail in the same way. The suite distinguishes "element absent from the AX tree" (app or WebKit) from "element present but not tappable" (driver geometry) by retrying the identifier lookup against a label lookup and recording which path succeeded.

---

## 10. App extensions

**Implementation** — `firefox-ios/Extensions/{ShareTo,ActionExtension,NotificationService,Entitlements}`, `firefox-ios/WidgetKit/` (`WidgetKitExtension`), `firefox-ios/Client/Assets/Sticker` (`Sticker`), `firefox-ios/CredentialProvider/`.

Targets: `ShareTo`, `ActionExtension`, `CredentialProvider`, `NotificationService`, `WidgetKitExtension`, `Sticker` (Messages sticker pack).

**Qualification status:** not reachable. Each extension is a separate `.appex` product assembled by Xcode's "Embed App Extensions" phase; a Linux bundle would need each one built independently and embedded with its own Info.plist/entitlements. Recorded as blocked by the build system, not as a runtime defect.

---

## 11. Accounts, Sync and Rust services

**Implementation** — `firefox-ios/RustFxA/` (`FirefoxAccountSignInViewController.swift`, `FxAWebViewController.swift`, `RustFirefoxAccounts.swift`, `PushNotificationSetup.swift`), `firefox-ios/Providers/RustProtocols/`, `firefox-ios/Account/`, `firefox-ios/Sync/`, `firefox-ios/Providers/Merino/`.

**Dependencies:** `MozillaAppServices` (Rust: logins, places, sync, viaduct networking, suggest), `glean-swift`, and network reachability to Mozilla services. Sign-in requires `com.apple.developer.applesignin`/associated domains and FxA servers.

**Qualification scope:** out of scope for a runtime pass — it is network- and entitlement-bound. The inventory records it so a missing "Sign in" flow is not misreported as a defect.

---

## 12. Telemetry, experimentation and crash reporting

**Implementation** — Glean build-phase generated metrics (`Client/Generated`, `Storage/Generated`, `Sync/Generated`), Nimbus FML (`nimbus.fml.yaml`, `nimbus-features/`), Sentry (`sentry-cocoa 9.32.0`), MetricKit (`MetricKitWrapper`), Mozilla Remote Settings (`firefox-ios/Client/Application/RemoteSettings/`), Merino suggestions.

**Qualification relevance:** these are *sources of startup latency and failure* in an offline container. The performance script records launch time and app-state transitions; if the app blocks on a network call at launch, that shows up as a launch-time outlier with a network trace rather than being blamed on the simulator.

---

## 13. First-run and onboarding surfaces

`firefox-ios/Client/Frontend/Onboarding/`, `BrowserKit/Sources/OnboardingKit/`, `firefox-ios/Client/Frontend/Home/` (homepage), `firefox-ios/Client/Nimbus`-driven feature flags.

The UI suite dismisses first-run surfaces by label (`Start Browsing`, `Continue`, `Not now`, `Skip`, `Close`, `Maybe later`) and records exactly what it found, so a stored onboarding state cannot silently change feature results between runs.

---

## 14. Area → fixture → verdict mapping used in `REPORT.md`

| Area | Fixture / action | Driver capability used |
| --- | --- | --- |
| Web engine | `index.html`, `webkit.html` | `tree.snapshot`, `pointer.click`, `text.replace`, `keyboard.press` |
| JavaScript / user scripts | `js.html` | same + text parsing of `PASS/FAIL` lines |
| Tabs | `tabs.html` → `tabs-dest.html` | `pointer.click`, tabs panel identifiers |
| Navigation / history | `nav.html`, `nav-b.html`, `/redirect`, `/slow` | toolbar back/forward identifiers |
| Cookies / storage | `cookies.html`, `/set-cookie` | navigation + text parse |
| Downloads | `download.html`, `/download/*` | `pointer.click` + panel text |
| Private browsing | `private.html?mode=normal|private` | menu → `MainMenu.newPrivateTab` |
| Permissions | `permissions.html` | `pointer.click` + prompt buttons |
| Accessibility | `accessibility.html` | `tree.snapshot` role/label inspection |
| Lifecycle | any page | `app.background`, `app.foreground`, `app.status` |
| Performance | navigation loop, `x86sim app-state` | wall-clock timing + process metrics |

Areas 10–13 (extensions, accounts/Sync, telemetry/Nimbus, onboarding) are inventoried but explicitly out of runtime scope, with the reason stated per area.
