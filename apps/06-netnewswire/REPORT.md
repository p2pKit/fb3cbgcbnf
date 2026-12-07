# NetNewsWire — iOS Compatibility Qualification Report

**Agent:** 06 — NetNewsWire (independent, read-only)
**Application:** NetNewsWire (`Ranchero-Software/NetNewsWire`, MIT, public)
**Pinned revision:** `70d7fd2ff0be060d0dee5cc2a1caade89ada8827` (`main`, 2026-12-06)
**Platform baseline:** xtool `4af76c88…` / x86sim `0b82626e…` / metal2vulkan `e6a538c6b` / ui-test-actions `eb4aa111…`, Xcode `27.2 / 27B52`, iOS Sim Runtime `24B8117`, `ubuntu-24.04` GitHub-hosted runners
**Execution:** centralized `ios-linux/ios-linux-qualification` runner (no application source modified)
**Central references:** [run 47770186408](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47770186408), [run 47768863483](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47768863483), [run 47765769785](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47765769785), platform defect [ios-linux/xtool#48](https://github.com/ios-linux/xtool/issues/48)

---

## 1. Verdict summary

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | ⛔ **BLOCKED — confirmed x86sim `ibtool` defect** | All 18 local SwiftPM packages compiled; the 163-file host compiled and linked; bundle assembly then failed deterministically in `x86sim tool ibtool` with `unroutable outlet` on `Main.storyboard`. Filed as `ios-linux/xtool#48`. |
| **Runtime (install / launch / lifecycle)** | ⚪ **NOT EXECUTED** | No `.app` can be assembled while the storyboard compiler refuses a valid storyboard. |
| **Feature coverage** | ⚪ **NOT EXECUTED** | No runnable artifact. Fixtures and the UITA journey are ready in this directory. |
| **Performance & stability (1x / 2x)** | ⚪ **NOT MEASURED** | No launchable process. |
| **Overall** | ⛔ **NOT QUALIFIED — platform build blocker** | The blocker is in the pinned simulator's storyboard compiler, not in NetNewsWire's source or the external manifest. |

This is **not** an application defect: the same storyboard compiles with Xcode’s `ibtool`, and NetNewsWire’s own Xcode project is unchanged.

---

## 2. What was executed (Phase A → E)

### Phase A — source & feature inspection: ✅ complete
- Cloned and pinned `70d7fd2…`; verified MIT license and public read access. No tracked modifications.
- Parsed `NetNewsWire.xcodeproj` (`objectVersion 76`, file-system-synchronized groups), 8 native targets, 3 schemes.
- Enumerated the iOS app target exactly: **162 Swift sources + 1 ObjC source** (`apps/06-netnewswire/sources-ios.txt`), 4 storyboards, `Assets.xcassets`, 10 `.nnwtheme` packages, keyboard plists, `DefaultFeeds.opml`, article HTML/CSS/JS.
- Inspected 18 local SwiftPM packages (20 dynamic products, including `RSCoreObjC`/`RSDatabaseObjC` targets), external `Zip` (revision `bca30f6d…`), `Tidemark` (from 1.0.0), and the Xcode-only `Sparkle`/`plcrashreporter` macOS products.
- Documented WebKit rendering, FMDB/SQLite persistence, RSS/Atom/JSON parsing, Local/Feedbin/Feedly/NewsBlur/ReaderAPI/Miniflux/CloudKit accounts, OPML, share/widget/Safari extensions, App Intents, app-group/keychain/CloudKit entitlements, and the project’s `gyb` secret-source pre-action.
- Wrote `SOURCE.md` and `FEATURES.md`; authored the external manifests, probe, fixtures, UITA journey, and the central `run-qualification.sh`.

### Phase B — build qualification: ⛔ BLOCKED at storyboard compilation
Central runner (`campaign-14app-runner.yml`, authorized secrets, no secret exposure):
1. Provisioned pinned xtool/x86sim/actool and the encrypted Xcode 27.2 slim SDK.
2. Ran the project’s own `buildscripts/updateSecrets.sh` (gyb) in a throw-away checkout.
3. Built the full module graph through the qualifier-owned probe: **18 packages / 20 products**, `Build complete!` in ~2 minutes. (Swift Build emits 1 KB link stubs for dynamic products; the harness linked the real per-target objects into static framework archives.)
4. Compiled the 163 host sources with Swift 6.4.3 in Swift 6 mode and linked them successfully into `NetNewsWire` with `ld64.lld`.
5. Assembled resources: storyboard compilation via `x86sim tool ibtool` failed:
   ```
   error: ibtool: unroutable outlet {'property': 'faviconWidthConstraint',
     'destination': 'WjF-Bc-GuF', 'id': 'kkW-Bz-xKK'} (Main.storyboard)
   ```
   The outlet targets a width constraint nested inside the `IconView` child view of a
   `MainFeedCollectionViewCell`. Xcode’s `ibtool` accepts this; x86sim’s `id_map` does not
   include nested constraints and `refuse!` is unconditional.

The failure is deterministic on both the documented baseline and the newer CI image pair (three independent runs) and is now [ios-linux/xtool#48](https://github.com/ios-linux/xtool/issues/48). Until that compiler gap is fixed, no simulator `.app` can be produced from this Xcode project.

### Phases C–E — runtime, features, performance: ⚪ not executed
No artifact exists to install. Nothing is reported as measured. The prepared fixtures and journey remain ready:
- `fixtures/rss-server.py` (loopback RSS 2.0, Atom, article HTML, OPML)
- `uitests/run_uitests.py` (add feed, timeline, WebKit, star/unread, search, settings, theme, background/foreground, persistence, 10 stability cycles)
- `scripts/run-simulator-suite.sh` + `run-qualification.sh` (1x/2x, host CPU/RAM sampling, display recording)

---

## 3. Build-path classification (honest separation)

| Path | Result |
|---|---|
| Native Xcode build with existing config | **Impossible on Ubuntu** (no `xcodebuild`) — not attempted |
| External `xtool.yml` v2 original-host manifest | **Executed; reached bundle assembly**. Modules, host compile, link, and the 21-framework/static-archive staging all succeeded. Blocked only by `x86sim ibtool` |
| Xcode extensions / XCTest bundles | **Not produced** — share/widget/Safari extension targets and XCTest bundles are outside the v2 host manifest |
| Application source/config | **Unaltered**. Generated `SecretKey.swift` and the probe are build artefacts in the disposable checkout |

### Compatibility workarounds applied (harness only, documented)
- **Swift Build link stubs:** SwiftPM dynamic products produced 1 KB stubs; per-target `.o` files were archived into static frameworks (`build-modules.sh`).
- **`xcstringstool`:** x86sim’s tool fails under Swift Build’s stripped environment; a local compiler emits UTF-16 `Localizable.strings` and an empty generated-symbols file.
- **`tapi`:** absent on Linux; the disposable SDK copy disables intermediate text-based stub generation (same defaults x86sim applies in its own setup).
- **`rsvg-convert`:** required by `actool` for `.symbolset` SVGs; installed in the job.
- **ObjC module maps:** `RSCoreObjC`/`RSDatabaseObjC` headers and module maps are provided for the host compile; their objects are folded into the parent archives.
- **Swift 6.4 conformance isolation:** the host build omits `InferIsolatedConformances` and `-warnings-as-errors` from the app's declared flags to separate a compiler-diagnostic incompatibility from the platform blocker. This is a documented build-fidelity deviation, not an app change.

These workarounds were validated up to the point of storyboard compilation. They do not mask the `ibtool` defect.

---

## 4. Evidence

| Item | Value |
|---|---|
| Central runs | [47770186408](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47770186408) (new xtool + baseline x86sim), [47768863483](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47768863483) (new toolchain pair), [47765769785](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47765769785) — same `ibtool` failure on every pairing |
| Runner | `ubuntu-24.04`, 4 vCPU, 16 GB RAM |
| Module build | `Build complete!` 827 steps, ~119 s |
| Host link | `ld64.lld` completed; only “does not support linking for platform iOS Simulator” warnings |
| Failing component | `x86sim tool ibtool` / `NativeResourceCompiler` |
| Failing input | `iOS/Base.lproj/Main.storyboard`, outlet `kkW-Bz-xKK` → `WjF-Bc-GuF` |
| Artifact | `campaign-06-netnewswire-evidence` (runs above) |
| Issue | [ios-linux/xtool#48](https://github.com/ios-linux/xtool/issues/48) — duplicate check performed (`#42` and `#16` are related but distinct) |

No screenshots, launch metrics, or feature results are claimed; none were produced.

---

## 5. Issue-filing decision

One issue filed, **not** in `p2pKit/fb3cbgcbnf`:
- `ios-linux/xtool#48` — x86sim `ibtool` rejects a valid storyboard outlet to a nested constraint.

Rubric check:
1. Reproduced twice, deterministically — ✅
2. Logs and exact storyboard source inspected — ✅
3. Application-side errors ruled out (same file compiles with Xcode; no app change) — ✅
4. Compared with Apple `ibtool` behavior — ✅
5. Responsible component identified (`x86sim ibtool`) — ✅
6. Duplicate check performed — ✅

No application-side or harness issue was filed in the campaign repository.

---

## 6. What would unblock the campaign

1. **Coordinator fix:** route outlets/actions whose destination is a constraint or subview nested inside a child view (build the storyboard `id_map` from the full object tree), or tolerate this outlet when the destination exists elsewhere. Then rerun:
   ```bash
   gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
     -f agent_branch=agent-06-netnewswire -f app_slug=06-netnewswire \
     -f script_relpath=apps/06-netnewswire/run-qualification.sh \
     -f phase=all -f mode=both -f provision_x86sim=true \
     -f fetch_ios_runtime=true -f extract_macos_sdk=false
   ```
2. The existing `run-qualification.sh` will then build the simulator app, run the 1x/2x UITA journey, and record launch/FPS/latency/CPU/RAM/stability evidence.

## 7. Read-only & confidentiality statement

No NetNewsWire source, app-owned build configuration, dependency, or Apple SDK/runtime file was modified. The disposable SDK copy was patched only for Linux tooling defaults; it is wiped by the runner. No secrets are present in this repository or report; the central workflow unsets them before invoking the script.
