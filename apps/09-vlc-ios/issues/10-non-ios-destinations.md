# [xtool] Only iOS destinations exist: tvOS/watchOS/visionOS targets cannot be built, and prebuilt xcframework slice selection hardcodes iOS

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P2 (multi-platform apps are common; VLC ships tvOS, watchOS and visionOS targets)
**Blocking scope:** build (non-iOS targets)
**Status:** CONFIRMED capability gap (source-verified)

---

## Summary

`AppleBuildDestination` knows two platforms, `iPhoneSimulator` and `iPhoneOS`. A triplet like
`arm64-apple-tvos-simulator` cannot resolve an SDK, a Kotlin/Native target or a Mach-O platform
tag. Independently, the prebuilt-xcframework slice resolver only matches
`SupportedPlatform == "ios"`, so even a hand-written destination cannot consume a tvOS slice.

## Evidence (pinned revision)

1. `Sources/PackLib/AppleBuildDestination.swift:7-10` — the platform enum is closed:

   ```swift
   public enum Platform: String, Sendable, Codable, Equatable {
       case iosSimulator = "iPhoneSimulator"
       case iosDevice = "iPhoneOS"
   ```

   `sdkDirPlatform`, `toolchainPlatformDir`, `machOPlatform` and `clangRuntimeSuffix`
   (`:12-30`) only enumerate those two; `KDK`/`AppleTVSimulator`/`WatchSimulator`/`XROS*` are
   not modelled.

2. `Sources/KMPBuildSupport/XCFrameworkSlice.swift:35-38` — slice matching is hardcoded to iOS:

   ```swift
   let matches = manifest.libraries.filter {
       $0.supportedPlatform == "ios" && $0.supportedPlatformVariant == variant
           && $0.supportedArchitectures.contains(destination.architecture)
   }
   ```

   So a tvOS/watchOS/visionOS slice of VLCKit can never be selected, even though the artifact
   ships them (probe: `VLCKit.xcframework` contains `tvos-arm64`, `tvos-arm64_x86_64-simulator`,
   `watchos-arm64_arm64_32`, `xros-arm64`, `xros-arm64-simulator`).

3. `Sources/PackLib/NativeResourceCompiler.swift:70-76` — `actool` is invoked with a fixed
   `--target-device iphone --target-device ipad`, which is wrong for Apple TV/Watch/Vision
   asset catalogs; `toolchainPlatformDir` (`iphonesimulator`/`iphoneos`) feeds
   `--platform`.

4. The SDK installer only installs the iOS SDKs in the campaign baseline
   (`xtool sdk install --slim` printed `iPhoneOS27.2.sdk`, `iPhoneSimulator27.2.sdk`), which is
   a separate, expected limitation of the slim install — but there is no code path to *use*
   another platform even if its SDK were present.

What VLC for iOS declares: `VLC-tvOS` (+ `TopShelf`), `VLC-watchOS`, `VLC-visionOS`, and
`SUPPORTED_PLATFORMS` = `iphoneos iphonesimulator` for the pods; the project itself has
per-platform configs for tvOS 15, watchOS 8 and visionOS 1.

## Proposed solution

1. Generalise `AppleBuildDestination.Platform` to
   `{ ios, tvos, watchos, visionos } × { device, simulator }` with the corresponding SDK
   platform dirs, Mach-O platform values and clang runtime suffixes.
2. Parameterise `XCFrameworkSlice.resolve` with the destination's
   `(supportedPlatform, supportedPlatformVariant)` instead of the literal `"ios"`.
3. Parameterise `actool --target-device`/`--platform` from the destination
   (`appletv`, `watch`, `vision`) and allow selecting additional SDKs in
   `xtool sdk install`.
4. Keep the honest error when a platform's SDK is not installed: name the missing SDK, do not
   silently fall back to iOS.

## Acceptance criteria

* `xtool dev build --triple arm64-apple-tvos-simulator` resolves the tvOS SDK and produces a
  tvOS `.app` for a probe fixture; same for `arm64-apple-watchos-simulator` and
  `arm64-apple-xros-simulator`.
* A prebuilt xcframework containing `tvos-arm64_x86_64-simulator` resolves that slice (verified
  by the receipt naming `LibraryIdentifier`).
* `actool` invocation for tvOS contains `--target-device appletv` and `--platform appletvsimulator`.
* Asking for a platform whose SDK is absent fails with "tvOS SDK not installed — run
  `xtool sdk install …`", not an iOS fallback.

## Duplicate check

No existing issue at filing time.
