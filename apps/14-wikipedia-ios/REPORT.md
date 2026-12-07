# Qualification Report — Wikipedia for iOS

| | |
|---|---|
| **Application** | [Wikipedia for iOS](https://github.com/wikimedia/wikipedia-ios) — official Wikimedia app |
| **Revision** | `b64bc6201c60bef3b4687aaae47d3f77185a5be1` (2026-12-04, `Merge pull request #6475 …`) |
| **Licence / access** | MIT (`LICENSE.txt`), public repository, no submodules (`.gitmodules` empty) |
| **Baseline** | `xtool 4af76c8807293861beb9fe948b781477ec3d35bf`, `x86sim 0b82626e615b3f3547b6d52e8d2c9a41e78e8391`, `metal2vulkan e6a538c6b`, `ui-test-actions eb4aa1116513de6228b23a599782a7a2c2e16f41`, Xcode `27.2 / 27B52`, runtime `24B8117`, `ubuntu-24.04` |
| **Mode** | strict read-only; no app source, dependency, SDK, or tool modification |
| **Branch** | `agent-14-wikipedia-ios` in `p2pKit/fb3cbgcbnf` |
| **Run** | [Actions run 47726772799](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726772799) |

---

## 1. Verdicts

| Area | Verdict | Basis |
|---|---|---|
| **Build** | 🔶 **BLOCKED — not evaluated** | two independent causes, both documented below: platform inputs missing (so no build executed) and a build-expression limitation that is provable from the pinned sources |
| **Runtime** | ⬜ **NOT EXECUTED** | requires a Phase B `.app`; no `.app` can be produced without the missing secrets, and the app target additionally cannot be expressed externally |
| **Feature** | ⬜ **NOT EXERCISED** | static inventory complete for all ten areas; no behavioural evidence |
| **Overall** | 🔶 **INCONCLUSIVE / BLOCKED** | no platform defect confirmed, therefore **no issue filed** |

Nothing in this report is a negative finding about the platform. A blocked
qualification is not a failed platform, and the report deliberately refuses to
convert "we could not build it" into "it does not work".

### 1.1 Cause A — platform inputs are not provisioned

`p2pKit/fb3cbgcbnf` has the registry **variable** but **neither required secret**:

```
$ gh secret list -R p2pKit/fb3cbgcbnf
(no output — no repository secrets exist)

$ gh variable list -R p2pKit/fb3cbgcbnf
QUALIFICATION_COMPONENT_REGISTRY_REF  ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642…b74c
```

The exact prerequisites, in the order the workflow needs them:

| Prerequisite | Kind | Why it is required |
|---|---|---|
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` | secret (age identity) | decrypts the sealed Xcode 27.2 store; without it there is no Darwin SDK, so **no** Swift/Obj-C compile for any Apple triple |
| `IOS_LINUX_GHCR_TOKEN` | secret (GitHub token with `read:packages` on `ios-linux`) | pulls `qualification-xtool-ci`, `qualification-x86sim-ci`, and the private `qualification-xcode-27.2-27b52-arm64` image |

Both are private: an anonymous pull of the pinned xtool image manifest returns
**HTTP 403** (probe recorded in the preflight job summary), so this is not a
transient or permission-format problem — the images require a token and the store
requires the identity.

Consequences, as recorded by the run:

* `Preflight / platform inputs` — **success**, and explicitly reported
  `platform_inputs=false`.
* `Phase B / SwiftPM build` — **skipped** (`if: platform_inputs == 'true'`).
* `Phase B / external manifest probe` — **skipped** (same guard).
* `Phase C–E / runtime` — **skipped**.
* `Phase A / pinned inventory` — **success**, artefacts uploaded.

### 1.2 Cause B — the app target is not expressible by the pinned toolchain

This is independent of the missing secrets and would still hold with them present.
`BUILD-AUDIT.md` carries the full evidence; the four decisive items are:

1. **A macOS-host build phase inside the linked framework.**
   `project.pbxproj:9077` gives the `WMF` target a shell phase that runs
   `scripts/sync_localizations.sh`, whose line 25 is
   `xcrun --sdk macosx swiftc …`. `xcrun` does not exist on Linux, and this needs
   the *macOS* SDK rather than the iOS SDK the store provides.
2. **The Objective-C core is a modular framework, not loose files.**
   `Wikipedia/Code/Wikipedia-Bridging-Header.h:1` is `#import <WMF/WMF.h>`
   ("without this, compilation fails with Abort trap: 6") and 73 `.m` files import
   `<WMF/…>`. The pinned external manifest can only build one source tree
   (`host.sources`, explicit list) and can only obtain frameworks from Gradle or a
   prebuilt `.xcframework` — it cannot build `WMF` from its 165 `.m` files.
3. **Xcode-only resource compilers.**
   `Sources/PackLib/NativeResourceCompiler.swift` handles exactly `.xcassets`,
   `.storyboard`, `.strings`. The bundle needs 52 `.xib`, 8 `.xcdatamodeld`,
   1 `.xcmappingmodel`, 120 `.stringsdict`, 3 Icon Composer `.icon` bundles and a
   Messages `.stickerpack`; `iconPath` in `xtool.yml` is documented as a PNG, and
   the app names `wikipedia-app-icon` (a `folder.iconcomposer.icon`).
4. **Extensions must be SwiftPM products.**
   `Documentation/xtool.docc/Appex.md` requires
   `extensions: [{product: …, infoPath: …}]` over SwiftPM products. The app's four
   extensions are Xcode targets with their own plists, entitlements and XIBs; the
   sticker pack has no SwiftPM representation.

Because workarounds would require editing application sources or weakening the
project file, the honest conclusion is a **build-expression block**, not a
platform bug.

---

## 2. What was executed, and what it produced

### Phase A — source & feature inspection: **complete**

Run [47726772799](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726772799)
`Phase A / pinned inventory` (12 s) cloned the pinned SHA read-only, verified a
clean tree, and produced `qualify-14-phase-a`:

| Artefact | Purpose |
|---|---|
| `inventory.json` | machine-readable inventory of the pinned checkout |
| `host-manifest-preview.yml` | the 889-file external manifest the app probe would use |
| `host-source-count.txt`, `host-manifest-head.txt` | manifest shape checks |

The CI numbers match the local inspection exactly, which is the strongest
available assurance that the audit is about the pinned revision:

```
commit            b64bc6201c60bef3b4687aaae47d3f77185a5be1
swift             1670 files / 274,335 LOC
objective-c       165 .m + 174 .h / 28,303 LOC
xcode targets     12 (3 apps, 1 framework, 4 extensions, 2 test bundles, 2 tools)
resources         17 storyboards, 52 xibs, 5 xcassets, 3 .icon,
                  8 .xcdatamodeld, 1 .xcmappingmodel, 120 .stringsdict
localisation      117 package .lproj + 165 app .lproj, 358 languages, 26 zh variants
packages          4 local Package.swift, 6 pinned remote deps (2 binary)
```

### Phases B–E — **not executed**

`platform-build`, `app-host-probe` and `runtime` were skipped by their guards.
No `.app`, `.ipa`, `.dSYM`, XCTest result, screenshot, or UITA snapshot exists for
this application, and none is claimed.

---

## 3. What is ready to run the moment the secrets exist

Everything below is committed and wired; the workflow needs only the two secrets
(and, for the app target, an upstream fix or an explicit relaxation of the
read-only rule).

### 3.1 Testable slice that does not need the app target — the four real packages

`apps/14-wikipedia-ios/manifest/` is an external wrapper package (no app logic,
no edits to the app) whose only dependency edges are
`.package(path: "../../../app-src/WMFData")`,
`WMFComponents`, `WMFLocalizations`. It builds and links:

| Package | Swift files | Exercised at runtime by |
|---|---|---|
| `WMFData` (data layer, Core Data store, services) | 186 | harness probes |
| `WMFComponents` (SwiftUI/UIKit components) | 369 | harness UI |
| `WMFLocalizations` (117 `.lproj`) | resources | bundle probe |
| `WMFTestKitchen` (test support) | — | `WMFData` dependency |

That is 555 application Swift files compiled with the pinned Linux toolchain and
`Swift 6.4.3`, including `@MainActor` default isolation (Swift 6.2 feature),
`SDWebImage` and the binary `RiveRuntime` dependency — a real, non-trivial
SwiftPM/Linux exercise.

### 3.2 Harness runtime probes (no assertions weakened)

`manifest/Sources/WikipediaQualification/QualificationApp.swift` renders one
accessibility element per probe and reports `PASS / FAIL / INFO` in its label:

| Probe | What it establishes |
|---|---|
| `WMFData` / `WMFComponents` modules | packages linked into a running iOS app |
| Nested resource bundles | SwiftPM `.bundle` layout on this platform |
| Compiled asset catalog | whether `Assets.car` exists in the built bundle |
| **Core Data compiled model** | whether a `.xcdatamodeld` becomes a loadable `.momd` without `momc` |
| Localization bundles | 117 `.lproj` reach the runtime and are enumerable |
| `SDWebImage`, Rive | binary dependencies resolve classes at runtime |
| UIKit controller, Dynamic Type | layout and font metrics work |
| RTL row (Arabic + Hebrew) | RTL text shaping and mirrored layout |

### 3.3 ui-test-actions scenarios

`uitest/qualify_wikipedia.py` drives the pinned session through
`agent.py` using the documented contract (`tree.snapshot`, `element.click`,
`element.set_value`, `app.metrics`, `device.release`, …). Phases:

| Phase | Coverage |
|---|---|
| `harness` | every probe row, RTL rows, screenshot, app metrics |
| `main` | onboarding/home presence, search → article, WebKit/document nodes, contents control, labelled-node ratio |
| `rtl` | RTL language links, RTL-script strings in the live tree |
| `theme` | screenshot + metrics per theme (`default`, `sepia`, `dark`, `black`) |
| `offline` | Saved tab, saved article presence, app status |

`uitest/in-session-driver.sh` detaches from the action's `launch:` step, waits for
`connection.json`, runs each phase, and releases the session so the action step
can finish — the only pattern that works with a composite action that holds the
job open.

### 3.4 The app-manifest experiment

`audit/generate_host_manifest.py` enumerates **889** sources (763 Swift, 126 Obj-C;
889 files including 2 asset catalogs, 16 storyboards, 394 `.strings`) across
`Wikipedia/` and `WMF Framework/`, writes an `xtool.yml` v2 `host:` manifest, and
`app-host-probe` runs `xtool dev build --triple arm64-apple-ios-simulator` on it
with `continue-on-error`. The build log is the evidence of exactly where
expression stops — produced by the toolchain rather than asserted by the auditor.

---

## 4. Feature coverage (static)

Complete inventory with paths in `FEATURE-INVENTORY.md`. Summary of what a future
app-level run must cover, and why each area is non-trivial:

| Area | Volume | Hard part |
|---|---|---|
| Swift ⇄ Obj-C interop | 165 `.m`, 48-line bridging header, modular `WMF` | modular framework + Core Data from Obj-C |
| Native UI | 834 app files, 17 storyboards, 52 XIBs, 4 themes | storyboard/XIB compilation on Linux |
| WebKit/PCS rendering | 24 WebKit files, `WKURLSchemeHandler`, JS bridge | PCS HTML + custom scheme + offline cache |
| Networking | `WMFData` services + 8 fetchers, custom `URLCache` | ETag/offline fallbacks |
| Multilingual | 358 languages, 26 zh variants, 282 `.lproj` | variant selection, Accept-Language |
| RTL | RTL scheme, 5 RTL localisations, `Hebrew (Sepia)` test config | mirrored layout inside web content |
| Search | 98 search-related files, semantic search | results + language bar + instrumentation |
| Images | SDWebImage, galleries, FLAnimatedImage | GIF decode, cache DB |
| Offline reading | reading lists + article cache + `fetch`/`processing` background modes | Core Data + `URLCache` interplay |
| Accessibility | 159 files, Dynamic Type, web a11y injection | labelled ratio inside `WKWebView` |

The UI test plan already defines `English (Light)`, `English (Light, E2E)`,
`Hebrew (Sepia)`, `German (Dark)`, `Vietnamese (Black)` — the exact axes
(language, RTL, theme, HTTP profile) a runtime qualification should reuse.

---

## 5. Issue filing determination

**No issue filed.** The rubric in `BASELINE.md` §6 requires all six criteria, and
criteria 1 (reliably reproduced), 3 (application/harness errors ruled out) and 5
(responsible component identified) cannot be satisfied: nothing was built,
launched, or observed, and the one clear block is a documented capability boundary
of the external manifest format plus an application-owned macOS build phase — not
a defect in `xtool`, `x86sim`, `metal2vulkan`, or `ui-test-actions`.

`gh issue list -R p2pKit/fb3cbgcbnf` was checked; no issue was opened by this
agent, and none of the observations above duplicates an existing report at the time
of writing.

---

## 6. Reproduction

```bash
# Phase A (no secrets required) — already green on the pinned SHA
gh workflow run qualify-14-wikipedia-ios.yml -R p2pKit/fb3cbgcbnf --ref agent-14-wikipedia-ios

# Phase B–E, once the two secrets exist
gh secret set QUALIFICATION_COMPONENT_AGE_IDENTITY -R p2pKit/fb3cbgcbnf < age-identity.txt
gh secret set IOS_LINUX_GHCR_TOKEN -R p2pKit/fb3cbgcbnf --body "$(gh auth token)"
gh workflow run qualify-14-wikipedia-ios.yml -R p2pKit/fb3cbgcbnf \
  --ref agent-14-wikipedia-ios -f fidelity=fast -f phases=harness,rtl,theme
gh workflow run qualify-14-wikipedia-ios.yml -R p2pKit/fb3cbgcbnf \
  --ref agent-14-wikipedia-ios -f fidelity=high -f phases=harness
```

Local, read-only re-derivation of every number in this report:

```bash
python3 apps/14-wikipedia-ios/audit/inventory.py <app-checkout> inventory.json
python3 apps/14-wikipedia-ios/audit/generate_host_manifest.py <app-checkout> host.yml --manifest-root .
```

---

## 7. Limitations of this report

* No runtime behaviour of Wikipedia for iOS was observed; every statement about
  behaviour is a static reading of the pinned source.
* The build-expression block is proven from the pinned `xtool` sources and the
  project file, not from a failed CI log, because CI could not reach the SDK. It is
  therefore labelled *blocked*, not *broken*.
* The package harness exercises the application's real packages but not its app
  target, storyboards, PWA/web content, or extensions.
* `metal2vulkan` rendering fidelity, WebKit-over-`x86sim` behaviour, and the Linux
  iOS Simulator "Implemented & Unit-Tested" status in `ui-test-actions` remain
  unverified for this application.
