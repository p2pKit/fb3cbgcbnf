# Organic Maps — iOS Feature Inventory (pinned `389c466`)

Application: `organicmaps/organicmaps` — public, Apache-2.0 source (`LICENSE` is a symlink to
`LICENSES/Apache-2.0.txt`), map data under `DATA_LICENSE.txt` (ODbL/CC BY-SA). Default branch
`master`, inspected at commit `389c466cf6c90d229cf2256b011a822fe6f36cee` (2026-12-04).

The app is a single Objective-C++/Swift/C++ iOS application (`OMaps`) with three in-tree
frameworks/extensions and a C++ navigation/map-rendering core ("Drape"). Everything below is
derived from the pinned tree, not from documentation claims.

## 1. Language and module composition

| Area | Path | Count | Notes |
|---|---|---|---|
| Swift | `iphone/Maps` | 396 `.swift` | app UI, settings, routing UI, CarPlay, Live Activity |
| Swift | `iphone/Chart` | 14 `.swift` | elevation/speed chart framework |
| Swift | `iphone/CoreApi` | 2 `.swift` | CoreApi framework facade |
| Objective-C++ | `iphone/**` | 127 `.mm` | map view, framework bridge, renderers, TTS |
| Objective-C | `iphone/**` | 62 `.m` | legacy UI/alerts |
| C++ core | `libs/**` | 1 158 `.cpp` / 950 `.hpp` | map, routing, search, storage, drape |
| Metal shaders | `libs/shaders/Metal` | 14 `.metal` | Drape render/filter pipelines |
| GLSL shaders | `libs/shaders/GL` | 92 `.glsl` | OpenGL ES fallback backend |

Bridging is bidirectional: `iphone/Maps/Bridging-Header.h` exposes Objective-C/C++ headers to
Swift, while 61 Objective-C++ translation units import the generated `SwiftBridge.h`
(`SWIFT_OBJC_INTERFACE_HEADER_NAME`). `CoreApi` is consumed as a module (`#import <CoreApi/CoreApi.h>`,
`CoreApi.modulemap`). Language settings: Swift 5.5, C++23 (`CLANG_CXX_LANGUAGE_STANDARD = c++23`),
C23, ARC, modules enabled (`xcode/common.xcconfig`).

## 2. Feature inventory

Legend — **Runtime testable on pinned platform?** is an a-priori assessment from the source and
the documented platform capabilities; nothing in this table was executed (Phase B is
secret-blocked, see `REPORT.md`).

| # | Feature | Implementation (source) | Runtime testable? | Notes / dependencies |
|---|---|---|---|---|
| 1 | Vector offline map rendering | `libs/drape*`, `libs/map/framework.cpp`, `EAGLView.mm` | Yes, after build | Metal by default on Apple; OpenGL ES 3 fallback |
| 2 | Metal render backend | `libs/drape/metal/*.mm` (14 files), `iphone/Maps/Core/MapRendering/MetalContextFactory.mm` | **Build-blocked** | Needs precompiled `shaders_metal.metallib` |
| 3 | OpenGL ES 3 fallback | `libs/drape/oglcontext.cpp`, `iphone/Maps/Core/MapRendering/iosOGLContextFactory.*` | Unverified | Selected only when Metal device is nil or preference says so |
| 4 | Map data download / update | `libs/storage/*` (`downloader`, `country_tree`), `iphone/Maps/UI/Downloader` | Yes | Requires network/CDN; offline-after-download |
| 5 | Offline search | `libs/search/*` (ranker, pre-ranker, categories, hotels) | Yes | Needs a downloaded `.mwm` |
| 6 | Routing: car / pedestrian / bicycle / transit / ruler | `libs/routing/*`, `RouterType` in `libs/routing/router.hpp:32` | Partial | Needs downloaded map(s); transit data availability varies |
| 7 | Turn-by-turn navigation + TTS | `iphone/Maps/Core/Routing`, `MWMTextToSpeech.mm` (`AVSpeechSynthesizer`) | Partial | Voice audio is not observable headlessly |
| 8 | Simulated location | `MWMLocationManager.mm`; platform injection | Yes | `x86sim location set <lat>,<lon>` is documented parity with `simctl location` |
| 9 | Pan / pinch zoom / rotate gestures | `iphone/Maps/UI/Map/MapViewController.mm:594` (`UIRotationGestureRecognizer`), Drape gesture handling | Pan/zoom yes; rotate limited | UITA exposes `pointer.swipe`/`pointer.pinch` but no two-finger rotate |
| 10 | Place page / POI details | `iphone/Maps/UI/PlacePage` | Yes | |
| 11 | Bookmarks and tracks | `libs/map/bookmark*`, `gps_track*`, `iphone/Maps/UI/Bookmarks` | Yes | |
| 12 | Track recording Live Activity | `iphone/Maps/OMapsWidgetExtension/LiveActivity/*` (ActivityKit, AppIntents) | Unverified | Live Activities need host support |
| 13 | Home-screen widget | `OMapsWidgetExtension` (`com.apple.product-type.app-extension`) | Unverified | WidgetKit in simulator |
| 14 | GPX / KML / KMZ / GeoJSON import-export | `OMaps.plist` document types, `libs/kml`, `libs/ge0` | Yes (Files picker) | File provider / document picker |
| 15 | CarPlay map scene | 52 source files under `iphone/Maps/Core/CarPlay` + `UI/CarPlay`; entitlement `com.apple.developer.carplay-maps` | **No** | No CarPlay hardware/transport in simulator |
| 16 | iCloud bookmarks sync | entitlement `com.apple.developer.icloud-services` (CloudKit, CloudDocuments); `iphone/Maps/Core/iCloud` | Unverified | Requires iCloud account/entitlements |
| 17 | Push notifications | entitlement `aps-environment`; `Core/EventListening` | No | No APNs in simulator |
| 18 | Deep links / URL schemes | `mapswithme`, `mapsme`, `ge0`, `geo`, `om`, `mapswithmepro`, `geo-navigation`; `mwm_url.cpp` | Yes | `simctl openurl` equivalent supported |
| 19 | OSM POI editor | `libs/editor`, `iphone/Maps/UI/Editor` | Yes | Requires OAuth login for upload |
| 20 | Elevation profile chart | `iphone/Chart` framework, `libs/map/elevation_info` | Yes | SwiftUI/UIKit |
| 21 | Terrain / 3D buildings | `libs/terrain`, `.twm` data, Drape 3D shaders | Yes | Needs downloaded terrain |
| 22 | Traffic speed display | `libs/traffic` | Unverified | Data source dependent |
| 23 | Isolines (elevation contours) | `libs/map/isolines_manager` | Yes | Toggle in settings |
| 24 | 57 UI localizations | `iphone/**/*.lproj` (57 dirs), `data/strings` | Yes | Resource-heavy build |
| 25 | Rate prompt (StoreKit) | `iphone/Maps/Core/RateUs/RateUsManager.swift` | No | StoreKit needs App Store context |
| 26 | Share sheet / Mail / Safari / Spotlight | `UIActivityViewController`, `MessageUI`, `SafariServices`, `CoreSpotlight` | Partial | Cross-process sheets need UITA support |

## 3. Entitlements and app metadata (release build)

`iphone/Maps/OMaps-Release.entitlements` declares: `aps-environment`, associated domains
(`applinks:omaps.app`), `com.apple.developer.carplay-maps`, `com.apple.developer.navigation-app`,
iCloud containers/services (CloudKit + CloudDocuments), ubiquity KV store. The app target also has
`TARGETED_DEVICE_FAMILY = "1,2"`, `IPHONEOS_DEPLOYMENT_TARGET = 16.2` (project-level default 15.0),
`SUPPORTED_PLATFORMS = "iphonesimulator iphoneos"`, `VALID_ARCHS[sdk=iphonesimulator*] = x86_64 arm64`.

Bundle identifiers: `app.organicmaps` (Release), `app.organicmaps.debug` (Debug),
`app.organicmaps.tests` (unit tests), `app.organicmaps.widgetextension` /
`app.organicmaps.debug.widgetextension` (extension).

## 4. Test assets already in the repository

- 36 `libs/**/*_tests` directories (GoogleTest, driven by CMake/CTest on desktop platforms).
- iOS XCTest target `OMapsTests` (`com.apple.product-type.bundle.unit-test`, 45 XCTest source files),
  hosted in the app (`TEST_HOST`), covering location manager, iCloud monitors, deep-link conversion,
  search-on-map, place page and downloader.
- `iphone/Chart/ChartTests` (Swift unit tests) and `xcode/shaders/shaders_tests`.
- `OMapsTests` and the app both require a booted simulator and a signed/installed host app.

## 5. What the features imply for qualification

1. Every interactive feature except CarPlay/StoreKit/push is reachable through UIKit accessibility,
   so `ui-test-actions` can drive them *if* an `.app` exists.
2. Map rendering is the gate: without a compiled `shaders_metal.metallib`, launch either aborts in
   `newLibraryWithFile:` (Metal path) or falls back to OpenGL ES 3, whose simulator support is not a
   documented platform guarantee.
3. Offline rendering/search/routing tests need at least one downloaded region; a fresh simulator has
   only the world overview, so the UITA flow must download a small country first or accept a
   network-dependent pre-step.
