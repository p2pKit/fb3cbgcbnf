# PeopleInSpace — Feature Inventory (pinned `2db46a0`)

Application: **PeopleInSpace** — `https://github.com/joreilly/PeopleInSpace`
Pinned revision: **`2db46a039837989b3a9337a56bab832318c05fa4`** (2026-11-08T11:10:12Z, `main`)
License: **Apache-2.0** (`LICENSE`, verified at the pinned revision)
Access: public repository, not archived.

This inventory is the Phase A source-of-truth for what the iOS client actually contains at
this revision. Every claim below cites a path in the pinned tree. It exists so the
qualification can distinguish "the feature is not in this revision" from "the feature
failed on the platform".

## 1. Clients in this revision

| Client | Module / path | UI technology | iOS? |
|---|---|---|---|
| Android phone | `app/` | Jetpack Compose + Glance widget | no |
| Wear OS | `wearApp/` | Compose for Wear OS | no |
| **iOS** | `PeopleInSpaceSwiftUI/` | **SwiftUI host + Compose Multiplatform screen** | **yes** |
| Desktop | `compose-desktop/` | Compose for Desktop (JVM) | no |
| Web | `compose-web/` | Compose for Web (Kotlin/Wasm) | no |
| Windows | `windows/`, `:common` `mingwX64` | .NET WinUI 3 via NuGet | no |
| Backend | `backend/` | Ktor/Netty on App Engine | no |
| MCP server | `mcp-server/` | Kotlin MCP SDK over stdio | no |

**There is no separate Compose Multiplatform *iOS app* target at this revision.** The
assignment's "Compose Multiplatform iOS client" exists as *Compose UI embedded inside the
SwiftUI app*, not as a second app. Concretely:

- `common/src/iOSMain/kotlin/com/surrus/common/ui/SharedViewControllers.kt` exposes
  `ISSPositionContentViewController(viewModel:nativeViewFactory:)` which wraps the shared
  Compose UI in `ComposeUIViewController`.
- `PeopleInSpaceSwiftUI/.../ISSPositionScreen.swift` hosts that controller through
  `UIViewControllerRepresentable`.
- `common/src/nonWindowsMain/.../ui/ISSPositionContent.kt` is the Compose screen
  (Material3 cards + coordinates + map slot).
- `common/src/iOSMain/.../ui/ISSMapView.ios.kt` puts a native `MapKit` view **inside**
  Compose through `UIKitViewController` interop with
  `UIKitInteropInteractionMode.NonCooperative` and `isNativeAccessibilityEnabled = true`.

So one iOS app exercises both UI toolkits and both directions of interop
(SwiftUI → Compose, Compose → UIKit/MapKit).

## 2. Shared business logic (`:common`, `:db`)

| Concern | Implementation | Path |
|---|---|---|
| View models | `PersonListViewModel`, `ISSPositionViewModel` (`androidx.lifecycle.ViewModel`) exposing `StateFlow` | `common/src/nonWindowsMain/.../viewmodel/` |
| UI-state projection | `personListUiState()`, `issPositionUiState()` — pure `combine`/`map`/`onStart` | `common/src/commonMain/.../viewmodel/UiStateFlows.kt` |
| Repository (offline-first) | `PeopleInSpaceRepository`: DB is the source of truth, network refresh deletes+inserts | `common/src/commonMain/.../repository/PeopleInSpaceRepository.kt` |
| Local database | SQLDelight 2.4.1 `PeopleInSpaceDatabase`, `generateAsync = true`, native driver on Apple | `db/`, `common/src/iOSMain/.../di/Koin.ios.kt` |
| Networking | Ktor `HttpClient` + `ContentNegotiation(Json)`; Darwin engine on Apple | `common/src/commonMain/.../remote/`, `.../di/Dependencies.kt` |
| Serialization | `kotlinx.serialization` data classes `AstroResult`, `Assignment`, `IssPosition`, `OrbitPoint` | `common/src/commonMain/.../remote/` |
| DI | Koin 4.2.2 + Koin annotations + Koin compiler plugin; `initKoin()`, `personListViewModel()`, `issPositionViewModel()` are the Swift-facing entry points | `common/src/nonWindowsMain/.../di/Koin.kt` |
| Logging | Kermit (`Logger.withTag`) | repository |
| ISS polling | `pollISSPosition()` loops every `POLL_INTERVAL = 10_000 ms` | repository |

## 3. Remote services (network required for first-run content)

| Endpoint | Purpose | Notes |
|---|---|---|
| `https://people-in-space-proxy.ew.r.appspot.com/astros.json` | astronaut list (own Ktor backend proxying The Space Devs) | project-owned App Engine service |
| `https://api.wheretheiss.at/v1/satellites/25544` | current ISS position | polled every 10 s |
| `https://www.astroviewer.net/iss/ws/orbit.php?sat=25544` | predicted orbit points | `AstroviewerApi` |

Consequence for qualification: the *list* needs a live backend, and the *ISS coordinates*
need `api.wheretheiss.at`. Both are third-party availability dependencies, not app defects.
Cached rows come from SQLDelight, so a relaunch can render content without the network.

## 4. iOS app composition (SwiftUI client)

Six Swift sources, all compiled into the app target:

| File | Role | Platform API surface |
|---|---|---|
| `iOSApp.swift` | `@main`, calls `di.initKoin()` from the Swift Export module | SwiftUI App |
| `ContentView.swift` | `TabView` (People / ISS Position), `NavigationSplitView` list-detail, `AsyncImage` rows, error/loading states, `ShareLink` | SwiftUI, `Color(.systemGroupedBackground)` |
| `Observing.swift` | `KotlinTypedStateFlow` → SwiftUI `@State` bridge using `asAsyncSequence()` | `import KotlinCoroutineSupport` |
| `ISSPositionScreen.swift` | hosts `ui.ISSPositionContentViewController` | `UIViewControllerRepresentable`, `import MapKit` |
| `NativeISSMapView.swift` | SwiftUI `Map` with `MapPin` annotation driven by `viewModel.position` | MapKit |
| `NativeViewFactory.swift` | `iOSNativeViewFactory: KotlinBase, ui.NativeViewFactory` — Swift implementation of a Kotlin interface (reverse interop) | `import KotlinRuntime` |

`ContentView.swift` displays the sealed `PersonListUiState` via `sealedType()` and switches
on `.loading` / `.error(let failure)` / `.success(let success)`; the detail screen shows
craft, nationality, biography, and an "Additional Information" card.

### Build-system facts that matter for Linux qualification

- Kotlin **2.5.0-Beta2**, Compose Multiplatform **1.12.2**, AGP **9.5.1**, Gradle **9.6.1**,
  Ktor **3.6.1**, SQLDelight **2.4.1**, Koin **4.2.2**, kotlinx-serialization **1.12.0**
  (`gradle/libs.versions.toml`).
- `:common` and `:db` declare `iosArm64()` + `iosSimulatorArm64()`.
- **No `binaries.framework` anywhere in `:common`** — the only `binaries` blocks are the
  MinGW shared library (`common/build.gradle.kts`) and the backend/desktop executables.
  `common/common.podspec` is a stale leftover that still references
  `build/cocoapods/framework/common.framework`; nothing consumes it.
- The iOS integration is **Swift Export**, not Obj-C interop:
  - `common/build.gradle.kts` `export { swift { moduleName = "Common"; rootPackage = "dev.johnoreilly.common" } }`
  - `:ios-export` (`ios-export/build.gradle.kts`) exports `moduleName = "Shared"` with
    `xcodeIntegration { configure(...) }` for Koin, serialization and lifecycle (HIDDEN).
  - `PeopleInSpaceSwiftUI.xcodeproj` Run Script build phase runs
    `./gradlew :ios-export:embedSwiftExportForXcode` (Debug and Release configurations).
- Deployment target **iOS 18.0**; `OTHER_LDFLAGS = -lsqlite3`; `TARGETED_DEVICE_FAMILY = 1,2`;
  `SUPPORTED_PLATFORMS = iphoneos iphonesimulator`; no CocoaPods, no SPM packages, no
  custom resource build phases.
- `Info.plist` still declares `UIRequiredDeviceCapabilities = [armv7]` (inherited from an
  older template). Recorded as an observation, not a defect: iOS treats it as satisfied.
- `Assets.xcassets/AppIcon.appiconset/Contents.json` lists sizes but **no image files**, so
  the app ships without an icon asset. `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` is set,
  so `actool` runs on an empty set. The manifest therefore does not declare `appIcon`.

## 5. Test surfaces that exist in the repository

| Suite | Task | Runs on Linux? |
|---|---|---|
| Shared logic (5 tests: loading/refresh/error/cached-retain/ISS polling) | `:common:jvmTest` | yes — JVM only |
| Shared Compose UI tests (2 files, `runComposeUiTest`) | `:common:jvmTest` (`nonWindowsTest` source set) | yes — JVM only |
| Same suites on Apple targets | `:common:iosSimulatorArm64Test` | requires Apple targets on this host |
| End-to-end UI flow shared by Android and iOS (Maestro) | `maestro/PeopleInSpace.flow` | needs an emulator/simulator + Maestro |
| Upstream CI | `.github/workflows/ios.yml` on `macos-26`: `xcodebuild` + `simctl` + Maestro | macOS only |

Accessibility hooks the UI suite relies on:

- SwiftUI rows carry `.accessibilityIdentifier("person\(index)")` → `person0`, `person1`, …
- Tab items are `Label("People")` / `Label("ISS Position")`.
- Navigation titles are "People In Space" (list) and "ISS Position" (tab/screen).
- Compose content exposes "ISS Current Location", "Latitude", "Longitude" as text.

## 6. What is *not* in this revision (do not test it)

- No widgets, Live Activities, App Intents, Keychain use, biometrics, camera, Bluetooth,
  push notifications, sign-in, purchases, or file import/export on iOS.
- No CocoaPods, no third-party Swift packages, no Swift macros.
- No separate Compose iOS app target, and no `iosApp/` directory (the SwiftUI client lives in
  `PeopleInSpaceSwiftUI/`).

## 7. Qualification-relevant risk list

1. **Kotlin/Native Apple targets on a Linux host.** The pinned Kotlin release disables all
   Apple targets on `LINUX_X64` (`HostManager.enabledByHost`), so `:common`/`:ios-export`
   Apple tasks do not exist on the runner unless a matching Linux-host Apple patch is
   supplied. Kotlin here is `2.5.0-Beta2`; the workspace's `kotlin-linux-apple` integration
   supports only 2.4.10/2.4.20/2.4.21 **release** versions.
2. **Swift Export on Linux.** `embedSwiftExportForXcode` is designed to be driven by Xcode
   (it reads `TARGET_BUILD_DIR`, `FRAMEWORKS_FOLDER_PATH`, `SDK_NAME`, …). Any Linux harness
   must synthesise that environment and then feed the produced Swift modules and static
   archive to the Swift host compile. The exact output layout of a 2.5.0-Beta Swift Export
   run is not documented, so the harness discovers it at run time and records it.
3. **Android Gradle plugin.** `:common` and `:db` apply
   `com.android.kotlin.multiplatform.library` with `compileSdk = 37`, so even an iOS-only
   Gradle invocation needs an Android SDK platform to configure.
4. **Empty app icon set** and `UIRequiredDeviceCapabilities = armv7` (cosmetic/legacy).
5. **Third-party network dependencies** for list and ISS data.
