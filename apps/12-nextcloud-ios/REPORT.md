# Nextcloud for iOS — Independent Qualification Report

**Agent 12** · branch `agent-12-nextcloud-ios` · application **Nextcloud for iOS** (`nextcloud/ios`)

| Field | Value |
|---|---|
| Pinned revision | `3171ade58735a5e376f155e5bdc874d65bc27ea1` (master, 2026-12-06) |
| License / access | GPL-3.0-or-later (`LICENSE.txt`) with App Store exception (`COPYING.iOS`); public repository |
| Platform baseline | Campaign baseline xtool `4af76c88…` / x86sim `0b82626e…`; final runs used the coordinator’s fix builds up to xtool `138ac0b76c…` / x86sim `1fd47bcf52…` · Xcode 27.2 / 27B52 · iOS 27.2 (24B8117) · Swift 6.4.3 |
| Build host | GitHub-hosted `ubuntu-24.04`, 4 vCPU / 16 GB, via authorized `ios-linux/ios-linux-qualification` runner |
| Execution date | 2026-12-07 |

## Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | **PASSED** | **BUILD SUCCEEDED** for Debug simulator, Release simulator, and ARM64 iPhoneOS archive: 392 MB Debug `.app`, 103 MB unsigned `.ipa`, and a full `.xcarchive` with `Nextcloud.app.dSYM` + all extension dSYMs. **Debug rebuild also passes on the latest pin** (xtool `280c93a8c`, x86sim `0c490fe53`, actool default `UIColor` extensions): run 48017683464. `#30/#47/#49/#51/#54/#56/#59/#73/#76` are verified fixed. Unit tests remain blocked by the missing XCTRunner (`#46`). |
| **Runtime** | **PARTIAL — 4/8 attempted UI journeys pass** | On run 48017683464 the app launched in front and **passed**: authenticated login (`All files`), remote folder browse (`QA-Qualification`, 3 files), text QuickLook preview, and File Provider/Files-app browse. **Failed**: PDF viewer close control (no Done/Close/Back; UI-specific), then image preview/create-folder/offline cascaded from the stuck PDF viewer. 4 features were explicitly skipped. 1x/2x screenshots and process metrics collected. |
| **Feature** | **PARTIAL RUNTIME VERIFICATION** | Authentication, remote browsing, text preview and File Provider are now runtime-verified. PDF/image preview, upload, offline and background transfers remain unverified or harness-blocked. |
| **Overall** | **BUILD QUALIFIED; RUNTIME PARTIAL** | App builds, installs, launches and performs core authenticated file browsing; the remaining UITA steps are UI-selector/flow gaps, not app crashes. |

This is a **platform/toolchain qualification**, not an application defect. The build now
succeeds on the last stable pin; the newest pin regression and the UITA harness bug are recorded
separately.

---

## 1. Scope and method

The assignment covers file management, the File Provider extensions, document pickers, uploads
and downloads, background transfers, synchronization, authentication, offline storage and media
previews. Because the app is an Xcode project with eight extensions, the method was:

1. Pin the exact upstream commit and verify license/access.
2. Parse the real `Nextcloud.xcodeproj` (target membership, resources, build settings, entitlements,
   SwiftPM pins) without modifying it.
3. Map each focus area to concrete source and configuration.
4. Express the main target in the pinned **external `xtool.yml` v2 host** format, staging only
   public, pinned third-party inputs.
5. Execute the build on the authorized central runner, iterate on harness-level configuration
   only, and record the exact failure at each stage.
6. If a simulator `.app` had been produced, run x86sim 1x/2x and UITA against an isolated
   Nextcloud server. That path is prepared (`run-runtime.sh`, `uitest_nextcloud.py`) but was not
   reachable.

No application source, project setting, dependency, `xtool`, `x86sim`, `metal2vulkan`,
`ui-test-actions` or Apple SDK/runtime file was modified.

### Artifacts

| Artifact | Location |
|---|---|
| Static audit (machine-readable) | [`audit.json`](./audit.json) |
| Static audit (summary) | [`AUDIT-SUMMARY.md`](./AUDIT-SUMMARY.md) |
| Feature inventory | [`INVENTORY.md`](./INVENTORY.md) |
| Build-system analysis | [`BUILD-AUDIT.md`](./BUILD-AUDIT.md) |
| Generated Release manifest | [`xtool.yml`](./xtool.yml) |
| Phase B sanitized logs (native + probe) | [`evidence/phase-b-native/`](./evidence/phase-b-native/) |
| Phase B sanitized logs (xtool fallback) | [`evidence/phase-b/`](./evidence/phase-b/) |
| Public Phase A run | https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47728165244 |
| **Successful build run** (Debug/Release/IPA/dSYM) | https://github.com/ios-linux/ios-linux-qualification/actions/runs/47843177374 |
| Runtime attempt (app installed/launched; UITA harness bug) | https://github.com/ios-linux/ios-linux-qualification/actions/runs/47843177374 |
| **Latest runtime run (4 UI steps pass)** | https://github.com/ios-linux/ios-linux-qualification/actions/runs/48017683464 |
| Earlier new-pin custom-colour symbol gap (#76) | https://github.com/ios-linux/ios-linux-qualification/actions/runs/47927880207 |
| Isolated `x86sim tool ibtool` probe (#30 v3) | https://github.com/ios-linux/ios-linux-qualification/actions/runs/47758210897 |
| Final Phase B run (xtool fallback) | https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732591252 |
| Evidence artifact | `campaign-12-nextcloud-ios-evidence` (7-day retention) |

---

## 2. Phase A — source and feature inspection (complete)

### 2.1 Project shape

- **12 native targets:** 1 app, 8 app extensions, 3 test bundles.
- **Main app:** 455 Swift files, 4 Objective-C files, 1 shared `.intentdefinition`, 49 localized
  intent-string references, 208 resource entries.
- **Extensions:** File Provider (33 sources), File Provider UI (34), Share (101), Notification
  Service (54), Widget (118), Widget intent handler (105), Action Assistant (10), Background
  Upload (36, **ExtensionKit**).
- **Dependencies:** 36 SwiftPM pins — 23 source-built (NextcloudKit, Realm/Realm Core, GRDB,
  Alamofire, …), 13 binary distributions (Firebase/Google, OpenSSL, VLCKit).
- **No** CocoaPods, Carthage, Tuist, Bazel or shell build phases. All dependencies are in
  `Package.resolved`.
- **Mixed-language:** `SWIFT_INSTALL_OBJC_HEADER=YES`; four `.m` files import the generated
  Swift header through `iOSClient/NCBridgeSwift.h`.
- **Code generation:** one `.intentdefinition` shared by app/Widget/Widget-intent targets.
- **Resources not natively supported by the pinned external tool:** 25 `.xib`, 107
  `.stringsdict`, one Icon Composer `AppIcon.icon`, plus 158 `.lproj` directories.
- **Required app input not in the repository:** `GoogleService-Info.plist` (upstream CI downloads
  Firebase's public mock; this harness does the same).

### 2.2 Focus-area implementation summary

| Focus area | Source status | Key implementation |
|---|---|---|
| File management | Complete | WebDAV via NextcloudKit (`readFileOrFolderAsync`, create/delete/move), Realm-backed tree, list/grid/search/sort, context menus (`NCContextMenuActions`) |
| File Provider | Complete | `NSFileProviderExtension` + enumerator/item/actions/thumbnail/domain; `com.apple.fileprovider-nonui`; multiple domains, enumeration, folder picking; separate `com.apple.fileprovider-actionsui` UI extension; app-group/keychain shared storage |
| Document pickers | Complete | `UIDocumentPickerViewController(forOpeningContentTypes: [.data])`, `UIDocumentInteractionController`, share sheet, `LSSupportsOpeningDocumentsInPlace`, `UIFileSharingEnabled` |
| Uploads / downloads | Complete | Foreground chunked upload, background URLSession upload/download (`NKBackground`), WWAN/extension sessions, transfer UI |
| Background transfers | Complete | `handleEventsForBackgroundURLSession`, `BGAppRefreshTask`/`BGProcessingTask` (`com.nextcloud.refreshTask`, `com.nextcloud.processingTask`), background auto-upload, ExtensionKit Photos background upload |
| Synchronization | Complete | Timer-driven metadata pipeline, PROPFIND reconciliation, auto-upload since-date/diff, chunk state, Live Photo pairs, conflict handling |
| Authentication | Complete | Login Flow v2 via NextcloudKitUI/`ASWebAuthenticationSession`; app-password exchange; MDM managed config; client certificate (PKCS#12/OpenSSL); Keychain; passcode/Face ID |
| Offline storage | Complete | `offline == true` Realm directories + local files, provider storage, offline detection, context-menu toggle |
| Media previews | Complete | QuickLook, PDFKit, image/zoom, AVPlayer + MobileVLCKit fallback, rich documents/direct editing, thumbnails |

The full mapping with file paths is in [`INVENTORY.md`](./INVENTORY.md).

---

## 3. Phase B — build qualification (executed, blocked)

### 3.1 What was attempted

Two build routes were executed on the centralized Ubuntu 24.04 runner:

**Route A — native `xcodebuild` on Apple's open-source Swift Build** (`x86sim dev setup swiftbuild`, ~60 seconds). This understands the real project graph: targets, embedded extensions, SwiftPM packages, Info.plist processing, intentbuilder, ibtool and actool. The command was:

```bash
xcodebuild -project Nextcloud.xcodeproj -scheme Nextcloud -configuration Debug \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$WORK_DIR/dd-debug" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" SDKROOT=iphonesimulator \
  ENABLE_DEBUG_DYLIB=NO build
```

`SDKROOT` is passed explicitly because this project (unlike some Xcode projects) does not set `SDKROOT = iphoneos` at project/target level; without it the Linux `xcodebuild` resolved product types for platform `linux`. `ENABLE_DEBUG_DYLIB=NO` is the explicitly labelled workaround for `ios-linux/xtool#18`.

**Route B — pinned `xtool.yml` v2 original host**, kept as the diagnostic fallback and to preserve the `OriginalHostCompiler` evidence in `ios-linux/xtool#20`.

### 3.2 Empirical failure chain

| Run | Route / change | First failure |
|---|---|---|
| [47727533430](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727533430) | xtool, first attempt | harness bug: mock Firebase plist parsed as JSON |
| [47728166043](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728166043) | xtool, plist fixed | `'NCEndToEndEncryption.h' file not found` (no Clang include paths) |
| [47728847580](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728847580) | xtool, header-map paths | `'OpenSSL/OpenSSL.h' file not found` (binary package absent) |
| [47729695575](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729695575) | xtool, OpenSSL declared | still missing; `swiftc -F` not forwarded to the Clang importer |
| [47732591252](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732591252) | xtool, `-Xcc -F` added | **`no such module 'NextcloudKit'`** after a 5-minute whole-module compile |
| 47735960273 | native `xcodebuild` + Swift Build | `CompileXIB …/TLPhotosPickerViewController.xib: error: <barButtonItem> isn't a view SweetPad's ibtool compiles yet` |
| 47742681260 | native, after x86sim PR #51 (`69199475a`) | `…/x86sim-ibtool-strip-…xib: error: the connection destination sqJ-Z7-zxj isn't in this nib` (original `<barButtonItem>` error gone; connection remap wrong) |
| 47749471779 | native, after x86sim PR #53 (`91c1ef3ab`) | PR #53 regression: original `<barButtonItem>` error, no strip retry |
| 47751574716 | isolated `x86sim tool ibtool --compile` probe | confirmed PR #53 regression outside `xcodebuild` |
| 47758210897 | isolated probe, x86sim PR #56 (`595fa3a5f`) | **#30 fixed: `injected 3 <barButtonItem> and 1 <navigationItem>`, nib written, exit 0** |
| 47758779885 | native, x86sim PR #56 | xib passes; `'openssl/provider.h' file not found (in target 'Share')` |
| 47771014486 | native, x86sim PR #61 (`45d3996ea`) | #47 fixed; all Swift/targets compile; ExtensionKit `exutil` missing |
| 47803209359 | native, x86sim PR #63 (`585058e79`) | #49 fixed: all extensions link (incl. ExtensionKit); app xib `NCViewerPDFSearchCell.xib` fails (`#51`) |
| 47813153061 | native, x86sim PR #64 (`36751f4945`) | #51 fixed; all xibs compile; `NCShare.storyboard` fails on `<switch>` (`#54`) |
| 47821283528 | native, x86sim PR #66 (`1fd47bcf52`) | `#54` switch fixed; retry fails on `<listContentConfiguration>` (`#56`) |
| **47830749612** | native, x86sim PR #68 (`506cdeb8a2`) | **#56 fixed; all storyboards compile; Crashlytics `upload-symbols` Exec format error (`#59`)** |

The native route got substantially further: `xcodebuild` resolved the 124-target dependency
graph, downloaded and compiled the SwiftPM packages (including Realm/Realm Core C++ and GRDB),
and reached the resource compilation phase. It failed while compiling a xib inside the pinned
`TLPhotoPicker 2.2.1` dependency, before linking the app or any extension.

Exact diagnostic (sanitized):

```
CompileXIB .../SourcePackages/checkouts/TLPhotoPicker/TLPhotoPicker/Classes/TLPhotosPickerViewController.xib
  (in target 'TLPhotoPicker_TLPhotoPicker' from project 'TLPhotoPicker')
warning: ibtool: <placeholder> has unsupported subelement(s) ['connections'] ...
/* com.apple.ibtool.errors */
.../TLPhotosPickerViewController.xib: error: <barButtonItem> isn't a view SweetPad's ibtool compiles yet
** BUILD FAILED **
```

Result: **no Debug simulator `.app`**, therefore Release simulator, device `.ipa`/`.dSYM`, unit
tests and all runtime phases were not attempted. The two routes now fail for independent
reasons; both are recorded rather than collapsed.

### 3.3 Why both routes are blocked

**Route A (native `xcodebuild`)** has been progressively unblocked by the x86sim/xtool
coordinators; none of the remaining failures are application defects:

1. `TLPhotosPickerViewController.xib` top-level `<barButtonItem>` — fixed in x86sim `595fa3a5f`
   (issue `#30`, verified by an isolated probe and the app build).
2. `Share` OpenSSL headers — fixed in x86sim `45d3996ea` (`#47`, case-insensitive framework alias).
3. ExtensionKit `exutil` — fixed in x86sim `585058e79` (`#49`; every extension now links).
4. `NCViewerPDFSearchCell.xib` system color/label constraints — fixed in x86sim `36751f4945`
   (`#51`).
5. `NCShare.storyboard` top-level `<switch>` — fixed in x86sim `1fd47bcf52` (`#54`).

The current failure is the same storyboard's `tableViewCell` with
`<listContentConfiguration>`, which sweetpad's compiler does not support. Filed as
`ios-linux/xtool#56`. All Swift sources, all SwiftPM packages, all eight extensions, all 25 xibs
and all other storyboards compile.

**Route B (pinned `xtool.yml` v2 host)** is blocked by the host compiler and dependency
producer. It can compile an original Swift/Objective-C host, but it cannot express this
project's build semantics:

1. **B1 — generated Swift header / Objective-C header map.** Four `.m` files (including the
   E2EE implementation) import `NCBridgeSwift.h`, which imports the generated
   `Nextcloud-Swift.h`. `OriginalHostCompiler` compiles Objective-C without project include
   paths and never emits the generated header (`OriginalHostCompiler.swift:156-185, 273-302`).
   Even after all Swift modules are staged, the Objective-C pass cannot succeed.
2. **B2 — `.intentdefinition` generation.** No Linux `intentbuilderc`; the app references
   generated intent types.
3. **B3 — extension graph.** Eight app extensions must be embedded; the v2 host assembler builds
   one `.app` and ignores `schema.extensions`. `BackgroundUploadExtension` is ExtensionKit, which
   the pinned xtool explicitly does not support (`Appex.md:81`).
4. **B4 — resource compilers.** No `.xib`, no `.stringsdict`, no Icon Composer `.icon`.
5. **B5 — source-built SwiftPM graph.** 23 packages (NextcloudKit, Realm/Realm Core, GRDB,
   Alamofire, …) have no v2 producer; the final run empirically stops at `NextcloudKit`.
6. **B6 — test bundles.** No `.xctest`/`.xctestrun` product from the external host path, so the
   36-file Swift Testing target and the XCUITest target cannot run.

Details and file-level evidence: [`BUILD-AUDIT.md`](./BUILD-AUDIT.md).

### 3.4 Build result by required artifact (run 47843177374)

| Required artifact | Result |
|---|---|
| Debug Simulator `.app` | **PASSED** — `BUILD SUCCEEDED`, 392 MB app with all 8 embedded extensions |
| Release Simulator `.app` | **PASSED** — `BUILD SUCCEEDED`, `Nextcloud-release.app` |
| ARM64 iPhoneOS Release `.ipa` / `.dSYM` | **PASSED** — `Nextcloud-unsigned.ipa` (107 MB), `Nextcloud.xcarchive` with `Nextcloud.app.dSYM` and extension dSYMs |
| Unit tests | **FAILED / blocked** — `build-for-testing` cannot copy `XCTRunner.app`: the slim SDK lacks `Developer/Library/Xcode/Agents/XCTRunner.app` (`ios-linux/xtool#46`) |

The successful run used xtool `138ac0b76` / x86sim `d61442063`. The newest pin
(`01c30fb46`/`ab4f73675`) introduced an independent `actool --print-asset-tag-combinations`
gap (`ios-linux/xtool#76`) and cannot rebuild the same app yet.

---

## 4. Phases C–E — runtime, UITA, performance (partial)

Latest full runtime run: **48017683464** on xtool `280c93a8c` / x86sim `0c490fe53`.

What **passed**:

- x86sim created and booted `nc-qual` (iPhone 17 Pro, iOS 27.2, 402×874)
- isolated `nextcloud:30-apache` server started on `127.0.0.1:8080`
- `Nextcloud.app` installed, ad-hoc signed with its app-group entitlements, launched in front
- **authenticated login** via the Debug app-password path (`landed: All files`)
- **remote folder browse** (`QA-Qualification`, three seeded files)
- **text QuickLook preview** (`hello.txt`, closed via nav Back)
- **File Provider / Files app browse** (Nextcloud location opened)
- 1x and 2x screenshots (`402×874`, `804×1748`); 2x process state: 979 MB / 7% CPU

What **failed** (UI-flow, not app crashes):

- PDF preview: the PDF viewer exposes no `Done`/`Close`/`Back` accessibility label; the journey
  timed out looking for a close control. The subsequent image preview, create-folder and offline
  steps cascaded from the still-open viewer.
- Upload via document picker and system-suspension forensics were explicitly skipped.
- Unit tests: `build-for-testing` cannot copy `XCTRunner.app` (slim SDK gap, `#46`); no test run.
- 10-second video recording failed because `ffmpeg` is absent on the runner; screenshots and
  process metrics were still collected.

The harness for these phases is committed and ready:

- `run-runtime.sh` — boots the pinned runtime, starts an isolated
  `nextcloud:30-apache@sha256:4ba4dff…` container on `127.0.0.1:8080` with `admin/admin`,
  configures English/anti-bruteforce, seeds fixtures, runs UITA, collects 2x evidence, cleans up.
- `uitest_nextcloud.py` — debug app-password login, remote folder browse, create folder,
  document-picker upload, text/PDF/image/video previews, offline download + server-stop +
  relaunch + preview, Files-app File Provider browse, transfers screen; explicit skips for
  interactive Login Flow v2, client-certificate auth and system-suspension forensics.
- Dispatch once a build succeeds:

```bash
gh workflow run campaign-14app-runner.yml \
  -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-12-nextcloud-ios \
  -f app_slug=12-nextcloud-ios \
  -f script_relpath=apps/12-nextcloud-ios/run-qualification.sh \
  -f phase=all -f mode=both \
  -f provision_x86sim=true -f fetch_ios_runtime=true -f extract_macos_sdk=false
```

### Runtime risk register (unverified hypotheses, not findings)

| Area | Expected x86sim risk | Reason |
|---|---|---|
| File Provider extension | **Verified basic** | Files-app location opened and browsed to the seeded folder |
| Background URLSession / BGTaskScheduler | Medium–high | Suspension/scheduling is controlled by the simulator host; only observable through transfer state and logs |
| ExtensionKit Photos background upload | **High / expected unsupported** | ExtensionKit target; pinned xtool cannot even build it |
| Widgets / Action Assistant / Notification Service | High | Embedded extensions cannot be built; system extension hosting unverified |
| Login Flow v2 / client certificate | Medium | Requires interactive Safari session and a TLS server; automated path uses app passwords |
| VLCKit media | Medium | Large binary framework, video decode under Metal-over-Vulkan |
| Realm / GRDB database | Medium | Realm 20 source build and simulator file locking are untested |
| Core file management, previews, offline | **Partial** | Browsing + text preview pass; PDF/image/offline flows blocked by viewer controls |

---

## 5. Platform findings and issue filing

### Findings

- The **external host build path is insufficient for real-world Xcode apps with mixed
  Swift/Objective-C code, code generation, and app extensions.** This is broader than Nextcloud:
  any app with a Swift-generated Obj-C header or an `.intentdefinition` hits the same wall.
- The v2 manifest can declare prebuilt xcframeworks, but **`swiftc -F` is not forwarded to the
  Clang importer building the bridging PCH**; callers must add `-Xcc -F`. This is a candidate
  `xtool` usability defect, but no minimal independent repro has been run yet.
- The v2 host compiler's Objective-C pass has **no header-search configuration at all**
  (`-I`/`-F` only from staged frameworks), so a multi-directory Objective-C layout cannot
  compile. This is also a candidate `xtool` defect/feature gap.
- `x86sim` and UITA could not be assessed for Nextcloud-specific features because no bundle
  existed; no claim is made about File Provider, widgets, background transfers or previews on
  the simulator.

### Issues filed

- **[ios-linux/xtool#20](https://github.com/ios-linux/xtool/issues/20)** — v2 original-host build:
  the Objective-C pass has no header search, and the bridging PCH misses prebuilt framework
  search paths (Nextcloud for iOS). Includes the exact dispatch command, observed errors,
  source-line evidence, and proposed fixes.
- **[ios-linux/xtool#30](https://github.com/ios-linux/xtool/issues/30)** — Swift Build
  `xcodebuild` `ibtool` / `TLPhotoPicker.xib`. **Verified fixed on x86sim `595fa3a5f` (PR #56)**:
  probe and app build both inject 3 `barButtonItem` + 1 `navigationItem`. Earlier PR #51/#53
  verification comments are retained.
- **[ios-linux/xtool#47](https://github.com/ios-linux/xtool/issues/47)** — Swift Build
  `xcodebuild`: binaryTarget OpenSSL headers are not passed to an app-extension's Clang scanner
  (`Share` target: `'openssl/provider.h' file not found`). **Verified fixed on x86sim
  `45d3996ea` (PR #61)** with the harness workaround removed.
- **[ios-linux/xtool#49](https://github.com/ios-linux/xtool/issues/49)** — Swift Build
  `xcodebuild`: missing `exutil` for ExtensionKit `AppExtensionPListGenerator`; **verified fixed
  on x86sim `585058e79` (PR #63)**.
- **[ios-linux/xtool#51](https://github.com/ios-linux/xtool/issues/51)** — x86sim `ibtool` rejected
  `NCViewerPDFSearchCell.xib` (`systemGrayColor` fallback, `<label>` with constraints);
  **verified fixed on x86sim `36751f4945`**.
- **[ios-linux/xtool#54](https://github.com/ios-linux/xtool/issues/54)** — x86sim `ibtool`
  `NCShare.storyboard` unsupported scene object `<switch>`; **verified fixed on x86sim
  `1fd47bcf52`**.
- **[ios-linux/xtool#56](https://github.com/ios-linux/xtool/issues/56)** — x86sim `ibtool`
  `NCShare.storyboard` `<listContentConfiguration>`; **verified fixed on x86sim `506cdeb8a2`**.
- **[ios-linux/xtool#59](https://github.com/ios-linux/xtool/issues/59)** — Crashlytics dSYM Upload
  run-script executed macOS `upload-symbols` → `Exec format error`; **verified fixed on x86sim
  `d61442063` (PR #70)**, full Debug/Release/IPA build succeeded.
- **[ios-linux/xtool#68](https://github.com/ios-linux/xtool/issues/68)** — `actool
  --print-asset-tag-combinations` regression; fixed by the newest pin.
- **[ios-linux/xtool#73](https://github.com/ios-linux/xtool/issues/73)** — `static let repeat`
  keyword escaping; fixed by actool `70171ac75`.
- **[ios-linux/xtool#76](https://github.com/ios-linux/xtool/issues/76)** — actool
  `--generate-swift-asset-symbol-extensions` omits custom `UIColor.systemBackgroundInverted`.
- **`ios-linux/xtool#46`** — slim SDK lacks `Developer/Library/Xcode/Agents/XCTRunner.app`, so
  `build-for-testing` cannot produce unit-test artifacts.

A separate dispatch (47762801014) failed before the script because the central runner's
`campaign-14app-runner.yml` temporarily pinned a non-existent x86sim ref
(`12880656c8e433a92d9fb322719d4785b02458da`); this is a runner-pin outage, not an app result.
It is recorded in the checkpoint and was not counted as a build stage.

No issue was filed in `p2pKit/fb3cbgcbnf` because none of these is an application defect. No
upstream `xtool-org/xtool` activity was performed.

---

## 6. Credentials and execution policy

- No secrets are required in `p2pKit/fb3cbgcbnf`.
- Phase B–E runs only on `ios-linux/ios-linux-qualification` through
  `campaign-14app-runner.yml`, which decrypts the pinned Xcode store with the org-held age
  identity, installs the slim SDK into disposable private storage, unsets `PACKAGE_AGE_IDENTITY`
  and `GH_TOKEN` before invoking the agent script, then wipes private SDK/tool directories and
  sanitizes the evidence artifact.
- No private app source, Apple SDK binary, signing asset or token is committed or uploaded.

---

## 7. Honest limitations

- **No runtime evidence at all**: launch, UI, File Provider, background transfer, offline and
  preview behavior are unverified. The feature verdict is a source-inspection verdict only.
- **No performance or stability metrics**: 1x/2x startup, memory and interaction timings were not
  collected.
- **No unit-test results**: the external host path cannot produce an `.xctest` bundle.
- The generated `xtool.yml` is a faithful declaration of the main app target's inputs, not a
  working build recipe; it deliberately declares unsupported resources so failures are explicit.
- The isolated server image is pinned by digest at the time of execution
  (`nextcloud:30-apache@sha256:4ba4dff13ce3d461180b3b7984207a88ccdd04e9021933ad27336d7427959432`).

---

## 8. Recommendation

To unblock a future qualification of this app, the platform needs at least one of:

1. An upstream SwiftPM-native layout (or a maintained generated package) that removes the
   Xcode-only codegen and extension embedding, **or**
2. `xtool` v2 support for (a) two-phase mixed-language compilation with `-emit-objc-header` and
   header search paths, (b) `.intentdefinition`, `.xib`, `.stringsdict` and Icon Composer,
   (c) app-extension/ExtensionKit embedding, and (d) SwiftPM source-product staging.

Until then, the honest result is **build blocked**, with runtime and feature verdicts explicitly
withheld rather than inferred.
