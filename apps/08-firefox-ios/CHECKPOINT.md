# Phase A Checkpoint — Agent 08 (Firefox for iOS)

**Status:** Phase A complete; **Phase B executed empirically** (7 CI runs, see §7) and blocked by four confirmed platform defects filed in `ios-linux/xtool`. Phases C–E blocked upstream: no `.app` could be produced.
**Branch:** `agent-08-firefox-ios` in `p2pKit/fb3cbgcbnf`
**Date:** 2026-12-07

---

## 1. Source pin and access

| Item | Verified value | How |
| --- | --- | --- |
| Repository | `https://github.com/mozilla-mobile/firefox-ios` | `gh api repos/mozilla-mobile/firefox-ios` |
| Visibility | public | `"private": false` |
| License | MPL-2.0 | `"license": {"spdx_id": "MPL-2.0"}` |
| Default branch | `main` | API metadata |
| **Pinned commit** | **`8b3f186d830e52ffa9f2582f00f427d9dff06450`** | `git ls-remote … refs/heads/main` (HEAD == main at pin time) |
| Last push at pin | `2026-12-06T18:10:51Z` | API metadata |
| Repository size | 1,098,231 KB (≈1.1 GB) | API metadata |

Reproducibility: the workflow re-checks `git rev-parse HEAD` against `FF_REV` after cloning and fails closed if the checkout does not match.

---

## 2. Read-only compliance

* No file of the application checkout is modified. The workflow clones into `/mnt/qualification/firefox-ios` and writes the external manifest into `/mnt/qualification/ff-schema`, never into the clone.
* No `xtool`, `x86sim`, `metal2vulkan`, `ui-test-actions`, Apple SDK or runtime source is modified; every component is pulled at its pinned revision/digest.
* Nothing is written to `/tmp` by any qualification script (the fixture server and all outputs live under `apps/08-firefox-ios/`, `qualification-out/` or `/mnt/qualification`).
* Only `apps/08-firefox-ios/**` and `.github/workflows/qualify-08-firefox-ios.yml` are added on this branch.

---

## 3. Build-system findings (Phase A inspection)

Full evidence in [`build-system-audit.md`](./build-system-audit.md). Summary:

1. The app is a **3.2 MB `Client.xcodeproj`** (`objectVersion 70`, 22 native targets, 17 shell-script build phases). The root `Package.swift` builds only Danger tooling.
2. `xtool build` accepts exactly two inputs — a `Package.swift`, or a v2 `xtool.yml` with a `host:` block — verified in `Sources/XToolSupport/DevCommand.swift` @ `4af76c88`.
3. The v2 `host` schema has no representation for: pre-compile code generation (Glean `sdk_generator.sh`, Nimbus FML), post-build product mutation (Info.plist activity graph, symbol stripping), per-configuration resource injection, extension products, or per-target SwiftPM dependency re-declaration.
4. Four required inputs are **absent from a clean checkout** and `.gitignore`d: `Client/Generated`, `Storage/Generated`, `Sync/Generated` (Glean) and the 11 webpack user-script bundles in `Client/Assets`.
5. A Rust binary target (`MozillaRustComponents.xcframework`, checksum `80421ff5…`, Taskcluster) is consumed via SwiftPM; the wrapper package and its tests exist in-repo (`MozillaRustComponents/`).
6. One genuinely SwiftPM-shaped surface exists: `BrowserKit` (`swift-tools-version 6.2`), containing `WebEngine` (the WKWebView engine) and 557 Swift files. It is the positive Build probe (Attempt C).

**Classification:** blocked by unsupported build system (Xcode project + generated code + Rust XCFramework + Node resource pipeline + six extension products). Not an `xtool` defect.

---

## 4. Artifacts produced in Phase A

| Path | Purpose |
| --- | --- |
| `apps/08-firefox-ios/manifest.json` | Machine-readable pin, target inventory, strategy, feature areas |
| `apps/08-firefox-ios/feature-inventory.md` | 14-area inventory mapped to fixtures and driver capabilities |
| `apps/08-firefox-ios/build-system-audit.md` | Evidence-based audit of every build blocker |
| `apps/08-firefox-ios/xtool.yml` | External Option A manifest attempt (v2 `host`), documented as expected-to-fail |
| `apps/08-firefox-ios/fixtures/` | Controlled local HTTP fixtures: 12 pages, shared harness, attachment/redirect/cookie/slow/echo endpoints, service-worker probe |
| `apps/08-firefox-ios/tests/uita_suite.py` | Feature suite over the accessibility tree (11 areas) |
| `apps/08-firefox-ios/tests/perf_stability.py` | 1x/2x launch, navigation, snapshot latency, memory and stability metrics |
| `.github/workflows/qualify-08-firefox-ios.yml` | Preflight gate, 5 build attempts, gated runtime/feature/perf phases |

Fixture server validated locally: index 200, `Content-Disposition` attachment (1,054 bytes), 302 redirect, duplicate `Set-Cookie`, JSON echo, 404 — all as designed.

---

## 5. Historical: repository secrets (RESOLVED centrally)

`gh secret list -R p2pKit/fb3cbgcbnf` with the authenticated account (repository `permissions.admin = true`) returns **no secrets at all** (exit 0, empty output). Only one variable exists:

```
QUALIFICATION_COMPONENT_REGISTRY_REF=ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642caeb1be13b762374ab3b22caf4a01fc36baa21480a323e694ac162b74c
```

**Exact prerequisite to unblock Phases B–E:**

1. `IOS_LINUX_GHCR_TOKEN` — a token with `read:packages` on the `ios-linux` org, required for `oras manifest fetch/pull` of:
   * `ghcr.io/ios-linux/qualification-xtool-ci@sha256:e9eaeab0…` (`xtool 4af76c88`)
   * `ghcr.io/ios-linux/qualification-x86sim-ci@sha256:2cd682e3…` (`x86sim 0b82626e`)
   * `ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`
2. `QUALIFICATION_COMPONENT_AGE_IDENTITY` — the age private key that decrypts the Xcode 27.2 component (`shared/setup/receive-xcode-registry.sh` writes it as `identity.txt` and `shared/setup/decrypt-xcode-component.sh` consumes it).

Without (1) the provisioner cannot even verify the pinned images; without (2) the decrypted SDK never materializes, so `xtool sdk install --slim` has no input.

**Executed evidence for this blocker:** the branch push ran the workflow once — [run `47726199201`](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726199201) — which failed in the `preflight` job after 9 s with the annotation *"Missing IOS_LINUX_GHCR_TOKEN QUALIFICATION_COMPONENT_AGE_IDENTITY. Build qualification cannot start…"* and left `build`, `runtime` and `blocked` skipped. The secrets were re-checked after the run: still zero.

---

## 6. Next actions when secrets appear

1. Dispatch `qualify-08-firefox-ios` on `agent-08-firefox-ios` (also triggered by the branch push).
2. Collect `ffios-build-evidence` (attempt logs A–E) and paste the verbatim first-failure lines into `build-system-audit.md` §6 and `REPORT.md`.
3. If Attempt C succeeds, record the engine build as the one green Build signal.
4. If a `.app` appears (not expected), the `runtime` job runs automatically: x86sim install/launch/lifecycle → ui-test-actions feature suite → 1x/2x performance; otherwise the `blocked` job records the runtime block.
5. Re-run the duplicate check against `p2pKit/fb3cbgcbnf` issues before filing anything.


---

## 7. Empirical phase (Phase B) — executed

All Phase B work now runs in `ios-linux/ios-linux-qualification` via `campaign-14app-runner.yml`
(`run-qualification.sh` in this directory), with the pinned toolchain, decrypted Xcode 27.2 SDK and
`x86sim dev setup swiftbuild` native `xcodebuild`, and **no secrets exposed** to the script.

| Run | Established |
| --- | --- |
| 47727557306 | `npm ci` + `npm run build` pass; SwiftPM resolution of BrowserKit's 9 packages passes |
| 47728574098 | WebEngine cross-compile **PASS** (debug); Rust XCFramework **link PASS**; Glean storage **PASS** |
| 47730289764 | git-transport A/B **root cause**; Glean client **PASS** with `tags.yaml` |
| 47731752937 | zero-dependency test-bundle repro **fails identically** → generic |
| 47733055476 | one-file Obj-C repro isolates the SDK module-map defect |
| 47734615778 | native `xcodebuild` plans the real 114-target project, then blocked by missing SDK stub |
| 47736777378 | final matrix + SampleBrowser attempt (fails in its own sources) |

Filed (all non-duplicate, `gh issue list -R ios-linux/xtool` checked first):

* `ios-linux/xtool#27` — slim SDK omits `Platforms/*/Library/Application Support` stubs (+ `version.plist`), breaking Messages sticker-pack targets at planning.
* `ios-linux/xtool#25` — SwiftPM test bundles: `Passed --strip-bitcode without --strip-bitcode-tool` (toolset `tools:null`).
* `ios-linux/xtool#26` — v2 host Obj-C pass cannot build iOS 27.2 SDK modules (`requires feature found_incompatible_headers__check_search_paths`).
* `ios-linux/xtool#24` — AppImage `LD_LIBRARY_PATH` leaks a stale bundled `libnghttp2` into child `git`, breaking SwiftPM HTTPS clones.
* `ios-linux/xtool#28` — filed, then closed as a duplicate of #27 (cross-referenced).

Not platform defects: Nimbus FML is macOS-only upstream (app-owned tooling), the Xcode-only build
phases are app-owned, and `SampleBrowser` does not compile at this revision (app-side API drift).


---

## 8. Re-verification on `xtool 9ce1fa468` (PR #31) + `x86sim 69199475a` (PR #51), 2026-12-07

Run [`47747596744`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47747596744) with
`apps/08-firefox-ios/verify-blockers.sh`:

* **#24 — verified fixed.** `xtool dev build` now fetches remote SwiftPM dependencies over HTTPS
  (`Fetched … (0.51s)`; Firefox's Danger graph: 6/6 dependencies fetched, 0.13–0.30 s each). No `nghttp2` error.
* **#26 — verified fixed.** One-file Obj-C v2 host build `rc=0`, produces
  `ReproObjC.app/ReproObjC` (`Mach-O 64-bit arm64`, `LC_BUILD_VERSION platform iossimulator minos 15.0`).
* **#25 — still reproduces.** `MiniTests.xctest` fails with the same
  `Passed --strip-bitcode without --strip-bitcode-tool`; the `bitcode_strip` shim exists but the toolset
  descriptors still lack `"tools": {"stripBitcodeTool": …}`.
* **#27 — archive-gated** as the coordinator stated (sealed Xcode store; needs next refresh).
* Regression check: `BrowserKit/WebEngine` debug cross-compile passes (81 s) on the new toolchain.
* New datapoint on `#22`: `BrowserKit --build-tests` now emits 15 `.xctest` bundles and fails at
  `CompileAssetCatalogVariant` because the SDK's `Developer/usr/bin/actool` shim reports `exec: actool: not found`.

Issue comments posted: `#24`, `#25`, `#26` (verification) and `#22` (actool shim datapoint).


---

## 9. Platform refresh `xtool f2b975aa7388` / `x86sim be371ece51f2` (store `sha256:92ee2304…`)

Runs: [`47900866960`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47900866960),
[`47904175596`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47904175596),
[`47909147139`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47909147139)
(`apps/08-firefox-ios/run-full-qualification.sh`).

* **`#27` / `#46` / `#64` verified present/fixed**: `MessagesApplicationExtensionStub`, `version.plist`,
  `XCTRunner.app`, `XCTest.framework` all present; `actool --print-asset-tag-combinations` returns a valid
  plist (`probe_exit=0`).
* **Nimbus generator unblocked**: `nimbus-fml` built from Mozilla's source with `cargo` (49.7 MB Linux binary),
  placed in the app's gitignored cache path; the app's own phase runs **rc=0** and emits
  `Client/Generated/FxNimbus.swift` (185,863 B). Mozilla publishes no artefact for the pinned
  `164.0.20261206050325`, so this is the only working route.
* **Current single gate**: `Compile asset catalogs` traps inside `actool` on the Icon Composer inputs
  (`LiquidGlassAppIcons/AppIcon*.icon`) with `NSCocoaErrorDomain 260` on a derived path
  `…/firefox-ios/firefox-ios/extension` and `Illegal instruction`. Reported on `ios-linux/xtool#55`
  (comment) with the backtrace; `EXCLUDED_SOURCE_FILE_NAMES="*.icon"` and clearing
  `ASSETCATALOG_COMPILER_APPICON_NAME` do not avoid it.
* Runtime/UITA still not executed (no `.app`); the full runtime path (install, launch, Firefox
  accessibility suite, fixtures) is wired in the same script and runs automatically once an `.app` exists.


---

## 10. Sticker-pack actool fix (`x86sim` PR #87) — app compiles; strip gap remains

Runs [`47913977056`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47913977056),
[`47918301857`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47918301857)
(`run-full-qualification.sh`):

* actool sticker flags fixed → the `Sticker.appex` catalog no longer crashes actool.
* **1,540 Swift files compile**, all six `.appex` link, 114-target plan resolves.
* Sole failure: `strip -D -S -no_atom_info` on `Sentry.framework` →
  `llvm-strip: unsupported load command (cmd=0x36)` (`LC_ATOM_INFO`). Filed `ios-linux/xtool#75`;
  `COPY_PHASE_STRIP=NO STRIP_INSTALLED_PRODUCT=NO` do not suppress the task.
* `Client.app` not produced, so install/launch/UITA still did not run; the script runs them
  automatically as soon as packaging completes.


---

## 11. Build PASS + first launch (`47964251421`)

* `xcodebuild -jobs 1` (serialised to fit 16 GB; peak 9.9 GB) → **rc=0, 2,092 s**, `Client.app` 385 MB,
  six `.appex` embedded and validated.
* `strip` (`#75`), actool tags/stickers (`#64`, PR #87), `ImageResource` back-deploy (PR #97) and the
  platform `PlistBuddy` all verified in this run; Nimbus generated via the cargo-built `nimbus-fml`.
* Runtime: device booted, app installed and launched — `foreground`, pid 4272, 857 MB, UI visibly rendered.
* Feature journeys blocked by an **empty accessibility tree** for this app → `ios-linux/xtool#82`;
  the 15-check suite runs but cannot act.


---

## 12. Final state (2026-12-08)

* **Build: PASS** — `Client.app` 385 MB (Debug, arm64 simulator), six `.appex` embedded, `xcodebuild` rc=0 in
  2,092 s; repeated successfully in runs `47964251421`, `48003186181`, `48062846777`.
* **Runtime: PASS (launch)** — installed, launched, foreground, RSS ≈ 857 MB, real UI rendered;
  accessibility tree fully populated (ToS/onboarding hierarchy + status bar).
* **Performance**: 1x launch p50 **0.67–0.70 s** (`48003186181`); 2x p50 **1.37 s** (`47983025651`).
* **Feature journeys: NOT EXECUTED** — the harness could not advance past the ToS `Continue` button, so no
  fixture page loaded. AX bridge verified healthy; this is a harness interaction gap, not a platform defect.
* **Operational constraints recorded**: serialise the build (`-jobs 1`, single-file, dwarf → 9.9 GB peak) and
  delete `DerivedData` after copying the `.app` out before booting the simulator (three earlier runs died at
  ~82 min from disk exhaustion: `47992232347`, `48020871806`, `48034618868`).
* `ios-linux/xtool#82` was closed as a false alarm (my harness's envelope bug, fixed).
