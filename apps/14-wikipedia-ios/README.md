# `apps/14-wikipedia-ios/` — Wikipedia for iOS qualification

Read `REPORT.md` first; it carries the verdicts. This file is a map of the
directory.

| Path | What it is |
|---|---|
| `REPORT.md` | final deliverable: separate Build / Runtime / Feature verdicts + overall |
| `BUILD-AUDIT.md` | evidence-backed comparison of what the project needs and what the pinned `xtool` fork can express |
| `FEATURE-INVENTORY.md` | the ten assigned feature areas with paths, counts, and what a runtime run must cover |
| `CHECKPOINT.md` | Phase A completion record and decisions |
| `run-qualification.sh` | entry point executed by `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml` |
| `audit/inventory.py` | deterministic read-only inventory → JSON (also used by CI) |
| `audit/generate_host_manifest.py` | builds an `xtool.yml` v2 `host:` manifest for the real app target (experiment) |
| `manifest/` | external wrapper SwiftPM package that builds/links the app's four existing packages, plus its `xtool.yml` |
| `manifest/Sources/WikipediaQualification/QualificationApp.swift` | runtime probe harness (Core Data, assets, localisations, SDWebImage, Rive, Dynamic Type, RTL) |
| `uitest/qualify_wikipedia.py` | ui-test-actions scenario driver (`harness`, `main`, `rtl`, `theme`, `offline`) |
| `uitest/in-session-driver.sh` | detaches the driver from a composite action's `launch:` step (used by the in-repo workflow) |
| `.github/workflows/qualify-14-wikipedia-ios.yml` | self-contained workflow for `p2pKit/fb3cbgcbnf` (Phase A runs without secrets) |

## Two execution paths

1. **Central runner (primary, has credentials).**
   `ios-linux/ios-linux-qualification` / `campaign-14app-runner.yml` checks out this
   branch, provisions the pinned toolchain and the decrypted Xcode 27.2 SDK, and
   runs `run-qualification.sh` with `APP_DIR`, `WORK_DIR`, `EVIDENCE_DIR`,
   `UITA_DIR`, `SDKROOT_SIM`, `SDKROOT_IOS`, `QUAL_PHASE`, `QUAL_MODE`.
   Dispatch:

   ```bash
   gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
     -f agent_branch=agent-14-wikipedia-ios \
     -f app_slug=14-wikipedia-ios \
     -f script_relpath=apps/14-wikipedia-ios/run-qualification.sh \
     -f phase=build -f mode=both -f provision_x86sim=true \
     -f fetch_ios_runtime=false -f extract_macos_sdk=false
   ```

2. **In-repo workflow (no credentials yet).**
   `qualify-14-wikipedia-ios.yml` runs the Phase A inventory on every push and
   skips platform jobs until both secrets exist. Its runtime steps use the
   composite `ui-test-actions` action directly.

## Why the app target is not built

See `BUILD-AUDIT.md` §2 and §4. Short version: the linked `WMF` framework has a
build phase that runs `xcrun --sdk macosx swiftc`, the Obj-C core is a modular
framework that the external manifest format cannot build from sources, and the
bundle needs `.xib`, Core Data, `.stringsdict`, Icon Composer and sticker-pack
compilation that the pinned resource compiler does not implement. Circumventing
any of those would require editing application sources, which the read-only policy
forbids.
