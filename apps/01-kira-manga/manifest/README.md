# External manifest — what it does, what it does not prove

This directory is copied into a **job-local checkout** of `kira-manga/kira-app` at
`e1b93382d4df46a510fc22105dfad0917c8763d2`. Nothing here is committed to the application repository,
and `apply-manifest.sh` proves the application tree is byte-identical after the copy.

## Lanes

| Lane | What is built | Evidence weight |
|---|---|---|
| **A — shipping app** | Not buildable on Ubuntu with existing configuration (`xcodegen` + Firebase 12.15.0 SwiftPM + macOS-only Kotlin/Native libffi preparation). | `BLOCKED` → `REPORT.md` §2 |
| **B — harness** | The **real** `:composeApp` framework (all 16 modules, Compose UI, navigation, Room, Ktor, Coil, native-reader bridge) linked into a **qualification harness host**. | Harness-scoped only. Never described as shipping-app evidence. |

## Exact substitutions in lane B

1. `iosApp/iosApp/iOSApp.swift` (real `@main`) is **not compiled**; the harness entry
   `host/KiraQualificationHost.swift` performs the same three launch actions (Koin bootstrap, native
   reader factory registration, `ContentView()` mount) and additionally nothing else.
2. `iosApp/iosApp/AppDelegate.swift` is **not compiled** (unconditional `import FirebaseCore` etc.).
   Consequently lane B has **no** background-URLSession completion hook, **no** `BGTaskScheduler`
   registration, **no** `UNUserNotificationCenter` delegate, and **no** APNs/FCM. Features F-10, F-24,
   F-25 are therefore `PARTIAL`/`BLOCKED` in lane B and may not be reported as app defects.
3. `iosApp/AppDelegate.swift`'s `#if !DEBUG` Firebase block is Release-only in the app anyway, so lane B
   (Debug) is behaviourally closest to the app's own Debug host for everything that does not need the
   delegate.
4. `Info-Debug.plist`'s `$(SETTING)` placeholders are resolved to the literals `project.yml` declares
   (`host/QualificationInfo.plist`). Keys and Firebase-disabled posture are unchanged.

Everything else — every Kotlin module, `ContentView.swift`, all 18 `NativeReader/*.swift` files,
`Assets.xcassets`, `PrivacyInfo.xcprivacy`, `Settings.bundle` — is the application's own code/resources,
unmodified.

## Fail-closed pins

`pin.env` declares `KONAN_LINUX_APPLE_OVERLAY=unavailable` for Kotlin **2.4.0**. The platform's
Linux→Apple Kotlin/Native overlay covers 2.4.10/2.4.20/2.4.21 only. The workflow stops with an actionable
error instead of substituting a compiler the application does not declare.
