# NetNewsWire — iOS Compatibility Qualification Report

**Agent:** 06 — NetNewsWire (independent, read-only)
**Application:** NetNewsWire (`Ranchero-Software/NetNewsWire`, MIT, public)
**Pinned revision:** `70d7fd2ff0be060d0dee5cc2a1caade89ada8827` (`main`, 2026-12-06)
**Platform baseline:** xtool `4af76c88…` (later CI build used for the run), x86sim `0b82626e…` (later `c598f900…`/`961f7826b…`), metal2vulkan `e6a538c6b`, ui-test-actions `eb4aa111…`, Xcode `27.2 / 27B52`, iOS Sim Runtime `24B8117`, `ubuntu-24.04` GitHub-hosted runners
**Execution:** authorized central runner `ios-linux/ios-linux-qualification`; application source unmodified
**Key runs:** [47792218355 — build ✅](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47792218355), [47799146110 — build+boot](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47799146110), [47979886661 — launch + first-run UI](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47979886661)
**Platform issues:** [#48 fixed & verified](https://github.com/ios-linux/xtool/issues/48#issuecomment-7505748766), [#84 open](https://github.com/ios-linux/xtool/issues/84)

---

## 1. Verdict summary

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | ✅ **PASS** | All 18 local SwiftPM packages built; the 163-file host compiled and linked; Debug sim, Release sim, and ARM64 iPhoneOS Release `.app`/`.ipa`/`.dSYM` were produced. |
| **Runtime (install / launch / first-run UI)** | ⚠️ **PARTIAL** | `.app` installs, launches, and its first-run sidebar is reachable in both 1x/2x boots. After the first-launch notification permission alert, the x86sim/UITA driver cannot dismiss or re-foreground the app (issue #84). |
| **Feature coverage** | ⚪ **NOT COMPLETED** | Feed add/read/search/theme persistence could not be driven because the app cannot be re-foregrounded after the system alert. |
| **Performance & stability (1x / 2x)** | ⚪ **NOT MEASURED** | No completed functional run; host RSS samples exist but are not a valid performance result. |
| **Overall** | ⚠️ **PARTIAL QUALIFICATION — BUILD PASS, RUNTIME BLOCKED BY SYSTEM-ALERT HANDLING** | The application itself is buildable and launchable; the remaining block is a Linux x86sim UI-backend interaction gap tracked as #84. |

NetNewsWire’s source and Xcode project were not modified. The build gap reported in #48 (`unroutable outlet` in `Main.storyboard`) was confirmed fixed by the coordinator and verified here.

---

## 2. Phase B — Build qualification: ✅ PASS

| Variant | Configuration / destination | Result | Time | Size |
|---|---|---|---|---|
| `debug-sim` | Debug, `arm64-apple-ios-simulator` | ✅ `.app` | 204 s | 49 MB |
| `release-sim` | Release, `arm64-apple-ios-simulator` | ✅ `.app` | 210 s | 45 MB |
| `release-device` | Release, `arm64-apple-ios` | ✅ unsigned `.ipa` + `.dSYM` | 284 s | 57 MB |

- `.ipa` SHA-256: `17ddc5b1188924283dc43acbac9c5e93c986863aef380ee7b76d71e44f2c3b53`
- Bundle verification passed: `Main.storyboardc`, `LaunchScreenPhone.storyboardc`, `LaunchScreenPad.storyboardc`, `Inspector.storyboardc`, `Assets.car`, `template.html`, `stylesheet.css`, `core.css`, `main.js`, `ContentRules.json`, `DefaultFeeds.opml`, `GlobalKeyboardShortcuts.plist`.
- Module graph: Swift Build `Build complete!` (827 steps, ~105–170 s) for all 20 products of the 18 local packages.
- Host: 163 Swift/ObjC sources compiled with Swift 6.4.3 (Swift 6 mode), linked by `ld64.lld`.
- Run link: [47792218355](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47792218355).

### Build-path work required by the Linux environment (harness-only, no app change)
1. **Swift Build dynamic products are 1 KB link stubs.** The harness archives the real per-target `.o` files into static framework archives and links them with `-all_load` (required for ObjC categories).
2. **`xcstringstool`** fails under Swift Build’s stripped environment; a local compiler emits UTF-16 `Localizable.strings` and generated-symbols stubs for `ActivityLog`.
3. **`tapi` is absent on Linux**; the disposable SDK copy disables intermediate text-based stub generation (same defaults x86sim applies).
4. **`rsvg-convert`** is required by `actool` for `.symbolset` SVGs; installed in the job.
5. **ObjC module maps** (`RSCoreObjC`, `RSDatabaseObjC`) are provided for compile-time lookup; their objects are folded into the parent archives.
6. **Swift 6.4 conformance isolation:** the host build omits `InferIsolatedConformances` and `-warnings-as-errors` to separate a compiler diagnostic change from the platform blocker. Documented build-fidelity deviation.
7. **Bridging header:** `-Xcc -I "iOS/UIKit Extensions"` so `SFSafariViewController+Extras.h` resolves.

The Xcode-only Share/Widget/Safari extensions and XCTest bundles remain outside the external v2 host manifest.

---

## 3. Phase C — Simulator install, launch, lifecycle: ⚠️ PARTIAL

- x86sim boots reached the home screen (`seq: 4941`, fast fidelity; 1x and 2x lanes).
- `app.install` verified the installed bundle; first launch reached NetNewsWire’s first-run sidebar (`Settings`/`Add` present) in both modes.
- Cold launch and session-open pass; the app is a real UIKit/WebKit process, not a stub.
- The first-launch `UNUserNotificationCenter` permission alert (`SBAlertItemWindow`) then blocks automation:
  - `alert.present` reports the alert; `alert.deny` returns success but does not dismiss it.
  - A coordinate tap on “Don’t Allow” dismisses the alert, but SpringBoard becomes frontmost and `app.foreground`/`app.launch`/home-icon tap do not re-foreground the app.
  - `x86sim logs` reports **no app crash**.
- Filed as [ios-linux/xtool#84](https://github.com/ios-linux/xtool/issues/84), with screenshots, tree snapshots and logs.
- Evidence: [run 47979886661](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47979886661) (`01-first-run.png`, `01b-after-alert.png`, `99-failure.png`, `screen.txt`, `app-logs.txt`, `uitest-report.json`).

## 4. Phase D — Functional UI / RSS: ⚪ NOT COMPLETED

The journey is implemented and ready, but cannot proceed past first-run alert handling:
- add local HTTP RSS/Atom feed (`fixtures/rss-server.py`),
- timeline and WebKit article rendering,
- star/unread state, search, settings/theme, background/foreground, terminate/relaunch persistence,
- OPML surface.

No feature result is claimed.

## 5. Phase E — Performance and stability: ⚪ NOT MEASURED

Host RSS sampling during the failed runs recorded medians ~14–16 MB and peaks ~0.8–2.1 GB for the process set; CPU counters were not produced by the driver. These are not accepted as performance results. FPS/latency/stability require a completed journey.

---

## 6. Issue decisions

| Issue | State | Note |
|---|---|---|
| [ios-linux/xtool#48](https://github.com/ios-linux/xtool/issues/48) — nested constraint outlet | **Fixed, verified** | `Main.storyboard` compiles on x86sim `c598f900…`/later; verification comment posted. |
| [ios-linux/xtool#84](https://github.com/ios-linux/xtool/issues/84) — SpringBoard notification alert lifecycle | **Open** | Blocks first-run functional automation; evidence and repro attached. |

No application-side defect was found. No issue was filed in `p2pKit/fb3cbgcbnf` (the confirmed blockers are platform-side).

---

## 7. Read-only & confidentiality statement

No NetNewsWire source, app-owned build configuration, dependency, or Apple SDK/runtime was modified. Generated `SecretKey.swift` and the qualifier probe exist only in throw-away build checkouts. The disposable SDK copy was patched only for Linux tooling defaults and is wiped by the runner. No secrets appear in this repository or report.
