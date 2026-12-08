# Agent 06 — NetNewsWire · Checkpoint

**Status:** Phase A complete. **Phase B PASS. Phase C PASS (core lifecycle). Phase D partial. Phase E not measured.**
**App revision:** `70d7fd2ff0be060d0dee5cc2a1caade89ada8827`
**Central branch:** `agent-06-netnewswire`

## Phase ledger

| Phase | State | Evidence |
|---|---|---|
| A — inspection / manifest / fixtures / UITA | ✅ complete | `SOURCE.md`, `FEATURES.md`, manifests, probe, fixtures, journey |
| B — Debug simulator `.app` | ✅ PASS | 204 s, 49 MB |
| B — Release simulator `.app` | ✅ PASS | 210 s, 45 MB |
| B — ARM64 device `.ipa` + `.dSYM` | ✅ PASS | 284 s, 57 MB; IPA SHA-256 `17ddc5b1…` |
| B — Module unit tests | ⛔ not executable | xtool v2 does not emit XCTest bundles for x86sim |
| C — Boot / install / cold launch | ✅ PASS | first-run sidebar; console launch stays alive 20 s; no crash |
| C — Relaunch / persistence | ✅ PASS | feed and starred state survive relaunch |
| D — Functional UI | ⚠️ PARTIAL | feed add/timeline/star pass; WebKit AX blocked; unread/search/settings/background/OPML/stability fail |
| E — Performance 1x/2x | ⚪ not measured | stability cycles failed |

## Key runs

- Build PASS: https://github.com/ios-linux/ios-linux-qualification/actions/runs/47792218355
- Console/main_ios fix: https://github.com/ios-linux/ios-linux-qualification/actions/runs/48005991442
- Functional partial: https://github.com/ios-linux/ios-linux-qualification/actions/runs/48042357811

## Root causes resolved

1. **#48** `Main.storyboard` nested-constraint outlet — fixed by x86sim; verified and commented.
2. **#84** 5–7 s launch exits — not a SpringBoard alert bug. The external manifest omitted `iOS/Resources/main_ios.js` (plus `page.html`, `Thanks.rtf`, `PrivacyInfo.xcprivacy`); `WebViewConfiguration.articleScripts` force-unwrapped it. After staging, the app stays alive. Issue corrected and closed as harness packaging.

## Remaining functional gaps

`mark unread` label transition, search field `element_not_actionable`, settings toolbar lookup after article navigation, background/foreground element wait, OPML picker, and stability loop. These are journey/selector issues, not build/runtime failures.

## Build workarounds (harness only)

Static archives from Swift Build target objects + `-all_load`; local `xcstringstool`; SDK text-stub disablement; `rsvg-convert`; ObjC module maps; `iOS/UIKit Extensions` header path; no `InferIsolatedConformances`/`-warnings-as-errors` on host compile.
