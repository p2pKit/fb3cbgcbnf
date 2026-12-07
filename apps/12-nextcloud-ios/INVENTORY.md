# Nextcloud for iOS — Feature Inventory (source inspection)

**Application:** `nextcloud/ios` · **Revision:** `3171ade58735a5e376f155e5bdc874d65bc27ea1` (master, 2026-12-06)
**License:** GPL-3.0-or-later with the App Store exception in `COPYING.iOS`.
**Purpose of this file:** map every in-scope feature area to the exact source/configuration
that implements it, so runtime failures can be attributed to the platform rather than to an
untested or nonexistent app feature. All paths are relative to the app checkout.

The inventory is derived only from the pinned checkout; no app source or project setting was
changed. Counts are from `audit.json` (`audit_project.py`).

---

## 1. Target graph

| Target | Product type | Sources | Resources | Notes |
|---|---|---:|---:|---|
| `Nextcloud` | application | 509 entries (455 Swift + 4 Obj-C + 1 `.intentdefinition` + 49 localized intent strings) | 208 | Main app; `@main` `AppDelegate` |
| `File Provider Extension` | app-extension | 33 | 2 | `com.apple.fileprovider-nonui` |
| `File Provider Extension UI` | app-extension | 34 | 101 | `com.apple.fileprovider-actionsui` |
| `Share` | app-extension | 101 | 101 | `com.apple.share-services` |
| `Notification Service Extension` | app-extension | 54 | 2 | `com.apple.usernotifications.service` |
| `Widget` | app-extension | 118 | 100 | `com.apple.widgetkit-extension` |
| `WidgetDashboardIntentHandler` | app-extension | 105 | 1 | Widget intents |
| `Action Assistant` | app-extension | 10 | 2 | `com.apple.ui-services` + storyboard |
| `BackgroundUploadExtension` | ExtensionKit extension | 36 | 0 | `com.apple.photos.background-upload` |
| `NextcloudUnitTests` | unit-test bundle | 36 | 0 | Swift Testing, `@testable import Nextcloud` |
| `NextcloudUITests` | UI-test bundle | 14 | 0 | XCUITest, needs `localhost:8080` |
| `NextcloudIntegrationTests` | unit-test bundle | 1 | 0 | Excluded from build upstream |

The main app embeds all extension bundles through ten `PBXTargetDependency` edges and
`PBXCopyFilesBuildPhase` (Embed Frameworks) phases. There are **no** `PBXShellScriptBuildPhase`
entries, so there is no opaque build script to reproduce.

---

## 2. File management

| Capability | Implementation | Evidence |
|---|---|---|
| Folder browsing (list/grid, sort, search) | `NCCollectionViewCommon` family | `iOSClient/Main/Collection Common/NCCollectionViewCommon*.swift` |
| Create folder / rename / delete / move / copy | Context menus and WebDAV service calls | `iOSClient/Menu/NCContextMenuActions.swift`; `iOSClient/Networking/NCNetworking+WebDAV.swift` (`createFolder`, `delete`, `move`, `rename`) |
| Favorites, recents, shares, group folders, trash, albums | Dedicated collection controllers | `iOSClient/Favorites`, `Recent`, `Shares`, `Groupfolders`, `Trash`, `Albums` |
| Local metadata, etags, sync state | Realm models + database helpers | `iOSClient/Data/NCManageDatabase+*.swift` (40 `Object` subclasses), `Brand/Database.swift` (`databaseSchemaVersion = 425`) |
| Server capabilities and quotas | `NKCapabilities` + `NCService` | `iOSClient/Networking/NCService.swift`, `NCNetworking+WebDAV.swift` |

WebDAV calls are made through NextcloudKit: `readFileOrFolderAsync` (PROPFIND depth 0/1),
`createFolderAsync`, `moveAsync`, `deleteAsync`, `uploadAsync`, `downloadAsync`. The app keeps
the visible tree in Realm and reconciles it with PROPFIND responses.

**Runtime checks planned:** browse a seeded folder, create/rename/delete a folder, verify each
change through an independent WebDAV request.

---

## 3. File Provider extension (iOS Files integration)

| Capability | Implementation | Evidence |
|---|---|---|
| Non-UI provider | `final class FileProviderExtension: NSFileProviderExtension` | `File Provider Extension/FileProviderExtension.swift:12` |
| Enumeration | `FileProviderEnumerator` | `File Provider Extension/FileProviderEnumerator.swift` |
| Item metadata / capabilities | `FileProviderItem` | `File Provider Extension/FileProviderItem.swift` |
| Mutations | create directory, delete, reparent, rename, favorite rank, tags, last-used date | `File Provider Extension/FileProviderExtension+Actions.swift` |
| Thumbnails | QuickLook thumbnail provider | `File Provider Extension/FileProviderExtension+Thumbnail.swift` |
| Domain registration | `NSFileProviderManager.add/remove`, one domain per `userId (host)` | `File Provider Extension/FileProviderDomain.swift` |
| Shared storage with app | App group `group.it.twsweb.Crypto-Cloud`, keychain group | `Brand/File_Provider_Extension.entitlements` |
| System configuration | `NSExtensionPointIdentifier=com.apple.fileprovider-nonui`, multiple domains, enumeration, folder picking, document group | `Brand/File_Provider_Extension.plist` |
| Action UI | `com.apple.fileprovider-actionsui`, `MainInterface.storyboard` | `Brand/File_Provider_Extension_UI.plist` |

Notable guards: the extension refuses enumeration when the Realm schema version differs from
`databaseSchemaVersion`, when no account is configured, when the app passcode is enabled, or
when the user disabled Files integration. Pending uploads are retried when the extension is
invoked. The app registers the domain at account creation and on scene activation
(`iOSClient/Account/NCAccount.swift:58`, `iOSClient/SceneDelegate.swift:175`).

**Runtime checks planned:** open the Files app, confirm the Nextcloud location exists, browse
the seeded folder, and open a file through the File Provider.

---

## 4. Document pickers and open-in

| Capability | Implementation | Evidence |
|---|---|---|
| Import any file into the app | `UIDocumentPickerViewController(forOpeningContentTypes: [.data])` | `iOSClient/Main/NCPickerViewController.swift:296-320` |
| Export / share selected files | `UIActivityViewController` with file URLs | `iOSClient/Main/Create/NCCreate.swift:275-356` |
| Open in another app | `UIDocumentInteractionController` | `iOSClient/Viewer/NCViewerRichdocuments/NCViewerRichdocuments.swift:274`; `NCViewerDirectEditing.swift:636` |
| Share extension input | `com.apple.share-services`, `NCShareEntryController` | `Share/`, `Brand/Share.plist` |
| Files app in-place access | `LSSupportsOpeningDocumentsInPlace=true`, `UIFileSharingEnabled=true` | `Brand/iOSClient.plist` |

**Runtime checks planned:** push a text file into the app's Documents container, upload it via
the document picker, and verify it appears on the server; export a downloaded file through the
share sheet.

---

## 5. Uploads, downloads, background transfers

| Capability | Implementation | Evidence |
|---|---|---|
| Foreground chunked upload | `uploadChunkFile`, chunk size from `NCGlobal.chunkSize` | `iOSClient/Networking/NCNetworking+Upload.swift:74-205` |
| Background upload | `uploadFileInBackground` → `NKBackground.uploadAsync` | `NCNetworking+Upload.swift:213-270` |
| Background download | `downloadFileInBackground` → `NKBackground.downloadAsync` | `NCNetworking+Download.swift:90-135` |
| Background session events | `application(_:handleEventsForBackgroundURLSession:completionHandler:)` | `iOSClient/AppDelegate.swift:156` |
| Session identifiers | download/upload/background/WWAN/extension sessions | `iOSClient/Networking/NCNetworking.swift:49-62` |
| Transfer UI | transfers list, progress, cancel/retry | `iOSClient/Transfers/` |
| BGTaskScheduler | `com.nextcloud.refreshTask`, `com.nextcloud.processingTask` | `Brand/iOSClient.plist`; `iOSClient/AppDelegate.swift:102-118`; `Refresh/AppDelegate+AppRefresh.swift`; `Processor/AppDelegate+AppProcessing.swift` |
| Photos background upload (iOS 27) | ExtensionKit `com.apple.photos.background-upload` | `BackgroundUploadExtension/`, `Brand/BackgroundUploadExtension.plist` |
| Background location trigger | significant-location auto upload | `iOSClient/NCBackgroundLocationUploadManager.swift`; `UIBackgroundModes` includes `location` |

**Runtime checks planned:** upload via the document picker and photo library, observe the
transfer screen, background the app during an upload, and verify completion. The ExtensionKit
target is source-inspected only because the pinned xtool does not support ExtensionKit.

---

## 6. Synchronization

| Capability | Implementation | Evidence |
|---|---|---|
| Metadata pipeline | timer-driven queue: read metadata → decide upload/download/delete → WebDAV | `iOSClient/Networking/NCNetworkingProcess.swift:238-760` |
| Auto upload | asset enumeration, date/since filters, server folder creation, background sync | `iOSClient/Networking/NCAutoUpload.swift` (`initAutoUpload`, `autoUploadBackgroundSync`) |
| Chunked upload state | chunk folder + metadata `chunk` field | `NCNetworking+Upload.swift`; `NCManageDatabase+Chunk.swift` |
| Live Photo | paired image/video transfers | `NCNetworking+LivePhoto.swift` |
| Conflict handling | upload conflict view and rename policy | `iOSClient/Main/Create/NCCreateFormUploadConflict*`; `NCShareUploadNamePlannerTests` |
| Refresh/processing tasks | BGAppRefresh / BGProcessing | `iOSClient/Refresh`, `iOSClient/Processor` |

**Runtime checks planned:** upload a file, restart the app, confirm the Realm/WebDAV state
reconciles without duplicates; seed a second client change and pull-to-refresh.

---

## 7. Authentication

| Capability | Implementation | Evidence |
|---|---|---|
| Login Flow v2 (browser) | NextcloudKitUI `LoginFlowConfiguration`; ASWebAuthenticationSession | `iOSClient/Login/NCAccountSetupModel.swift:27-90` |
| App password exchange (MDM/tests) | `NextcloudKit.getAppPasswordAsync` | `NCAccountSetupModel.swift:140-230` |
| Managed app configuration | server URL / user / password / app password actions | `iOSClient/Login/NCLoginAppConfig.swift` |
| Client certificate auth | PKCS#12 via OpenSSL, `NSURLAuthenticationMethodClientCertificate` | `iOSClient/Networking/NCNetworking.swift:107-130`; `iOSClient/Networking/E2EE/NCEndToEndEncryption.m` |
| Certificate trust UI | user-trusted certificate flow | `iOSClient/Login/NCLoginServerErrorClassifier.swift`, `NCViewCertificateDetails.swift` |
| Credential storage | KeychainAccess service `com.nextcloud.keychain` | `iOSClient/Settings/NCPreferences.swift:22` |
| App lock | passcode + Face ID / Touch ID (`LAContext`) | `iOSClient/Utility/Passcode/` |
| Deep links | `nextcloud://openFiles`, `openOffline`, `openSettings`, `openAutoUpload`, `open-file` | `iOSClient/DeepLink/NCDeepLinkHandler.swift`; `iOSClient/SceneDelegate.swift:472-520` |

The DEBUG test path used by upstream UI tests (`UI_TESTING` + `UI_TESTING_PASSCODE` + three
environment variables) provisions an account through the same app-password path as MDM. The
qualification harness uses it to avoid an interactive Safari login.

**Runtime checks planned:** automated app-password login; wrong-credential error; passcode/Face
ID lock. Login Flow v2 and client-certificate auth are source-inspected only unless a TLS test
server is added.

---

## 8. Offline storage

| Capability | Implementation | Evidence |
|---|---|---|
| Offline folder view | Realm query `offline == true` for directories and local files | `iOSClient/Offline/NCOffline.swift:42-47` |
| Mark available offline | context menu / selection toolbar | `iOSClient/Menu/NCContextMenuActions.swift:221-226`; `NCCollectionViewCommon+SelectTabBarDelegate.swift:167` |
| Local file cache | provider storage paths + `tableLocalFile` | `iOSClient/Data/NCManageDatabase+LocalFile.swift`; `NCUtilityFileSystem` |
| Offline detection | `NKTypeReachability`, `NCNetworking.isOffline` | `iOSClient/Networking/NCNetworking.swift:75-82` |
| Conflict/copy of local edits | local edit tracking and upload | `iOSClient/Networking/NCNetworkingProcess.swift`; `NCManageDatabase+Metadata` |

**Runtime checks planned:** mark a file offline, stop the test server, relaunch the app, and open
the file from the Offline view; restart the server and confirm the state reconciles.

---

## 9. Media previews

| Capability | Implementation | Evidence |
|---|---|---|
| Viewer routing by UTI | `NCViewer` selects the viewer | `iOSClient/Viewer/NCViewer.swift` |
| QuickLook (text, office fallback) | `QLPreviewController` | `iOSClient/Viewer/NCViewerQuickLook/` |
| PDF | PDFKit viewer with search | `iOSClient/Viewer/NCViewerPDF/` |
| Images / zoom | image viewer and cell transitions | `iOSClient/Viewer/NCViewerMedia/`, `iOSClient/Images.xcassets` |
| Video / audio | AVPlayer primary, MobileVLCKit fallback (MKV/unsupported codecs) | `NCViewerMedia/Content/Video/AVPlayer/`; `.../VLC/NCVideoVLCViewController.swift`; `import MobileVLCKit` |
| Rich documents / direct editing | WKWebView-based Collabora / direct editing | `NCViewerRichdocuments/`, `NCViewerDirectEditing/` |
| Thumbnails | Nextcloud preview endpoint, File Provider thumbnails | `NCNetworking+Download.swift`; `FileProviderExtension+Thumbnail.swift` |

**Runtime checks planned:** open seeded text, JPEG, PDF and MP4 files; verify the correct viewer,
screenshot it, and close it. MKV/VLC and rich-document previews require extra server apps or
codecs and are recorded separately.

---

## 10. External requirements observed

- `GoogleService-Info.plist` must exist at the repository root (the project references it; upstream
  CI downloads Firebase's public mock). The qualification harness does the same.
- The upstream UI tests expect a Nextcloud server at `http://localhost:8080` with `admin/admin`
  (`Tests/TestConstants.swift`), which is exactly the isolated container used here.
- `files_downloadlimit` is needed only for the upstream download-limit UI tests; the harness
  enables it when the server image supports it.
- Rich document previews need Collabora/Nextcloud Office; Assistant tests need the Assistant and
  Testing apps. These are outside the core file-management scope and are marked accordingly.
