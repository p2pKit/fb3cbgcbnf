# Nextcloud for iOS — Qualification Checkpoint

**Agent:** 12 · **Branch:** `agent-12-nextcloud-ios` · **App:** `nextcloud/ios@3171ade58735a5e376f155e5bdc874d65bc27ea1`

| Phase | State | Evidence |
|---|---|---|
| A — Source & feature inspection | **Complete** | `audit.json`, `AUDIT-SUMMARY.md`, `INVENTORY.md`, `BUILD-AUDIT.md`, generated `xtool.yml`; public audit run [47728165244](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47728165244) |
| B — Build qualification | **Blocked at Crashlytics dSYM Upload script (`upload-symbols` Exec format)** | Native build [47830749612](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47830749612) (x86sim `506cdeb8a2`) compiles every xib/storyboard and links all extensions, then fails in the app's Crashlytics run-script on a macOS Mach-O binary; earlier [47821283528](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47821283528) recorded the listContentConfiguration gap; xtool fallback runs [47728166043](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728166043), [47728847580](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728847580), [47729695575](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729695575), [47732591252](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732591252) |
| C — Install / launch / lifecycle | **Not reached** | Requires a simulator `.app` |
| D — UITA feature testing | **Not reached** | Script and isolated Nextcloud server are ready (`uitest_nextcloud.py`, `run-runtime.sh`) |
| E — 1x/2x performance & stability | **Not reached** | Metrics collection wired into `run-runtime.sh` |

## Current blocker chain (empirical)

1. `debug-simulator` build failed at the bridging-header PCH because the external host had no
   Clang header search paths (`NCEndToEndEncryption.h` not found). The harness now expresses
   Xcode's header-map equivalent.
2. Next failure: `OpenSSL/OpenSSL.h` not found. The harness now stages the exact pinned
   OpenSSL 3.6.5000 xcframework and gives the Clang importer its framework search path.
3. x86sim PR #56 (`595fa3a5f`) **fixes #30**: the isolated probe (47758210897) and the app build
   (47758779885) both log `injected 3 <barButtonItem> and 1 <navigationItem>` and compile the
   `TLPhotosPickerViewController.xib` nib.
4. The same build then fails in the **Share extension** at
   `error: 'openssl/provider.h' file not found (in target 'Share')` — the OpenSSL binaryTarget
   headers are not passed to the extension's Clang scanner, though the app target sees them.
   Filed as `ios-linux/xtool#47`.
4. The independent xtool fallback (47732591252) fails at **`no such module 'NextcloudKit'`**
   (B5) and cannot compile the generated Objective-C header pass (B1) without a platform fix.

## Not yet executed

- Release simulator `.app`
- ARM64 iPhoneOS Release `.ipa` + `.dSYM`
- `NextcloudUnitTests` (needs an `.xctest`/`.xctestrun`; the v2 host path produces neither)
- x86sim install/launch/lifecycle
- UITA authentication, browsing, uploads/downloads, offline, previews, File Provider
- 1x/2x performance and stability

## Filed platform blockers

- [ios-linux/xtool#30](https://github.com/ios-linux/xtool/issues/30) — Swift Build `xcodebuild`
  `ibtool` `TLPhotoPicker.xib`; **verified fixed on x86sim `595fa3a5f` (PR #56)**.
- [ios-linux/xtool#47](https://github.com/ios-linux/xtool/issues/47) — OpenSSL binaryTarget headers
  not passed to the Share extension's Clang scanner; **verified fixed on x86sim `45d3996ea`**.
- [ios-linux/xtool#49](https://github.com/ios-linux/xtool/issues/49) — missing `exutil` for the
  ExtensionKit `BackgroundUploadExtension` plist generator; **verified fixed on x86sim `585058e79`**.
- [ios-linux/xtool#51](https://github.com/ios-linux/xtool/issues/51) — x86sim `ibtool`
  `NCViewerPDFSearchCell.xib` system-color/constraint gap; **verified fixed on x86sim `36751f4945`**.
- [ios-linux/xtool#54](https://github.com/ios-linux/xtool/issues/54) — x86sim `ibtool`
  `NCShare.storyboard` `<switch>` gap; **verified fixed on x86sim `1fd47bcf52`**.
- [ios-linux/xtool#56](https://github.com/ios-linux/xtool/issues/56) — x86sim `ibtool`
  `<listContentConfiguration>` gap; **verified fixed on x86sim `506cdeb8a2`**.
- [ios-linux/xtool#59](https://github.com/ios-linux/xtool/issues/59) — Crashlytics
  `upload-symbols` script-phase gap; current final blocker.
- [ios-linux/xtool#20](https://github.com/ios-linux/xtool/issues/20) — v2 original-host Objective-C
  header search and bridging-PCH framework search paths; includes the Nextcloud repro and logs.

## Runner-pin note

Dispatch 47762801014 failed in the central workflow's checkout step because
`campaign-14app-runner.yml` pinned x86sim `12880656c8e433a92d9fb322719d4785b02458da`, which does
not exist in `ios-linux/x86sim` (the workflow failed before invoking this script). This is a
runner infrastructure issue; no build stage ran.

## Credentials

No repository secrets are needed in `p2pKit/fb3cbgcbnf`. Phase B–E runs on
`ios-linux/ios-linux-qualification` through `campaign-14app-runner.yml`, which unmounts the
private SDK and unsets secrets before invoking `run-qualification.sh`.
