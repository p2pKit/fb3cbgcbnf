# 03 — Twafiq: sanitized feature inventory (Phase A)

**Application:** Twafiq (Arabic-first, offline matchmaking management)
**Repository:** `Apdelrahman1911/twafiq` (private, `ADMIN` access)
**Pinned source commit:** `1785d95b792aae529a5b9036edbe69ac833a11e3`
**Qualification branch:** `qualify/ios-linux-campaign` (`a5352e3` at preparation time)
**Inspection:** strictly read-only; no application file was modified.

## 1. Project shape

| Aspect | Finding |
|---|---|
| Build system | Gradle 9.4.1 wrapper (checksum-pinned) + Kotlin Multiplatform; the iOS host is an Xcode project (`iosApp/iosApp.xcodeproj`) with one `Compile Kotlin Framework` run-script phase invoking `:shared:embedAndSignAppleFrameworkForXcode` |
| Language / UI | Kotlin `2.4.10`, Compose Multiplatform `1.11.1`, Material 3; Swift host (2 Swift files) embedding a Compose `UIViewController`; forced RTL |
| Modules | 14 Gradle modules: `shared`, `androidApp`, `desktopApp`, `core:{domain,database,matching,navigation,designsystem,backup,testing}`, `feature:{home,people,matches,settings}` |
| Source size | 71 Kotlin files, ~27,200 lines; 27 test files / 279 `@Test` functions (22 `commonTest`, 5 `jvmTest`; no `iosTest`/`androidHostTest` sources) |
| Persistence | Room `2.8.4` with bundled SQLite `2.6.2`; a Room database under Application Support; JSON backups under a sibling `Backups` directory; 7 schema migrations |
| DI / navigation | Koin `4.2.2`; Navigation 3 `1.1.x` with four independent tab stacks, typed routes, stale-token protection and a unified Back policy |
| iOS deployment | `IPHONEOS_DEPLOYMENT_TARGET = 15.0`, `ARCHS = arm64`, device family 1,2 |
| Bundle identity | Redacted in this public document; the private Debug variant uses a `.debug` suffix; the display name is localized |
| Assets | `Assets.xcassets` with AppIcon/AccentColor; `PrivacyInfo.xcprivacy` (file-timestamp API only, no tracking, no collected data) |
| Network / backend | None. No `URLSession`, no HTTP client, no backend, no accounts. No Android permissions and no iOS usage-description keys → no camera, photo, contacts, location, microphone, Bluetooth, notifications, tracking, or keychain use |
| Native / third-party deps | No CocoaPods, Carthage, SwiftPM packages, `.xcframework`s, cinterop `.def`s, or custom Xcode build phases beyond the Gradle framework embed. No Firebase/analytics SDK |
| Special build requirements | JDK 21 (Gradle daemon criteria), Android SDK 37 for the Android modules; iOS framework is a **static** Kotlin framework named `Shared`; Compose resources are present but not referenced by UI code |

## 2. Feature areas reachable in the iOS app

1. **Home** — Arabic welcome header, dashboard metrics (total people, full/partial matches, men/women, follow-up, active introductions), recent/best recommendations, rematch progress and retry states.
2. **People** — paginated list with permanent sequential numbers, search by name/phone/number, filter sheet (archive state, gender, governorate, education, marital status, housing, age range, status, sort), create/edit form (core fields, optional fields, partner preferences), profile with sections, notes (add/archive/restore), status changes, archive/restore, history, recommendation and case links.
3. **Matching** — recommendations list (full-only or percentage mode), recommendation detail with mutual requirement breakdown, start follow-up case, case detail with attempt history, stage changes, participant decisions, notes, rejection with reason/detail, reopen, stale-result handling.
4. **Settings** — matching mode and minimum percentage, per-field visibility and matching participation, managed option lists for nine categories (add/rename/enable/disable), local JSON backup creation and restore confirmation.
5. **Cross-cutting** — Arabic RTL layout and BiDi isolation, dynamic type/theming (light/dark), process death/relaunch state restoration for navigation, command idempotency, transactional writes, local-only data.

## 3. iOS-platform relevance

- Compose Multiplatform on iOS exercises Skia/Metal rendering, UIKit interop, CoreGraphics text, accessibility bridging, Foundation, and the bundled SQLite native driver.
- No hardware- or entitlement-dependent features are shipped, so camera/BLE/NFC/Face ID/APNs/StoreKit/VPN/widgets/App Intents are **not applicable** rather than blocked.
- The only host-side integration is the Kotlin static framework + `ComposeUIViewController`, which is exactly the KMP path the pinned Linux toolchain targets.

## 4. Test coverage mapping

| Area | Existing automated tests (source sets) |
|---|---|
| Domain validation, age, paging, settings | `commonTest` |
| Matching engine / rematch coordination | `commonTest` |
| Navigation stacks, restoration, Back policy | `commonTest` |
| Backup codec / file naming / manager | `commonTest`, `jvmTest` |
| Room repository, migrations | `jvmTest` |
| Feature view models (home, people, form, profile, matches, settings, backup) | `commonTest` |
| Compose scaffold / key guard / Koin lifecycle | `commonTest`, `jvmTest` |

No iOS-native test source set exists; the qualification runs the existing `commonTest` suite as a Kotlin/Native executable in the simulator, plus UI-level acceptance.
