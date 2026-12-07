# Checkpoint — Phase A complete

| Field | Value |
|---|---|
| Agent | 14 — Wikipedia for iOS |
| Application | `wikimedia/wikipedia-ios` (public, MIT) |
| Pinned revision | `b64bc6201c60bef3b4687aaae47d3f77185a5be1` (2026-12-04T20:59:44Z, `ealbizzati`) |
| Branch | `agent-14-wikipedia-ios` |
| Platform baseline | `xtool 4af76c88…`, `x86sim 0b82626e6…`, `metal2vulkan e6a538c6b`, `ui-test-actions eb4aa111…`, Xcode `27.2/27B52`, runtime `24B8117` |
| Phase A status | **complete** |
| Phase B status | **executed twice** via `ios-linux/ios-linux-qualification`: SwiftPM slice builds (strings-only `.app`); resource-bearing packages blocked (`ios-linux/xtool#22`); real `Wikipedia.xcodeproj` reaches a single missing Apple stub in the slim SDK (`ios-linux/xtool#27`) |
| Phase C–E status | **partially reached** — iPhone 17 Pro / iOS 27.2 boots, the localisation harness installs, launches and renders (117 `.lproj`, RTL, no crash); the full app is not produced. Latest state: **#42 closed for this workload** — both the long-running XIB and `WMFEditorToolbarExpandingView.xib` compile (verified on PR #72). SVG rasterisation fixed (PR #73 + `librsvg2-bin`); the build now reaches Swift compilation and stops on an Apple macro plugin (`TipKitMacros`, `ios-linux/xtool#62`) |

## Artefacts written

| Path | Purpose |
|---|---|
| `BUILD-AUDIT.md` | what the project requires from its host vs. what the pinned `xtool` fork can express |
| `FEATURE-INVENTORY.md` | the ten assigned feature areas with paths and counts |
| `audit/inventory.py` | deterministic, read-only inventory (JSON) used by CI |
| `audit/generate_host_manifest.py` | builds a best-effort `xtool.yml` v2 `host:` manifest for the real app target |
| `manifest/` | external wrapper package + `xtool.yml` that builds and links the app's four existing Swift packages |
| `uitest/qualify_wikipedia.py` | ui-test-actions scenario driver (harness, search/article, RTL, theme, offline, accessibility) |
| `uitest/in-session-driver.sh` | detaches the driver from the action's `launch:` step and releases the session |
| `.github/workflows/qualify-14-wikipedia-ios.yml` | preflight → Phase A → Phase B → external-manifest probe → Phases C–E → verdict |
| `REPORT.md` | final deliverable with separated Build / Runtime / Feature verdicts |

## What was read (evidence base)

* `BASELINE.md`, `README.md`, every file in `shared/` of `p2pKit/fb3cbgcbnf`.
* `Wikipedia.xcodeproj/project.pbxproj` (15,966 lines): all 12 targets, 7 shell
  build phases, build settings, entitlements, `Package.resolved`.
* `WMFComponents/Package.swift`, `WMFData/Package.swift`,
  `WMFLocalizations/Package.swift`, `WMFTestKitchen/Package.swift`.
* `scripts/sync_localizations.sh`, `Command Line Tools/Update Localizations/*.swift`,
  `Wikipedia/Code/Wikipedia-Bridging-Header.h`, all four `.entitlements`.
* Article/WebKit stack (`ArticleViewController`, `SchemeHandler`,
  `ArticleWebMessagingController`, `ActionHandlerScript`,
  `PermanentlyPersistableURLCache`), search stack, reading-list/cache stack,
  theme and localisation stacks.
* `Test Plans/*.xctestplan`, `.github/workflows/run_unit_tests.yml`,
  `WikipediaUITests/GITHUB_ACTIONS.md`, `.github/copilot-instructions.md`.
* Pinned `ios-linux/xtool@4af76c88`: `PackSchema.swift`,
  `OriginalHostBuildOperation.swift`, `NativeResourceCompiler.swift`,
  `DevCommand.swift`, `SDKCommand.swift`, `Documentation/xtool.docc/{xtool,Control,Appex}.md`.
* Pinned `ios-linux/x86sim@0b82626e6`: `ci/x86sim-ci.sh`, `docs/CI.md`,
  `docs/USAGE.md`, `docs/TESTING.md`, `docs/BUILDING-APPS.md`, `tools/dev/actool`.
* Pinned `ui-test-actions@eb4aa111`: `action.yml`, `contract.py`, `agent.py`,
  `lifecycle.py`, `ios_x86sim.py`, `docs/capabilities-matrix.md`.

## Decisions recorded

1. **Do not fabricate an app build.** The `WMF` target's `Update Localizations`
   phase runs `xcrun --sdk macosx swiftc`; the external manifest format cannot
   build the modular Obj-C framework or the unsupported resource kinds. Any
   "working" app build would have required editing app sources or weakening the
   project — both prohibited.
2. **Use the real packages as the testable slice.** The four existing
   `Package.swift` manifests are genuine SwiftPM inputs. The wrapper package in
   `manifest/` adds no app logic; it links `WMFData` + `WMFComponents` +
   `WMFNativeLocalizations` and runs runtime probes on them.
3. **Probe the app manifest honestly.** `generate_host_manifest.py` enumerates
   every app + `WMF` source (889 files) and hands it to `xtool dev build`, so the
   failure is produced by the toolchain, not asserted by the auditor.
4. **Never write to `/tmp`.** All temporary work lives under the workspace or
   `$RUNNER_TEMP`; the store cleanup steps are `if: always()`.
