# Nextcloud for iOS — Qualification Checkpoint

**Agent:** 12 · **Branch:** `agent-12-nextcloud-ios` · **App:** `nextcloud/ios@3171ade58735a5e376f155e5bdc874d65bc27ea1`

| Phase | State | Evidence |
|---|---|---|
| A — Source & feature inspection | **Complete** | `audit.json`, `AUDIT-SUMMARY.md`, `INVENTORY.md`, `BUILD-AUDIT.md`, generated `xtool.yml`; public audit run [47728165244](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47728165244) |
| B — Build qualification | **Blocked (empirically confirmed)** | Central runs [47728166043](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728166043), [47728847580](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728847580), [47729695575](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729695575), [47732591252](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732591252) |
| C — Install / launch / lifecycle | **Not reached** | Requires a simulator `.app` |
| D — UITA feature testing | **Not reached** | Script and isolated Nextcloud server are ready (`uitest_nextcloud.py`, `run-runtime.sh`) |
| E — 1x/2x performance & stability | **Not reached** | Metrics collection wired into `run-runtime.sh` |

## Current blocker chain (empirical)

1. `debug-simulator` build failed at the bridging-header PCH because the external host had no
   Clang header search paths (`NCEndToEndEncryption.h` not found). The harness now expresses
   Xcode's header-map equivalent.
2. Next failure: `OpenSSL/OpenSSL.h` not found. The harness now stages the exact pinned
   OpenSSL 3.6.5000 xcframework and gives the Clang importer its framework search path.
3. Final run (47732591252) reached Swift compilation after ~5 minutes and failed with
   **`no such module 'NextcloudKit'`** — the source-built SwiftPM graph is not staged and cannot
   be expressed by the v2 manifest (B5). The next structural wall, independent of dependencies,
   is the generated `Nextcloud-Swift.h`/Objective-C header-map cycle (B1), then missing intent
   codegen (B2), extension embedding (B3) and resources (B4).

## Not yet executed

- Release simulator `.app`
- ARM64 iPhoneOS Release `.ipa` + `.dSYM`
- `NextcloudUnitTests` (needs an `.xctest`/`.xctestrun`; the v2 host path produces neither)
- x86sim install/launch/lifecycle
- UITA authentication, browsing, uploads/downloads, offline, previews, File Provider
- 1x/2x performance and stability

## Filed platform blocker

- [ios-linux/xtool#20](https://github.com/ios-linux/xtool/issues/20) — v2 original-host Objective-C
  header search and bridging-PCH framework search paths; includes the Nextcloud repro and logs.

## Credentials

No repository secrets are needed in `p2pKit/fb3cbgcbnf`. Phase B–E runs on
`ios-linux/ios-linux-qualification` through `campaign-14app-runner.yml`, which unmounts the
private SDK and unsets secrets before invoking `run-qualification.sh`.
