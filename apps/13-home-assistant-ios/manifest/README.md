# External build manifest — Home Assistant for Apple Platforms

This directory answers one question for the qualification campaign: **can the
pinned Linux toolchain build `home-assistant/iOS` from an external manifest,
without modifying the application?**

## Answer

**No.** The application is a 19-target Xcode project whose build cannot be
re-expressed as an `xtool.yml` host build. The pinned `xtool 4af76c88` v2 schema
requires explicit `host.sources` and states in
`Sources/XToolSupport/OriginalHostBuildOperation.swift`:

> `xtool.yml (v2): explicit 'host.sources' are required for Linux compilation
> (Xcode project phase discovery is not yet automatic for '<project>')`

and its `host` model describes **one** executable (one `moduleName`, one
`executableName`, one `infoPath`, one entitlements file, one `swiftLanguageMode`)
plus a flat `sources` list. The application has:

| Requirement | Count | Expressible in `xtool.yml` v2 `host`? |
|---|---|---|
| Native targets | 19 (3 app, 8 app-extension, 3 framework, 3 unit-test, 1 UI-test, 1 bundle) | No — single host executable |
| Swift sources in `Sources/` | 2 049 files / 264 359 lines | Only as one flat list, no per-target module boundaries |
| Swift sources in `Tests/` | 1 015 files / 154 455 lines | No test-target model |
| Remote Swift package references | 110 (95 product dependencies, 35 resolved pins) | No package graph in v2 `host` |
| Xcode build phases | 8 (5 `alwaysOutOfDate`) | Script phases are not run by xtool |
| Entitlement files | 7, incl. `aps-environment`, HomeKit, HealthKit, app groups, keychain groups | One `entitlementsPath`, no per-target mapping |
| macOS-only tooling | `Tools/build_tool` (SwiftLint binary artifact `swiftlint-0.54.0-macos`), `/usr/libexec/PlistBuddy` in `activate_special_entitlements.sh` | Not portable |
| Catalyst / macOS targets | `MacBridge`, `Launcher` (`SDKROOT = macosx`) | No macOS host model |
| watchOS targets | `WatchApp`, `Extensions-WatchWidgets` | No watchOS model |

Authoring a manifest that compiled a subset of these files into one binary
would be a **fabricated application**, which the read-only policy forbids and
which could not support a build or feature verdict. It is therefore not shipped.
The honest external-manifest verdict is **not expressible**.

## What is shipped instead

1. **`toolchain-smoke/`** — a 20-line SwiftUI fixture, explicitly *not* Home
   Assistant. The workflow builds it with the pinned `xtool` before touching the
   application, so a toolchain failure is never misattributed to the app.

   ```sh
   cd manifest/toolchain-smoke
   xtool dev build            # produces ToolchainSmoke.app for the simulator
   ```

2. **The project's own build**, driven by the Linux `xcodebuild` that ships with
   the pinned `x86sim` (`x86sim tool xcodebuild`, Apple's Swift Build through the
   pinned `sweetpad`). That route understands `.xcodeproj`, product types,
   extension embedding, watch apps and Swift packages. It is exercised, with
   logs, by `.github/workflows/qualify-13-home-assistant-ios.yml`.

   ```sh
   xcodebuild -project HomeAssistant.xcodeproj -scheme App-Debug \
     -configuration Debug -sdk iphonesimulator \
     -destination 'generic/platform=iOS Simulator' build
   ```

   The workflow first tries the project **as configured** (signing included) and
   records that result, then repeats the compile with the standard CI override
   `CODE_SIGNING_ALLOWED=NO`, clearly labelled. A pass under the override is a
   *compile* verdict, not a claim that the app installs or signs as shipped.
