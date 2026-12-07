# Ice Cubes — Static Build-System Analysis (Phase A)

Status: **static inspection only** — no build was executed (see `CHECKPOINT.md`, precondition blocked).
Everything below is derived from the pinned source tree and from the pinned `xtool` / `x86sim` revisions, with file
and line references so that a future run can verify each claim empirically.

| Item | Value |
|---|---|
| Application | Ice Cubes (Mastodon client) |
| Upstream repo | `https://github.com/Dimillian/IceCubesApp` (public) |
| Pinned commit | `98098b9c4b5928f89f338203193c2bf40ab7f38c` |
| Commit date | 2026-10-13 20:27:37 +0200 |
| Commit subject | `chore: bump app and extension versions to 2.1.7` |
| Default branch | `main` (HEAD == pinned commit at inspection time) |
| License | **AGPL-3.0** (`LICENSE`, GNU AFFERO GPL v3, 34 KB) — OSI-approved, public, freely cloneable |
| Repo size | ~200 MB `.git`, 2 696 commits, 760 tracked files |
| Version strings | `MARKETING_VERSION = 2.1.7`, `CURRENT_PROJECT_VERSION = 3066` |
| Language surface | 431 Swift files, 44 802 lines of Swift |

Access verification: `git clone` of the public repo succeeded anonymously (no credentials, no LFS, no submodules —
`.gitmodules` is absent). No private dependency is required to *read* the project.

---

## 1. Project shape

```
IceCubesApp.xcodeproj          objectVersion = 70 (Xcode 16 format), compatibilityVersion "Xcode 14.0"
├── IceCubesApp                    com.apple.product-type.application
├── IceCubesAppWidgetsExtensionExtension   com.apple.product-type.app-extension (WidgetKit)
├── IceCubesNotifications          com.apple.product-type.app-extension (UNNotificationServiceExtension)
├── IceCubesShareExtension         com.apple.product-type.app-extension (share sheet)
└── IceCubesActionExtension        com.apple.product-type.app-extension (action sheet / JS-based)
Packages/     13 local SwiftPM packages (2.6 kloc … 10 kloc each)
AppIcon.icon  Icon Composer document (Xcode 26 feature) — one PNG asset + icon.json
```

Five targets, **four of which are app extensions that must be embedded in the app bundle** (`PlugIns/*.appex`).
There are **no** `PBXShellScriptBuildPhase` entries in the project: the only scripts are Xcode Cloud hooks
(`ci_scripts/*.sh`), which are not part of the build graph.

### 1.1 Sources are file-system-synchronised (Xcode 16 `PBXFileSystemSynchronizedRootGroup`)

All five `PBXSourcesBuildPhase` objects are empty (`project.pbxproj:629–653`). Target membership is declared by five
synchronised root groups (`project.pbxproj:213–219`) plus nine exception sets (`project.pbxproj:141–210`).
Effective membership, derived from those exception sets:

| Target | Sources | Resources |
|---|---|---|
| `IceCubesApp` | `IceCubesApp/App/**` (36 files) + `IceCubesAppIntents/**` **except** `ListEntity.swift` | `IceCubesApp/Assets.xcassets`, `IceCubesApp/Resources/**`, `IceCubesApp/Embeds/**`; `Info.plist` excluded from resources |
| `IceCubesAppWidgetsExtensionExtension` | `IceCubesAppWidgetsExtension/**` + `IceCubesAppIntents/{AppAccountEntity,ListEntity,TimelineFilterEntity}.swift` | widget asset catalog; `Info.plist` excluded |
| `IceCubesNotifications` | `IceCubesNotifications/**` | + `Embeds/glass.caf`, `Embeds/glass.wav`, `Resources/Localization/Localizable.xcstrings` |
| `IceCubesShareExtension` | `IceCubesShareExtension/**` | + `Resources/Localization/Localizable.xcstrings` |
| `IceCubesActionExtension` | `IceCubesActionExtension/**` | `Info.plist` excluded; `Assets.xcassets/ActionIcon` |

Any tool that only understands classic `PBXSourcesBuildPhase` file lists will build **zero** app sources. This is the
single highest-risk structural property of this app for a `pbxproj`-consuming build engine.

### 1.2 Build settings (target level, from `project.pbxproj`)

| Setting | Value |
|---|---|
| `IPHONEOS_DEPLOYMENT_TARGET` | `18.5` (all targets) |
| `SWIFT_VERSION` | `6.0` (project `""` ⇒ inherited 6.0), `SWIFT_STRICT_CONCURRENCY = complete` |
| `SUPPORTED_PLATFORMS` | `iphoneos iphonesimulator xros xrsimulator` (app, notifications); `iphoneos iphonesimulator` (extensions) |
| `TARGETED_DEVICE_FAMILY` | `1,2,7` (app / notifications) and `1,2` (extensions) |
| `CODE_SIGN_STYLE` | `Automatic`, `DEVELOPMENT_TEAM = Z6P74P6T99` (upstream author's team) |
| `GENERATE_INFOPLIST_FILE` | `YES` + partial `INFOPLIST_FILE` per target |
| `ENABLE_USER_SCRIPT_SANDBOXING` | `YES` |
| `ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME` | `AccentColor` |

### 1.3 Xcodeproj-relative configuration hazard

Both project-level configurations reference a **base configuration file that is git-ignored**:

```
project.pbxproj:929  baseConfigurationReference = DD31E2E5… /* IceCubesApp.xcconfig */;      (Debug)
project.pbxproj:997  baseConfigurationReference = 9F7D9395… /* IceCubesApp-release.xcconfig */; (Release)
.gitignore:92        IceCubesApp.xcconfig
```

Only `IceCubesApp.xcconfig.template` (`DEVELOPMENT_TEAM = YOUR_TEAM_ID`, `BUNDLE_ID_PREFIX = com.example`) and
`IceCubesApp-release.xcconfig` (the author's team `Z6P74P6T99`, prefix `com.thomasricouard`) are tracked.
Consequences for a faithful build of a clean clone:

* `IceCubesApp.xcconfig` is **missing** in Debug ⇒ the app target falls back to its own `DEVELOPMENT_TEAM`
  (`Z6P74P6T99`, hard-coded) but **all four extensions** use `DEVELOPMENT_TEAM = "$(DEVELOPMENT_TEAM)"` and
  `PRODUCT_BUNDLE_IDENTIFIER = "$(BUNDLE_ID_PREFIX).IceCubesApp.…"` — both undefined without the xcconfig.
  An unmodified clean clone therefore cannot resolve extension bundle identifiers.
* This is an **application-side/upstream configuration property**, not a platform defect. The qualification harness
  must supply a synthetic `IceCubesApp.xcconfig` (or `-BUNDLE_ID_PREFIX=` / `-DEVELOPMENT_TEAM=` overrides) in the
  checkout — a *harness* input, never a source patch.

### 1.4 Entitlements (all five targets)

`IceCubesApp/App/IceCubesApp.entitlements` (Debug) and `…-release.entitlements` (Release) declare:
`aps-environment: development`, `com.apple.developer.icloud-services: [CloudKit]` +
`com.apple.developer.icloud-container-identifiers: [iCloud.icecubesapp]`,
`com.apple.developer.usernotifications.communication`, `com.apple.security.application-groups`,
`com.apple.security.files.user-selected.read-write`, `com.apple.security.network.client`,
`com.apple.security.personal-information.photos-library`, `keychain-access-groups`.
Extensions add the same app group + keychain group (share/action/notifications/widgets).

Platform relevance: CloudKit, APNs, App Groups, Keychain sharing, Photos library. On the Linux simulator only the
*entitlement-free* code paths can be exercised; **CloudKit container, APNs, App Group container sharing across
processes and Photos-library access are simulator/hardware boundaries to be verified, not assumed broken**.

---

## 2. Swift package graph

Root has **no** `Package.swift` (verified: absent at pinned commit). Dependency graph is expressed by
`IceCubesApp.xcodeproj` (4 remote `XCRemoteSwiftPackageReference`s + 9 local `XCLocalSwiftPackageReference`s) and by
13 `Packages/*/Package.swift` manifests, all at `swift-tools-version: 6.2`, `platforms: [.iOS(.v18), .visionOS(.v1)]`,
`swiftLanguageMode(.v6)` and (for UI packages) `.defaultIsolation(MainActor.self)`.

### 2.1 Local packages (13)

| Package | Sources | Depends on |
|---|---|---|
| `Models` | 54 files | SwiftSoup |
| `NetworkClient` | 30 | Models |
| `Env` | 26 | Models, NetworkClient, KeychainSwift, TelemetryDeck |
| `DesignSystem` | 29 | Models, Env, Nuke (NukeUI), EmojiText, Gifu |
| `AppAccount` | 5 | NetworkClient, Models, Env, DesignSystem |
| `MediaUI` | 9 | Models, DesignSystem |
| `StatusKit` | 76 | AppAccount, Models, MediaUI, NetworkClient, Env, DesignSystem, LRUCache |
| `Timeline` | 16 | NetworkClient, Models, Env, StatusKit, DesignSystem, SwiftUI-Introspect, Bodega |
| `Account` | 43 | NetworkClient, Models, StatusKit, Env, DesignSystem, ButtonKit, WrappingHStack |
| `Explore` | 10 | Account, NetworkClient, Models, Env, StatusKit, DesignSystem |
| `Lists` | 5 | Account, NetworkClient, Models, Env, DesignSystem |
| `Notifications` | 19 | NetworkClient, Models, Env, StatusKit, DesignSystem |
| `Conversations` | 9 | Models, NetworkClient, Env, DesignSystem, StatusKit |

Test targets exist in 5 packages: `AccountTests`, `EnvTests`, `ModelsTests`, `NetworkClientTests`, `StatusKitTests`
(and `TimelineTests`). They use XCTest **and** swift-testing (`import Testing` in 8 files).

### 2.2 Remote pins (`IceCubesApp.xcodeproj/…/swiftpm/Package.resolved`, v3, 18 pins / 15 repos)

| Identity | Pin | Note |
|---|---|---|
| `bodega` | 2.1.3 | exact |
| `buttonkit` | 0.8.1 | from 0.8.1 |
| `emojitext` | branch `fix-ios26` | **branch pin — not reproducible by version** |
| `gifu` | 4.0.1 | |
| `keychain-swift` | 24.0.0 | |
| `lrucache` | 1.3.0 | transitive bump (declared `from: 1.0.4`) |
| `nuke` | 13.2.0 | exact |
| `purchases-ios-spm` | 5.89.0 | RevenueCat — **ships `RevenueCat.xcframework` binary targets** |
| `sfsafesymbols` | 7.0.0 | |
| `sqlite.swift` | 0.16.0 | transitive (Bodega) |
| `swift-cmark` / `swift-markdown` | 0.8.0 | transitive (TelemetryDeck) |
| `swiftsdk` | 2.14.2 | TelemetryDeck |
| `swiftsoup` | 2.13.9 | |
| `swiftui-introspect` | 26.0.2 | exact |
| `wishkit-ios` / `wishkit-ios-shared` | 5.2.1 / 1.5.0 | **binary `.xcframework` products** |
| `wrappinghstack` | 2.2.11 | |

Two of these (`RevenueCat`, `WishKit`) are **closed-source binary xcframeworks**. A Linux/SwiftPM build must resolve
`ios-arm64` / `ios-arm64_x86_64-simulator` slices from an `.xcframework` while compiling for a Darwin triple — this is
a first-class empirical question for `xtool`, not a given. `EmojiText` is pinned to a branch, so any build is only
reproducible while that branch head does not move.

### 2.3 First-party languages / features that stress the toolchain

* **Swift 6 language mode with `complete` strict concurrency** and `defaultIsolation(MainActor.self)` on 8 targets.
  Requires a Swift 6.2+ compiler (`6.4.3` in the pinned baseline) **and** the tools-version 6.2 manifest parser.
* `import FoundationModels` (`StatusKit/…/AIPrompt.swift:4`, `EditorStore.swift:11`) — Apple Intelligence on-device
  model; iOS 26+ framework. Must be availability-gated at runtime; only present in the iOS 27.2 SDK.
* No Swift macro packages, no `CompilerPluginSupport`, no `-load-plugin`, no `.metal` shaders, no `Package.swift`
  plugin targets. **Nothing in the graph requires a host-side macro/plugin build.**
* No CocoaPods, Carthage, Bazel, Tuist, CMake, Go, Rust or Node build steps.

---

## 3. Resource / asset compilation surface

| Asset | Handling requirement | Risk |
|---|---|---|
| `IceCubesApp/Assets.xcassets` (≈70 image/appicon sets + `AppIcon.solidimagestack`) | `actool` | `.solidimagestack` + `AppIcon.icon` are **Xcode 26 Icon Composer** formats; the campaign's `actool` is built from `x86sim/tools/dev/actool` and its support for these must be verified |
| `IceCubesApp/Resources/Localization/Localizable.xcstrings` (2.2 MB, 741 keys) | Xcode string-catalog compilation (`xcstringstool`) | x86sim provides `xcstringstool`; `xtool` string handling is `StringsCompiler.swift` for `.strings`, catalog parity unverified |
| 12 `.lproj/InfoPlist.strings` (action extension) | string compilation + per-extension resource copy | low |
| `IceCubesApp/Embeds/*.wav/.caf` (11 sound files) | resource copy | low |
| `IceCubesApp/Embeds/*.ttf/.otf` (2 fonts, declared in `UIAppFonts`) | resource copy | low |
| `AlternateIcons/` + 40+ `AppIconAlternate*.appiconset` | `actool` + `CFBundleIcons`/alternate-icon metadata | alternate icon switching needs `UIApplication.setAlternateIconName`; simulator behaviour unverified |
| `IceCubesApp/Resources/Preview Assets.xcassets` | must be **excluded** from release | trivial |
| No `PrivacyInfo.xcprivacy` in tree | none needed | n/a |

---

## 4. Feasibility of each build route (honest classification)

### Route A — existing Xcode configuration, built by a Linux Xcode-equivalent
The project is a plain 5-target Xcode app: no build scripts, no codegen, no CocoaPods. The `x86sim` docs for the
pinned revision describe a native path: *"Xcode project or workspace → Apple's open-source Swift Build through
x86Sim's `xcodebuild`"* (`x86sim docs/BUILDING-APPS.md`), with `x86sim dev setup swiftbuild` (~220 MB) as the only
extra setup, and it explicitly claims extension embedding and Swift packages are handled. Known upstream-stated gaps
there: UI-test *targets*, non-shared schemes, some App Intents metadata, BSD-only script phases, and IB files the
Linux `ibtool` refuses — **none of which apply here** (no IB files, shared schemes present, no script phases).
⇒ **Highest-fidelity route. Requires empirical validation.** Not the route the campaign baseline's `xtool.yml`-only
assumption describes; it must be labelled as such if used.

### Route B — external `xtool` manifest (SwiftPM wrapper + `xtool.yml`), no app edits
Structurally expressible (see `xtool/README.md` and `xtool/Package.swift.template`), because `xtool` at the pinned
revision supports `product`, `iconPath`, `resources`, `extensions[].product/infoPath/entitlementsPath`
(`Sources/PackLib/PackSchema.swift`, `Examples/DemoExtensions/xtool.yml`) and generates a synthetic `.xcodeproj`
(`Sources/PackLib/XcodePacker.swift`) with one target per product, including `com.apple.product-type.app-extension`
(`XcodePacker.swift`, `APPLICATION_EXTENSION_API_ONLY` branch).

**But it cannot be faithful**, for reasons that are structural rather than fixable by manifest wording:

1. **Membership is filesystem-synchronised.** A wrapper package must re-declare target membership by hand
   (`sources:`/`exclude:`), duplicating §1.1. Any drift between manifest and project silently changes the product.
2. **App icon.** `xtool.yml:iconPath` accepts a **PNG only** (`PackSchema.swift` validation:
   `iconPath should have a 'png' path extension`). Ice Cubes ships an Icon Composer `.icon` + `AppIcon.solidimagestack`
   and no 1024 px standalone PNG ⇒ the manifest build cannot reproduce the icon.
3. **Binary xcframeworks.** RevenueCat/WishKit resolution under a SwiftPM-on-Linux Darwin destination is unverified.
4. **SwiftData model container** is declared in code (`AppView.swift` `@Query`), so no `.xcdatamodeld` to compile —
   good — but the app's `ModelContainer` schema is app-target-only code that must compile as an executable target.
5. **String catalog parity** for the per-extension `Localizable.xcstrings` copies (extensions each embed it; a
   wrapper must map the same file into three products).
6. The wrapper must live **at the app checkout root** (SwiftPM forbids target paths outside the package root), i.e. it
   *adds* `Package.swift` + `xtool.yml` to the checkout. That is not a source edit, but it does change x86sim's
   project-kind detection ("an Xcode project next to a `Package.swift` builds as the project").
⇒ **Feasible to express, NOT feasible to call faithful.** Provided as an experimental reference (`xtool/`), to be
labelled `REDUCED-FIDELITY` in any verdict it produces.

### Route C — blocked
Nothing in this app is blocked by an unsupported build system. There is no CocoaPods/Tuist/Bazel/macro/CMake
requirement, no private dependency, no LFS payload, and the repo is public and AGPL-licensed.

---

## 5. Runtime surface relevant to the simulator

| Area | Concrete dependency | Expected on `x86sim` |
|---|---|---|
| Rendering | SwiftUI (`266` imports), `.tabViewStyle(.sidebarAdaptable)`, iOS 27 `defaultTabBarPlacement`, `scrollEdgeEffectStyle` (iOS 26) | Metal via `metal2vulkan`/lavapipe — primary risk area for blur/material effects |
| Lists | `List` + `ScrollViewReader`, `@Query` SwiftData, lazy image cells | high-volume scroll perf is a headline metric |
| Networking | `URLSession` + `URLSessionWebSocketTask` streaming (`StreamWatcher`), `AsyncImage`/Nuke | needs outbound HTTPS + WSS to a Mastodon instance |
| Video | `AVKit`/`AVPlayer` (`MediaUIAttachmentVideoView`) | hardware-decode paths absent; software decode path must be verified |
| Web | `WKWebView`/`SFSafariViewController` (`SafariRouter`), `AuthenticationServices` OAuth web sheet | WebKit is listed as verified in the baseline; OAuth sheet is a write-path dependency |
| Persistence | SwiftData (27 files), Keychain (`KeychainSwift`), `@AppStorage` | SwiftData stack + Keychain are baseline-verified; App-Group container is not |
| Haptics/audio | `CoreHaptics`, `AVAudioSession(.ambient)` | no haptic hardware; audio session may fail silently |
| Notifications | `UNUserNotificationCenter`, APNs registration | no APNs entitlements on Linux ⇒ push is a documented boundary |
| Widgets / Intents | `WidgetKit` (14), `AppIntents` (17) | Home Screen / App Intents are baseline-flagged boundaries |
| Apple Intelligence | `FoundationModels` | unavailable without Apple silicon + entitlement |
| Accessibility | `accessibilityLabel`/`Identifier` at 64 sites; `.accessibility*` in 30+ files | `ui-test-actions` AX tree is the measurement instrument |

---

## 6. Summary verdict of the static analysis

* **Buildable in principle**: yes — clean, script-free, 5-target Xcode project with an ordinary SwiftPM graph.
* **Faithful build needs**: the platform's Xcode-project engine (Swift Build via `x86sim`), *not* a hand-written
  `xtool.yml`, because of synchronised folder membership, Icon Composer assets and two binary xcframework SDKs.
* **Nothing is blocked by an unsupported build system.**
* **Blocking prerequisite for any empirical phase**: see `CHECKPOINT.md` — the repository secrets that unlock the
  pinned `xtool`/`x86sim` images and the encrypted Xcode 27.2 SDK store are not provisioned.
