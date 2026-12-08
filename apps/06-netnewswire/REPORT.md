# NetNewsWire — iOS Compatibility Qualification Report

**Agent:** 06 — NetNewsWire (independent, read-only)
**Application:** NetNewsWire (`Ranchero-Software/NetNewsWire`, MIT, public)
**Pinned revision:** `70d7fd2ff0be060d0dee5cc2a1caade89ada8827`
**Platform:** xtool `4af76c88…` baseline (latest CI build used), x86sim `0b82626e…` → `c598f900…`/`961f7826b…`/`a426d4fe…`, metal2vulkan `e6a538c6b`, ui-test-actions `eb4aa111…`, Xcode `27.2 / 27B52`, iOS Runtime `24B8117`, `ubuntu-24.04`
**Runs:** [build ✅ 47792218355](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47792218355) · [console/main_ios fix 48005991442](https://github.com/ios-linux/ios-linux-qualification/actions/runs/48005991442) · [functional 48042357811](https://github.com/ios-linux/ios-linux-qualification/actions/runs/48042357811)

---

## 1. Verdict summary

| Dimension | Verdict | Basis |
|---|---|---|
| **Build** | ✅ **PASS** | Debug sim, Release sim, ARM64 device `.app`/`.ipa`/`.dSYM` produced; 18 packages / 20 products; 163 host sources compiled and linked. |
| **Runtime** | ✅ **PASS** (install / launch / first-run / relaunch) | App installs, launches, survives 20 s console capture, reaches first-run UI, and relaunches. |
| **Features** | ⚠️ **PARTIAL** | Feed add, timeline parsing, star, feed persistence, starred persistence pass. WebKit AX text, mark-unread, search, settings, background/foreground, OPML and stability did not pass. |
| **Performance** | ⚪ **NOT MEASURED** | Stability cycles failed, so no valid 1x/2x metrics are claimed. |
| **Overall** | ⚠️ **PARTIAL QUALIFICATION — BUILD + CORE RUNTIME PASS, FEATURE COVERAGE PARTIAL** | Core app lifecycle is qualified; several UI interactions remain incomplete in the automated journey. |

---

## 2. Build qualification: ✅ PASS

| Variant | Result | Time | Size |
|---|---|---|---|
| Debug simulator `.app` | ✅ | 204 s | 49 MB |
| Release simulator `.app` | ✅ | 210 s | 45 MB |
| Release device `.ipa` + `.dSYM` | ✅ | 284 s | 57 MB |

- IPA SHA-256: `17ddc5b1188924283dc43acbac9c5e93c986863aef380ee7b76d71e44f2c3b53`
- Bundle verified: `Main.storyboardc`, both launch storyboards, `Inspector.storyboardc`, `Assets.car`, `main.js`, `main_ios.js`, `newsfoot.js`, `core.css`, `stylesheet.css`, `template.html`, `page.html`, `ContentRules.json`, `DefaultFeeds.opml`, keyboard plists, 10 `.nnwtheme` packages.
- Modules: `Build complete!` 827 steps; host linked by `ld64.lld`.

### Harness workarounds (no app source change)
Swift Build’s 1 KB dynamic-product stubs → static archives from real target objects + `-all_load`; local `xcstringstool`; SDK text-stub disablement; `rsvg-convert`; ObjC module maps; `iOS/UIKit Extensions` header path; host compile omits `InferIsolatedConformances`/`-warnings-as-errors` (documented deviation).

### Root-cause fix found during runtime
The first launch crashed 5–7 s in because the external manifest omitted **`iOS/Resources/main_ios.js`** (also `page.html`, `Thanks.rtf`, `PrivacyInfo.xcprivacy`). `WebViewConfiguration.articleScripts` force-unwraps that bundle URL. After staging those files, the app stays alive (20 s `x86sim launch --console` ends by timeout, not crash) and reaches the first-run UI. This was a **harness packaging omission**, not a platform defect; [#84](https://github.com/ios-linux/xtool/issues/84) was corrected and closed accordingly.

## 3. Runtime qualification: ✅ PASS (core lifecycle)

- `app.install` verified the bundle; cold launch reaches the first-run sidebar.
- `x86sim launch --console` stays attached for the full 20 s timeout; no crash report, no fatal stderr.
- Termination/relaunch works; the added feed and starred state survive relaunch.
- Evidence: [48005991442](https://github.com/ios-linux/ios-linux-qualification/actions/runs/48005991442), [48042357811](https://github.com/ios-linux/ios-linux-qualification/actions/runs/48042357811).

## 4. Functional results (1x)

| Check | Result |
|---|---|
| Add local HTTP RSS feed | ✅ pass |
| Feed timeline lists parsed articles | ✅ pass |
| Star article | ✅ pass |
| Feed persists across relaunch | ✅ pass |
| Starred state persists across relaunch | ✅ pass |
| WebKit article text in AX tree | ⚠️ blocked (WKWebView content not exposed; screenshot only) |
| Mark unread | ❌ fail |
| Timeline search | ❌ fail (`422 element_not_actionable`) |
| Settings screen | ❌ fail (toolbar item not found after returning) |
| Background/foreground | ❌ fail (`404 element_not_found`) |
| OPML import/export surface | ⚠️ blocked |
| Stability cycles | ❌ fail |

Evidence: `runtime/1x/uitest-report.json`, screenshots, `x86sim-console.log`, `app-logs.txt` in artifact `campaign-06-netnewswire-evidence` for [48042357811](https://github.com/ios-linux/ios-linux-qualification/actions/runs/48042357811).

## 5. Issues

- [#48](https://github.com/ios-linux/xtool/issues/48) — `Main.storyboard` nested-constraint outlet: **fixed and verified** (comment posted).
- [#84](https://github.com/ios-linux/xtool/issues/84) — originally filed as a SpringBoard alert lifecycle bug; **corrected and closed** after console capture proved the cause was the missing `main_ios.js` in the external manifest.

No application-side defect was found.

## 6. Read-only statement

No NetNewsWire source, app-owned build configuration, dependency, or Apple SDK/runtime was modified. Generated `SecretKey.swift` and the qualifier probe exist only in throw-away build checkouts. The disposable SDK copy was patched only for Linux tooling defaults and is wiped by the runner.
