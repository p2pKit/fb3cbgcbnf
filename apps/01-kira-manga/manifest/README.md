# External manifest — scope and status

Copied into a **job-local checkout** of `kira-manga/kira-app` (branch `qualify/ios-linux-campaign`,
based on `e1b93382d4df46a510fc22105dfad0917c8763d2`). Nothing here is committed to the application
repository; `apply-manifest.sh` proves the tracked tree is unchanged after the copy.

## What is built

The **real application host**: the app's own `iOSApp.swift`, `AppDelegate.swift`, `ContentView.swift`,
the shipping native UIKit reader (18 files), `Info-Debug.plist`, `Assets.xcassets`,
`PrivacyInfo.xcprivacy` and `Settings.bundle` — linked against the real `:composeApp` Compose
framework built by the app's own Gradle project.

No feature is substituted. The only application changes on the qualification branch are:

1. `gradle/libs.versions.toml`: Kotlin `2.4.0` → `2.4.21` (owner-authorized; required by the pinned
   Linux→Apple Kotlin/Native overlay).
2. `iosApp/iosApp/AppDelegate.swift`: Firebase imports and the `MessagingDelegate` conformance are
   guarded with `#if canImport(...)`; the already Release-only (`#if !DEBUG`) Firebase blocks also
   require the modules. Debug behaviour is unchanged (all Firebase call sites were already compiled
   out of Debug); Xcode builds that link `firebase-ios-sdk 12.15.0` keep the conformance through a
   conditional extension.

## Why XcodeGen / SwiftPM / libffi are no longer blockers

- **XcodeGen**: not needed on Linux. This manifest states the host source list, Info.plist and
  resources that `project.yml` would generate; `project.yml` stays authoritative for macOS/Xcode.
  xtool expands the `$(SETTING)` placeholders in the real `Info-Debug.plist`.
- **SwiftPM / Firebase**: the host no longer imports Firebase unless the modules are present. The
  Firebase products remain declared in `project.yml` for Xcode builds; the Linux lane links none.
- **libffi**: the app's `prepare-libffi-source.py` path is macOS-host-only and is not part of this
  lane; the pinned platform overlay supplies the Linux Kotlin/Native host distribution, its
  dependencies and the Apple target sysroot/toolchain.

## Fail-closed pins

`pin.env` pins `KOTLIN_VERSION=2.4.21` and `KONAN_LINUX_APPLE_OVERLAY=available`. Credentials
(`QUALIFICATION_COMPONENT_AGE_IDENTITY`, `IOS_LINUX_GHCR_TOKEN`) are required before anything runs.
