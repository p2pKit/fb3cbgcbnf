# NetNewsWire — Source & Build Inspection (Phase A)

**Application:** NetNewsWire (iOS client)
**Upstream:** <https://github.com/Ranchero-Software/NetNewsWire>
**Pinned revision:** `70d7fd2ff0be060d0dee5cc2a1caade89ada8827` (`main`, 2026-12-06)
**License:** MIT (`LICENSE`, © 2002–2025 Brent Simmons) — public repository, read access verified with an unauthenticated clone.
**Qualification branch (central repo):** `agent-06-netnewswire`
**Platform baseline:** xtool `4af76c88…`, x86sim `0b82626e…`, metal2vulkan `e6a538c6b`, ui-test-actions `eb4aa111…`, Xcode `27.2 / 27B52`, iOS Simulator Runtime `24B8117`, `ubuntu-24.04`.

No application file was modified. All inspection was read-only; the pinned tree was cloned into the agent's isolated directory.

---

## 1. Repository shape

| Area | Content |
|---|---|
| `NetNewsWire.xcodeproj` | Single Xcode project, `objectVersion = 76` (Xcode 16+ file-system-synchronized groups), 8 native targets, 3 shared schemes |
| `iOS/` | 90 Swift files, UIKit application target, SwiftUI settings/forms, 4 storyboards, asset catalog, entitlements, bridging header |
| `Shared/` | 81 Swift files, cross-platform model/rendering/sync code, article HTML/CSS/JS, keyboard shortcut plists, `.xcstrings`, OPML seed |
| `Modules/` | 18 local SwiftPM packages (20 library products), all consumed by the app target |
| `Themes/` | 10 `.nnwtheme` bundle resources |
| `Widget/`, `iOS/ShareExtension/`, `Mac/SafariExtension/` | App extension targets |
| `Tests/`, `Modules/*/Tests` | XCTest unit tests |
| `buildscripts/` | `gyb` secret-code generator, CI helper scripts, signing material |
| `Mac/` | AppKit macOS client (out of scope for this iOS qualification) |

Counts at the pinned commit: 790 Swift files, 25 C/ObjC files, 4 storyboards, 42 xibs (38 macOS), 3 asset catalogs, 8 entitlements files.

## 2. Xcode targets and schemes

| Target | Product type | Relevant to iOS qualification |
|---|---|---|
| `NetNewsWire-iOS` | application | **yes** — the qualified host |
| `NetNewsWire iOS Share Extension` | app-extension | separate product; not buildable through the v2 host manifest |
| `NetNewsWire iOS Widget Extension` | app-extension | separate product; not buildable through the v2 host manifest |
| `Subscribe to Feed` | app-extension (Safari, macOS) | no |
| `NetNewsWire-iOSTests` | unit-test bundle | needs an XCTest bundle runner |
| `NetNewsWire`, `NetNewsWireTests` | macOS app / tests | no |
| `NetNewsWire Share Extension` | macOS extension | no |

Shared schemes: `NetNewsWire-iOS`, `NetNewsWire`, `NetNewsWire iOS Share Extension`.
The iOS scheme's **pre-action** runs `buildscripts/updateSecrets.sh`, which generates `Modules/Secrets/Sources/Secrets/SecretKey.swift` from `SecretKey.swift.gyb` (six OAuth secrets, empty when env vars are unset). The file is git-ignored; upstream CI runs the same script before `xcodebuild`.

## 3. Application target composition (iOS)

The iOS app uses Xcode **synchronized root groups** (`iOS`, `Shared`) with per-target exception lists. At the pinned commit its membership is:

- **162 Swift sources** + **1 Objective-C source** (`iOS/UIKit Extensions/SFSafariViewController+Extras.m`).
- Excluded from the app target (belong to the Share/Widget extensions): `ShareExtension/ShareViewController.swift`, `ShareFolderPicker*.swift`, `ShareDefaultContainer.swift`, `Shared/Commands/MarkCommandValidationStatus.swift`, `Shared/ExtensionPoints/SendToMarsEditCommand.swift`, `Shared/ExtensionPoints/SendToMicroBlogCommand.swift`, `Shared/SmartFeeds/SmartFeedPasteboardWriter.swift`, `Shared/Timer/AccountRefreshTimer.swift`.
- **Bridging header:** `iOS/NetNewsWire-iOS-Bridging-Header.h` → `SFSafariViewController+Extras.h`.
- **Storyboards:** `Main` (scene + split view), `LaunchScreenPhone`, `LaunchScreenPad`, `Inspector`.
- **Asset catalog:** `iOS/Resources/Assets.xcassets` (`AppIcon`, account logos, color sets, symbol sets).
- **Bundle resources loaded by name at runtime** (force-unwrapped in code, therefore mandatory): `DefaultFeeds.opml`, `GlobalKeyboardShortcuts.plist`, `SidebarKeyboardShortcuts.plist`, `TimelineKeyboardShortcuts.plist`, `DetailKeyboardShortcuts.plist`, `template.html`, `stylesheet.css`, `core.css`, `main.js`, `newsfoot.js`, `ContentRules.json`, and the `.nnwtheme` packages.

`apps/06-netnewswire/sources-ios.txt` is the explicit, reviewed source list for the external manifest.

## 4. SwiftPM module graph

The app target links 16 products directly: `Account`, `ActivityLog`, `ArticleExtractor`, `Articles`, `ArticlesDatabase`, `ErrorLog`, `HTMLMetadata`, `Images`, `RSCore`, `RSDatabase`, `RSParser`, `RSTree`, `RSWeb`, `Secrets`, `SyncDatabase`, plus the external `Zip` package. Transitive products add `CloudKitSync`, `FeedFinder`, `NewsBlur`, `RSCoreObjC`, `RSDatabaseObjC`.

| Package | Product type | Notes |
|---|---|---|
| `RSCore` | dynamic | `RSCoreObjC` is a separate dynamic ObjC product (guarded AppKit files) |
| `RSDatabase` | dynamic | FMDB sources vendored in-tree (`FMDatabase*.m`), links `SQLite3` |
| `RSParser` | dynamic | RSS/Atom/JSON Feed/RSS-in-JSON; external `Tidemark` (SwiftPM URL dependency) |
| `RSWeb` | dynamic | URLSession downloader/cache; `-warnings-as-errors` unsafe flag |
| `Secrets` | dynamic | `SecretKey.swift.gyb`, keychain credential store; `-warnings-as-errors` |
| `Images` | dynamic | favicon/icon cache; `-warnings-as-errors` |
| others | dynamic | `Account` pulls all sync providers; `CloudKitSync` imports CloudKit |

External packages declared **by the Xcode project**: `Zip` (revision `bca30f6d6c7d37cbc4aa8f6b0002e281dcc36195`, used for `.nnwtheme` unzipping), `Sparkle` and `plcrashreporter` (macOS targets only). `RSParser` additionally resolves `brentsimmons/Tidemark >= 1.0.0`.

## 5. Build settings that matter

| Setting | Value | Consequence for qualification |
|---|---|---|
| `IPHONEOS_DEPLOYMENT_TARGET` | `18.0` | external manifest uses 18.0 |
| `SWIFT_VERSION` | `6.2` | manifest uses Swift language mode 6 |
| `SWIFT_TREAT_WARNINGS_AS_ERRORS` | `YES` | manifest adds `-warnings-as-errors`; new Swift 6.4 warnings will fail the build |
| `OTHER_SWIFT_FLAGS` | two upcoming features | manifest mirrors `NonisolatedNonsendingByDefault`, `InferIsolatedConformances` |
| Debug config | `DEBUG`, `SKIP_APP_GROUP_ACCESS` | simulator app-group dialogs are suppressed by the project's own design |
| Release config | `RELEASE`, no `SKIP_APP_GROUP_ACCESS` | external simulator run also sets `SKIP_APP_GROUP_ACCESS` (documented deviation, same as upstream's iOS test plan) |
| Code signing | Automatic, Developer Team `M8L2WTLA8W` | unavailable; external manifest uses ad-hoc simulator signing only |
| Entitlements | App Group, keychain group, CloudKit/iCloud, `aps-environment` | only simulator-safe subset is applied; device build is unsigned |
| iOS extensions | embedded `.appex` products | **not produced** by the external manifest |
| Xcode build phases | two `Delete Unnecessary Frameworks` scripts, one `Verify No Build Settings` script | not needed/expressible; the framework-layout workaround is not applicable on Linux |
| `xcbeautify` / `xcodebuild` | required by upstream scripts | unavailable on Linux |

## 6. What the external manifest can and cannot express

`xtool.yml` v2 (`Option A` original host) supports explicit host sources, asset catalogs via `actool`, storyboards via `x86sim tool ibtool`, Info.plist/entitlements overrides, prebuilt frameworks, resource mappings, dSYM emission, and ad-hoc simulator signing. The authored manifest uses exactly those features:

- `apps/06-netnewswire/xtool.yml` — 163 host sources, 4 storyboards, 1 asset catalog, Info.plist overrides, simulator entitlements, 21 prebuilt frameworks (20 local module products + `Zip`), flat bundle resources.
- `apps/06-netnewswire/xtool-device.yml` — same tree without entitlements/signing, for the unsigned ARM64 Release IPA and dSYM.
- `apps/06-netnewswire/probe/` — qualifier-owned SwiftPM probe that builds the app's 18 local packages as dynamic products (through xtool's supported SwiftPM path) and a `Zip` shim; no app source.
- `apps/06-netnewswire/scripts/build-modules.sh` — wraps each product dylib + `.swiftmodule` in a `.framework` and rewrites install names so the host executable resolves `@rpath/<Name>.framework/<Name>`.

**Not expressible / deliberately omitted:** the Share Extension, Widget Extension, Safari extension, XCTest bundles, and the Xcode synchronized-group build-phase scripts. These are product-scope gaps, not workarounds: a simulator app without its extensions still exercises the host application, but extension behavior is out of scope for this manifest.

## 7. Honest build-path classification

| Path | Status |
|---|---|
| Native Xcode build with existing config (`xcodebuild`) | **Impossible on Ubuntu** — no `xcodebuild`, no Apple toolchain host |
| External `xtool.yml` v2 host manifest (authored here) | **Authored, not executed** — pinned platform credentials are absent |
| Unsupported Xcode build system / extensions | **Blocked** — extensions and XCTest bundles are not produced externally |

## 8. Risks recorded before the first build attempt

1. **Swift 6.4.3 vs project Swift 6.2 + warnings-as-errors** — new diagnostics may fail the build (application/toolchain boundary).
2. **Module framework staging** — SwiftPM emits `.dylib` + `.swiftmodule`; the wrapper/install-name rewrite must be validated with LLVM 20 `llvm-install-name-tool`/`llvm-otool`.
3. **ObjC module maps** — `RSCoreObjC`/`RSDatabaseObjC` use relative umbrella headers; the generated framework module maps must load under the iOS SDK.
4. **`.xcstrings` compilation** — no Xcode `xcstringstool` on Linux; string catalogs are copied uncompiled. English base strings resolve from keys, so the UI remains usable, but localized strings are a fidelity gap.
5. **App Group / Keychain** — ad-hoc simulator entitlements may not create a real group container; the app guards these paths, and `SKIP_APP_GROUP_ACCESS` suppresses extension container startup.
6. **CloudKit** — simulator has no production iCloud account; CloudKit account creation is expected to be unavailable (platform boundary).
7. **Storyboard compilation** — `Main.storyboard` drives `UIWindowScene`; an `ibtool`/scene-class mismatch would crash at launch.
8. **dSYM** — `dsymutil` must be on PATH (installed by `shared/setup/darwin-llvm.sh`).
