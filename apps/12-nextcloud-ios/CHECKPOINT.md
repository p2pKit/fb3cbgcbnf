# Nextcloud for iOS — Qualification Checkpoint

**Agent:** 12 · **Branch:** `agent-12-nextcloud-ios` · **App:** `nextcloud/ios@3171ade58735a5e376f155e5bdc874d65bc27ea1`

| Phase | State | Evidence |
|---|---|---|
| A — Source & feature inspection | **Complete** | `audit.json`, `AUDIT-SUMMARY.md`, `INVENTORY.md`, `BUILD-AUDIT.md`, generated `xtool.yml`; public audit run [47728165244](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47728165244) |
| B — Build qualification | **Blocked at native xcodebuild `ibtool` after #30 fix v1** | Native run [47742681260](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47742681260) (x86sim `69199475a`) reached `CompileXIB` but the new strip/inject leaves an unresolved connection; earlier native run [47735960273](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47735960273) reached `CompileXIB`; xtool fallback runs [47728166043](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728166043), [47728847580](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728847580), [47729695575](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729695575), [47732591252](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732591252) |
| C — Install / launch / lifecycle | **Not reached** | Requires a simulator `.app` |
| D — UITA feature testing | **Not reached** | Script and isolated Nextcloud server are ready (`uitest_nextcloud.py`, `run-runtime.sh`) |
| E — 1x/2x performance & stability | **Not reached** | Metrics collection wired into `run-runtime.sh` |

## Current blocker chain (empirical)

1. `debug-simulator` build failed at the bridging-header PCH because the external host had no
   Clang header search paths (`NCEndToEndEncryption.h` not found). The harness now expresses
   Xcode's header-map equivalent.
2. Next failure: `OpenSSL/OpenSSL.h` not found. The harness now stages the exact pinned
   OpenSSL 3.6.5000 xcframework and gives the Clang importer its framework search path.
3. Native run (47735960273) resolved the project/SDK/124-target graph and compiled the SwiftPM
   packages, then failed at **`CompileXIB`** on the pinned `TLPhotoPicker 2.2.1` xib
   (`<barButtonItem> isn't a view SweetPad's ibtool compiles yet`). After x86sim PR #51
   (run 47742681260) the original error is gone, but the strip/inject step still fails with
   `the connection destination sqJ-Z7-zxj isn't in this nib`. Filed and updated as
   `ios-linux/xtool#30`.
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
  `ibtool` `TLPhotoPicker.xib`; includes the native command, log, run and post-PR-#51 verification
  (original `<barButtonItem>` error fixed, `sqJ-Z7-zxj` connection remap still missing).
- [ios-linux/xtool#20](https://github.com/ios-linux/xtool/issues/20) — v2 original-host Objective-C
  header search and bridging-PCH framework search paths; includes the Nextcloud repro and logs.

## Credentials

No repository secrets are needed in `p2pKit/fb3cbgcbnf`. Phase B–E runs on
`ios-linux/ios-linux-qualification` through `campaign-14app-runner.yml`, which unmounts the
private SDK and unsets secrets before invoking `run-qualification.sh`.
