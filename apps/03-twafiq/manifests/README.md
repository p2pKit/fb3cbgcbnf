# External xtool manifest (sanitized)

`xtool.yml` is the exact external `xtool` v2 manifest used on the private
qualification branch. It is build configuration only: no application source, no
business logic, no data model, no API endpoints or keys.

What it expresses, taken from the app's own Xcode target and xcconfig:

- product `Twafiq`; the Release bundle identifier and display name are **redacted** here and exist only in the private branch;
- deployment floor 15.0, marketing/build versions 1.0/1;
- the two original Swift host sources (`iOSApp.swift`, `ContentView.swift`);
- the original `Info.plist` overrides (redacted display name, localization,
  scene manifest, orientations, device family, frame-duration flag);
- the original asset catalog and `AppIcon`, plus `PrivacyInfo.xcprivacy`;
- the original Kotlin module `:shared` linked as a **static** `Shared.framework`
  through the app's own Gradle wrapper, with a debug-simulator/release-simulator/
  device-arm64 task expansion by the pinned xtool;
- the Compose resources aggregate path.

The manifest does not change any app build file: it is copied to the repository
root only inside the disposable CI checkout. See `../PREREQUISITES.md` for the
exact credential prerequisite and `../FEATURE-INVENTORY.md` for the project map.
