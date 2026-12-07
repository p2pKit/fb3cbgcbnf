// Kira Manga — QUALIFICATION HARNESS host entry point.
//
// This file is NOT part of the application and is never committed to kira-manga/kira-app.
// It exists because the application's own entry (`iosApp/iosApp/iOSApp.swift`) references
// `AppDelegate`, whose file imports FirebaseCore/FirebaseCrashlytics/FirebaseMessaging
// unconditionally. `xtool.yml` v2 compiles a flat Swift file list and has no SwiftPM field
// (PackSchema.swift:102-133,216-233), so Firebase 12.15.0 cannot be resolved on Ubuntu.
//
// Everything below mirrors the application's real entry sequence exactly, minus Firebase:
//   iOSApp.swift  -> IosKoinKt.bootstrapIosKoin()
//                 -> ReaderNativeBridge.shared.setViewControllerFactory { ReaderHostViewController(session:) }
//                 -> ContentView()  (real, unmodified application file)
//
// Deliberately absent (and reported as harness gaps, never as app failures):
//   * Firebase analytics/Crashlytics/FCM/FIAM and APNs registration (Release-only in the app).
//   * AppDelegate's background-URLSession completion hook, BGTaskScheduler registration and
//     UNUserNotificationCenter delegate (all live in the Firebase-importing delegate file).
//   * `.onOpenURL` activation-link delivery (Debug registers no URL schemes).

import SwiftUI
import ComposeApp

@main
struct KiraQualificationHost: App {
    init() {
        // Bootstraps Koin before any composable mounts (real app entry does the same).
        _ = IosKoinKt.bootstrapIosKoin()

        // Registers the shipping native UIKit reader factory. Without it the reader falls back
        // to the Compose reader (IosReaderFlags.NATIVE_READER_ENABLED default is ON).
        ReaderNativeBridge.shared.setViewControllerFactory { session in
            ReaderHostViewController(session: session)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .ignoresSafeArea(.keyboard)
        }
    }
}
