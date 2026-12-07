# Home Assistant for Apple Platforms — Compatibility Qualification Report

**Agent:** 13 — Home Assistant for Apple Platforms (independent, strictly read-only)
**Application:** Home Assistant for Apple Platforms · `https://github.com/home-assistant/iOS`
**Pinned revision:** `84edcaad60d8507ff41fc28b2f40649eeccb5d72` · `main` · 2026-12-04 · Apache-2.0 · public
**App version in tree:** `2026.12.1` (`CURRENT_PROJECT_VERSION 2026`)
**Platform baseline:** `xtool 01c30fb46` / `x86sim ab4f73675` (current pinned campaign runner; earlier runs used `xtool 4af76c88` / `x86sim 0b82626e6`) · Xcode `27.2 / 27B52` store · iOS runtime `24B8117` · `ubuntu-24.04`
**Execution:** authorized central runner `ios-linux/ios-linux-qualification/.github/workflows/campaign-14app-runner.yml` @ `f3e10bc`
**Central branch:** `agent-13-home-assistant-ios` in `p2pKit/fb3cbgcbnf`

---

## 1. Verdict summary

| Dimension | Verdict | Measured basis |
|---|---|---|
| **Build — Debug simulator** | 🔴 **FAILS — new platform blocker in `actool` (issue #4)** | watchOS pruning works (verified), then asset-tag discovery runs the cached SweetPad `actool --print-asset-tag-combinations` under `env -i` and gets `error: --compile is required`. Build stops before app compilation. |
| **Build — watchOS companion** | ✅ **RESOLVED by platform** | `x86sim ab4f73675` prunes `watchapp`/`watchkit-extension` targets and `Embed Watch Content` when no WatchOS SDK is installed (`xcodebuild: pruning watchOS companion target dependencies … (restored after build)`; zero `watchos` errors). No app-source edits. |
| **Build — codegen (latent)** | 🟠 **Still expected to fail once `actool` is fixed** | The `Codegen` aggregate target's `Run SwiftGen` phase builds SwiftGen for the Linux host; `import AppKit` cannot resolve. Reached earlier via `Shared-iOS` (run 47730903292). |
| **Build — Release sim / device `.ipa`+`.dSYM` / unit tests** | ⚪ **Not reached** | Downstream of `App-Debug`. |
| **Runtime (install/launch/lifecycle), UITA, 1x/2x** | ⚪ **Not executed** | No `.app`; nothing fabricated. Runtime dispatch is pointless until a build exists. |
| **Feature coverage** | ⚪ **Not testable** | Inventory complete; isolated-HA + UITA harness ready. |
| **Overall** | 🔴 **NOT QUALIFIED — build blocked by a confirmed platform `actool` defect** | Issue [#4](https://github.com/p2pKit/fb3cbgcbnf/issues/4) is a genuine platform defect. The remaining codegen issue is app-side. |

Progress since the previous report: the watchOS blocker is **gone** (platform fix
verified); the build now advances to asset-tag discovery and stops there.

---

## 2. Runs (all on the authorized central runner)

| # | Run | Toolchain | Result |
|---|---|---|---|
| 1 | [47727414833](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727414833) | `4af76c88` / `0b82626e6` | watchOS SDK missing |
| 2 | [47727472462](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727472462) | same | full-SDK attempt: store has no WatchOS |
| 3 | [47729569509](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729569509) | same | store platform listing confirmed |
| 4 | [47730903292](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730903292) | same | `Shared-iOS` → SwiftGen/AppKit; `Widgets` → watchOS |
| 5 | [47887505955](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47887505955) | **`01c30fb46` / `ab4f73675`** | **watchOS pruned ✅; `actool` asset-tag failure ❌** |

Run 5 leg ledger (`evidence/2026-12-07/SUMMARY-run47887505955.md`):

| Leg | Status | Seconds |
|---|---|---|
| clone / pin / xcodebuild / list / resolve | passed | ~14 total |
| build-debug-configured (as shipped) | failed (65) | 84 |
| build-debug-override (compile-only) | **failed (65)** | 55 — actool |
| build-release-sim | skipped | — |
| build-device-release | failed (65) | 56 — actool |

The watchOS pruning line appears once, early, and the build proceeds further than
in every previous run.

---

## 3. Current blocker — `actool --print-asset-tag-combinations` (platform, issue #4)

```
ExecuteExternalTool …/SweetPad/Tools/3632f8cded8ad021/actool \
  --print-asset-tag-combinations --output-format xml1 \
  …/AppIcon.icon …/AppIcon.dev.icon …/Assets.xcassets …/Colors.xcassets …/SharedAssets.xcassets

error: Failed to read asset tags: … env -i …/actool --print-asset-tag-combinations … exited with status 1
/* com.apple.actool.errors */
: error: --compile is required
```

Facts established from the log and the pinned source:

- The failing binary is the **cached SweetPad tool inside DerivedData**, invoked
  with `env -i`, so environment overrides cannot reach it; only in-place
  replacement of that file can.
- `ab4f73675` implements `replace_sweetpad_cached_actool` and scans the build
  request for `SweetPad/Tools/` paths, but this directory was still using the
  original tool.
- Inputs include Xcode 26 **`.icon` folder** assets (`AppIcon.icon`,
  `AppIcon.dev.icon`); if the Linux `actool` demands `--compile` for those, that
  is an independent tool gap.
- Filed with repro, expected/actual, source references and impact:
  https://github.com/p2pKit/fb3cbgcbnf/issues/4 (severity high for this app,
  confidence high on the failure, medium on which of the two causes dominates).

---

## 4. Resolved blocker — watchOS companion targets

The project unconditionally embeds `WatchApp` (`project.pbxproj:579-587`,
`:761`), and the pinned store has no `WatchOS.platform`. `x86sim ab4f73675`
prunes those targets and the `Embed Watch Content` phase when the SDK is absent
and restores the project afterwards. Run 5 confirms this: no `watchos` errors and
the build proceeds to resource processing. **No app-source edit was made.**

## 5. Latent blocker — `Run SwiftGen` needs a macOS host

`Shared-iOS` (run 4) compiled the 61-target graph and Swift packages, then failed
in `Codegen`'s `Run SwiftGen` phase: `swift run` builds SwiftGen for
`x86_64-unknown-linux-gnu`, and `ColorsCLRFileParser.swift:7` imports AppKit.
`BuildTools/Package.swift:7` declares `platforms: [.macOS(.v12)]`. The App scheme
depends on `Codegen` through `Shared-iOS`, so this will block the build once
`actool` is fixed, unless upstream makes codegen conditional or ships outputs
under the case-exact path the phase declares (`Sources/Shared/Resources/SwiftGen/`
vs the committed `Swiftgen/`). This is app-side, not a platform defect.

---

## 6. Runtime / features / performance

No `.app` exists, so Phases C–E remain **not executed**. The driver's runtime
section, `uitests/qualify_home_assistant.py`, `scripts/ha-isolated-instance.sh`
and `scripts/ha-assert.py` are committed and will run unchanged when a build
exists. `fetch_ios_runtime=true` was deliberately not dispatched: it would spend
~30–40 minutes preparing a runtime for an artifact that cannot be produced yet.

---

## 7. Issues filed

| Issue | Component | Status |
|---|---|---|
| [#4](https://github.com/p2pKit/fb3cbgcbnf/issues/4) | `x86sim` actool / #55 cache override | **open — current build blocker** |
| [#1](https://github.com/p2pKit/fb3cbgcbnf/issues/1) | `x86sim` `xcodebuild -target` ignored | open — secondary, workaround via schemes |

Not filed (not platform defects): the missing WatchOS platform in the store
(now mitigated by pruning) and the SwiftGen/AppKit host requirement (app-side).

---

## 8. Reproduce

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-13-home-assistant-ios \
  -f app_slug=13-home-assistant-ios \
  -f script_relpath=apps/13-home-assistant-ios/run-qualification.sh \
  -f phase=build -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=false -f extract_macos_sdk=false
```

## 9. Honesty statement

No application source, build configuration, dependency, platform component or
Apple SDK was modified. No local build, test or simulator was run. Every quoted
failure comes from a linked run log; sanitized excerpts are in
`evidence/2026-12-07/`.
