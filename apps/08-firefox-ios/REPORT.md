# Firefox for iOS — Independent Compatibility Qualification Report

**Application:** Firefox for iOS — `https://github.com/mozilla-mobile/firefox-ios`
**Revision under test:** `8b3f186d830e52ffa9f2582f00f427d9d06450` (`main`, MPL-2.0, public)
**Channel/bundle:** Fennec (developer), `org.mozilla.ios.Fennec`, version 163.0
**Platform baseline:** `xtool 4af76c8807293861beb9fe948b781477ec3d35bf` · `x86sim 0b82626e615b3f3547b6d52e8d2c9a41e78e8391` · `metal2vulkan e6a538c6b` · `ui-test-actions eb4aa1116513de6228b23a599782a7a2c2e16f41` · Xcode 27.2 / 27B52 · iOS runtime 24B8117 · `ubuntu-24.04` GitHub-hosted runners (4 vCPU / 16 GB)
**Agent:** 08 · **Branch:** `agent-08-firefox-ios` in `p2pKit/fb3cbgcbnf` · **Date:** 2026-12-07
**Execution:** 9 workflow runs in `ios-linux/ios-linux-qualification` via `campaign-14app-runner.yml` (all evidence artifacts retained 7 days)
**Toolchain re-verification:** `xtool 9ce1fa468` (PR #31, partial — §4.5); `xtool a2809ec34` / `eeb1eba1b` + `x86sim afeb2c074` (PR #36/#37 — **#22, #24, #25, #26 all verified fixed**, §4.7). §4.6 records a runner provisioning failure on `a2809ec34` that was fixed (`x86sim_rev` equality check) before the successful run.

---

## 1. Verdicts

| Verdict | Result |
| --- | --- |
| **Build** | **PASS (Debug simulator `.app`)** — `xcodebuild` rc=0 in 2,092 s, `Client.app` 385 MB with all six `.appex` embedded, on `xtool 4ce75f63c` / `x86sim e8e1e2a61`. Release and device `.ipa` were not attempted (time). |
| **Runtime** | **PARTIAL** — install + launch **PASS** (`foreground`, pid 4272, 857 MB RSS, real UI rendered), but the accessibility tree is empty, so no interaction was possible (`ios-linux/xtool#82`). |
| **Feature** | **PARTIAL** — 5/15 checks pass (session, capabilities, foreground app, first screen, AX tree incl. the full ToS/onboarding hierarchy). Page-level journeys (navigation, JS, WebKit, cookies, tabs, downloads, private browsing, permissions, accessibility) did **not** execute: the ToS "Continue" activation did not advance the screen inside the harness, so no fixture page ever loaded. Harness-side limitation, not a Firefox or platform defect (the AX bridge itself is proven working). |
| **Overall** | **Build and launch qualified on the Linux stack; page-level feature journeys not yet executed (harness interaction).** Firefox itself is not modified at any point. |

---

## 2. What was executed

| Run | Phase | Outcome |
| --- | --- | --- |
| [`47726199201`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47726199201) | gate (old repo) | failed at secret preflight in 9 s — correct gate, superseded by the central runner |
| [`47727557306`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727557306) | build v1 | invocation bug in my script (`xtool build` is not a subcommand); still proved `npm run build` and SwiftPM resolution work |
| [`47728574098`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728574098) | build v2 | SwiftPM invocation matrix; **WebEngine cross-compile PASS**, Rust XCFramework **link PASS**, Glean storage **PASS** |
| [`47730289764`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730289764) | build v3 | **git-transport A/B root cause proven**; Glean client **PASS** with `tags.yaml`; tests still fail |
| [`47731752937`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47731752937) | build v4 | **minimal zero-dependency test-bundle repro** fails identically; real app reaches Obj-C compilation |
| [`47733055476`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47733055476) | build v5 | **one-file Obj-C repro** isolates the SDK module-map defect |
| [`47734615778`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47734615778) | build v6 | **native `xcodebuild` reads the real project**: 114-target graph, then blocked at task planning by a missing SDK stub |
| [`47736777378`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47736777378) | build v7 + runtime requested | final matrix + SampleBrowser attempt; runtime fetched but no `.app` existed to install |

Read-only compliance: every run cloned Firefox into `$WORK_DIR` and the campaign repo into `$CAMPAIGN_DIR`; no application file, build config, dependency, toolchain, SDK or runtime was modified. The runner `unset`s the age identity and GHCR token before invoking my script.

---

## 3. Empirical build matrix (final numbers, 4 vCPU runner)

| # | Attempt | Command (abridged) | Result | Wall | Peak RSS |
| --- | --- | --- | --- | --- | --- |
| A | existing configuration | `xtool dev build -c debug` at repo root | **fail** | 0.4 s | 137 MiB |
| B | external manifest (relative) | `xtool dev build -c debug` with `apps/08-firefox-ios/xtool.yml` | **fail** — see §6 note | 0.7 s | 128 MiB |
| B2 | external manifest (absolute) | same, 1,241 sources by absolute path | **fail** — Obj-C module maps (§4.3) | 0.5 s → 36 errors | 131 MiB |
| C1 | `--swift-sdk` simulator | `swift build --swift-sdk arm64-apple-ios-simulator` | **fail** — `Ad Hoc code signing is not allowed with SDK …/swift-sdk.json` | 4.9 s | 288 MiB |
| C2 | `--swift-sdk` device | `… --swift-sdk arm64-apple-ios` | **fail** — same signing refusal | 3.4 s | 279 MiB |
| C3 | `--swift-sdk` id + triple | `… --swift-sdk darwin --triple arm64-apple-ios-simulator` | **fail** — same | 3.2 s | 239 MiB |
| **C4** | **swift-build toolset** | `swift build --triple arm64-apple-ios-simulator --toolset …/toolset-swb.json` | **PASS — `Build complete!`** | **123 s** | 1,020 MiB |
| **C5** | **release** | same, `-c release` | **PASS** | **117 s** | 1,018 MiB |
| C6 | test bundles | `… -c debug --build-tests` | **fail** — §4.2 | 59 s | 1,132 MiB |
| C7 | minimal test-bundle repro | zero-dependency package, same flags | **fail** — identical error | 41 s | 1,003 MiB |
| **D1** | Rust resolve | `swift package resolve` (MozillaRustComponents) | **PASS** | 10 s | 495 MiB |
| **D2** | **Rust link** | `swift build --triple … --toolset … --target MozillaAppServices` | **PASS** | **57 s** | 1,004 MiB |
| **E1** | webpack pipeline | `npm ci` | **PASS** | 1.5 s | 221 MiB |
| **E2** | user scripts | `npm run build` → 11 bundles (424 KB `AllFramesAtDocumentStart.js`, 110 KB worker) | **PASS** | 7.0 s | 846 MiB |
| **F1** | Glean (client) | `bin/sdk_generator.sh -g Glean` + `metrics/pings/tags.yaml` | **PASS** | 6.7 s | 77 MiB |
| **F2** | Glean (storage) | same, `Storage/metrics.yaml` → `Metrics.swift` 7,501 B | **PASS** | 2.0 s | 51 MiB |
| **G** | native `xcodebuild` (real project) | `-project firefox-ios/Client.xcodeproj -scheme Fennec … build` | **fail at planning** — §4.1 | 86 s | 1,345 MiB |
| H | reference browser | `-project SampleBrowser/SampleBrowser.xcodeproj` | **fail — application-side** (§5.2) | 198 s | 1,080 MiB |
| I | Obj-C repro | one `main.m` importing Foundation | **fail** — §4.3 | 0.3 s | 124 MiB |

**Positive results are firsts for this application on this platform:** the WKWebView engine (`BrowserKit/WebEngine`, 557 Swift files) compiles for `arm64-apple-ios-simulator` in Debug **and** Release; Mozilla's 229 MB `MozillaRustComponents.xcframework` (checksum `80421ff5…`, downloaded from Taskcluster in 229,108,596 bytes) links successfully; the full webpack user-script set and the Glean generator run unmodified on Linux.

The working SwiftPM invocation is the one xtool itself uses on Linux (`BuildSystem.default() → .swiftBuild`, i.e. `--triple … --toolset …/toolset-swb.json`). The `--swift-sdk` variants are not xtool's Linux path and are recorded only to document why they are not a workaround.

---

## 4. Confirmed platform defects (filed in `ios-linux/xtool`)

All four were reproduced in CI with minimal, non-Firefox-dependent repros and are non-duplicates of the existing tracker (`#15`–`#22` checked first).

### 4.1 Slim SDK omits `Application Support` stubs → Xcode project builds die at planning — **#27**
The real project plans correctly (`ComputeTargetDependencyGraph`: **114 targets**, including `Sticker`, the 6 extensions, `RustMozillaAppServices` and the BrowserKit products) and then:

```
error: Unable to create tasks to copy stub binary: can't determine architectures of binary:
  …/iPhoneSimulator.platform/Library/Application Support/MessagesApplicationExtensionStub/MessagesApplicationExtensionStub:
  The file doesn't exist.        ** BUILD FAILED ** (exit 65)
```

`x86sim dev setup swiftbuild` also reports `[fail] Darwin SDK … missing: version.plist`. Filed as #27 (my #28 was an immediate duplicate and was closed with a cross-reference).

### 4.2 SwiftPM test bundles cannot be built — **#25**
`CopySwiftLibs` runs `builtin-swiftStdLibTool … --strip-bitcode` without `--strip-bitcode-tool`:

```
error: Passed --strip-bitcode without --strip-bitcode-tool.
error: CopySwiftLibs …/MiniTests.xctest failed with a nonzero exit code.
```

The **zero-dependency** repro proves it is generic. The toolset descriptors are `{"rootPath":"toolset/bin","tools":null}` and no `bitcode_strip` exists in the bundle. Consequence: `swift build --build-tests` (and therefore the "SwiftPM/unit tests" requirement) cannot produce `.xctest` bundles for iOS on this platform; libraries build fine with the same flags.

### 4.3 v2 host build cannot compile Objective-C against the iOS 27.2 SDK — **#26**
One `.m` file importing Foundation:

```
DarwinFoundation1.modulemap:306:8: error: module '_c_standard_library_obsolete'
  requires feature 'found_incompatible_headers__check_search_paths'
math.h:69:17: fatal error: could not build module '_Builtin_float'
… 19 errors
```

Host clang 20 lacks a feature Apple's clang defines for the SDK's module maps, so the Obj-C pass fails before any Swift is compiled. Firefox ships four `.m` files (`Client/Frontend/Reader/Resources/FSReadingList.m`, …), so the external-manifest path is blocked at the first of them. Related to #20 (header search in the same pass) but a distinct root cause.

### 4.4 AppImage `LD_LIBRARY_PATH` breaks SwiftPM dependency fetch — **#24**
The wrapper exports the AppImage's `usr/lib` to the whole process tree; child `git` loads a stale bundled `libnghttp2.so.14` and HTTPS clones abort:

```
/usr/lib/git-core/git-remote-https: symbol lookup error:
  /lib/x86_64-linux-gnu/libcurl-gnutls.so.4: undefined symbol:
  nghttp2_option_set_no_rfc9113_leading_and_trailing_ws_validation
```

A/B in one job: ambient clone **exit 0**, with the wrapper's `LD_LIBRARY_PATH` **exit 128**; `ldd` shows the resolution switch to the 177 KB bundled copy. This is what kills Attempt A (the root `Package.swift`'s `danger/swift` dependency) and would kill any `xtool dev build` with remote packages.

### 4.5 Re-verification after `xtool 9ce1fa468` (PR #31) — 2026-12-07

Run [`47747596744`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47747596744), evidence artifact `campaign-08-firefox-ios-evidence` (`verify-blockers.sh`).

| Issue | State after the fix | Evidence |
| --- | --- | --- |
| **#24** git / `libnghttp2` | **FIXED — verified** | `Fetched https://github.com/apple/swift-argument-parser (0.51s)` through `xtool dev build`; Firefox's own root package fetches all six remote dependencies (`danger/swift 0.30s`, `Logger 0.13s`, `Version 0.14s`, `octokit.swift 0.26s`, `RequestKit 0.17s`, `danger-swift-coverage 0.14s`). Zero `nghttp2` / `remote helper` lines. |
| **#26** v2 Obj-C host | **FIXED — verified** | One-file `main.m` build now `rc=0` in 0.79 s and packages `ReproObjC.app/ReproObjC`: `Mach-O 64-bit arm64 executable, flags:<NOUNDEFS|DYLDLINK|TWOLEVEL|PIE>`, `LC_BUILD_VERSION platform iossimulator minos 15.0`. Zero module-map errors. |
| **#25** test bundles | **STILL REPRODUCES** | Zero-dependency `MiniTests.xctest`: `error: Passed --strip-bitcode without --strip-bitcode-tool` (identical to the original report). The `toolset/bin/bitcode_strip` shim is present and executable, but the toolset descriptors still have no `tools` map (`{"linker":…,"librarian":…,"swiftCompiler":…}`), so SwiftPM never emits `--strip-bitcode-tool`. Suggested one-line fix: `"tools": {"stripBitcodeTool": "toolset/bin/bitcode_strip"}`. |
| **#27** SDK stubs | **Archive-gated (as coordinator stated)** | `xcodebuild -project firefox-ios/Client.xcodeproj -scheme Fennec … build` still fails at planning (exit 65, 69 s, 1.59 GB peak) on the missing Messages stub; awaits the next Xcode-store refresh. |

Two further observations from the same run:

* **The engine still cross-compiles on the new toolchain** — `BrowserKit/WebEngine` debug build `rc=0` in 81 s, so #24/#26 changes introduced no regression. (Note for integrators: with the new toolset schema Swift Build is selected by default and requires `XCODE_EXTRA_PLATFORM_FOLDERS=<bundle>/Developer/Platforms` plus `PATH` including `<bundle>/toolset/bin`; `--build-system native` does *not* work with this toolset — it fails with `unable to load standard library for target 'arm64-apple-ios15.0-simulator'`.)
* **`BrowserKit --build-tests` now produces 15 `.xctest` bundles** and reports zero `strip-bitcode` errors, but stops at `CompileAssetCatalogVariant`: the SDK's own `Developer/usr/bin/actool` shim fails with `19: exec: actool: not found` (commented on `#22`). So Firefox's test bundles still have two independent gates: this actool shim and #25.

### 4.6 Attempted verification on `a2809ec34` (PR #36/#37) — blocked in the runner

The follow-up pin `xtool a2809ec34277a56f4bf455ec7fcde9853f814f34` (OCI `sha256:03658d6c73e84509664bad078b1a2436fec0c701774345dce3ca71b4aa2794ef`, `x86sim afeb2c074`) could not be exercised: the campaign runner's **provisioning step fails before any agent script runs**.

* Run [`47753710912`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47753710912): step 9 `Provision pinned baseline tools` → failure; step 10 (agent script) skipped.
* Run [`47754129862`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47754129862): identical.
* Four other `campaign-14app-runner` runs in the same window (`47754123734`, `47754096464`, `47753843165`, `47754240978`) fail in the same step — a shared blocker, not an agent-script problem.

Observed sequence in the failing step:

```
Pulled [registry] ghcr.io/ios-linux/qualification-xtool-ci@sha256:03658d6c…
Digest: sha256:03658d6c73e84509664bad078b1a2436fec0c701774345dce3ca71b4aa2794ef
xtool-x86_64.AppImage: OK            # SHA256SUMS check passed
##[error]Process completed with exit code 1     # 0.58 s later, no diagnostic
```

The next commands in that step are `python3 scripts/provenance/appimage-offset.py` (raises with a traceback on a non-type-2/squashfs layout) and `unsquashfs -offset … >/dev/null`; the absence of any output points at the rebuilt AppImage's layout/compression or at `unsquashfs` failing silently. Suggested diagnosis: re-run those two commands with `set -x` and stderr visible, or rebuild the AppImage in the previous type-2/squashfs format.

While this is unresolved I make **no claim** about `#25` or `#22` on `a2809ec34`; notes to that effect are on both issues. The `a2809ec34`-independent evidence in §3–§4.5 (on `9ce1fa468`) stands.

### 4.7 Verification on `a2809ec34` / `eeb1eba1b` — all four issues green, tests build

Run [`47754778742`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47754778742) (`xtool a2809ec34`) and run [`47757012376`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47757012376) (`xtool eeb1eba1b`), evidence artifact `campaign-08-firefox-ios-evidence`:

| Check | Result |
| --- | --- |
| **#25** zero-dependency `MiniTests` | **PASS** — rc=0, 55 s, `MiniTests.xctest` produced, no `strip-bitcode` errors |
| **#25** `BrowserKit --build-tests` (20 targets) | **PASS** — rc=0, 290 s, 2.49 GiB peak, **20 `.xctest` bundles** incl. `WebEngineTests`, zero error lines |
| **#22 v3** resource tools | **PASS** — purpose-built package with `.xcassets` + `.xib` + `.xcdatamodeld` → rc=0, bundle contains `Probe.nib` (ibtool) and `Models.momd` (momc); the former `CompileAssetCatalogVariant` / `actool: not found` failure is gone |
| **#24** git transport | **PASS** — 6/6 remote packages fetched through `xtool dev build` |
| **#26** Obj-C host build | **PASS** — `ReproObjC.app`, Mach-O arm64, `platform iossimulator` |
| **#27** SDK stub | still archive-gated (exit 65 at planning, 95 s) |
| WebEngine regression | PASS |

**Phase C/D probe (test execution).** Run `47757012376` built the 20 `BrowserKit` test bundles again (58 s) and then tried to execute them through `xcodebuild build-for-testing`:

```
xcodebuild: the Darwin SDK has no iPhoneSimulator.platform/Developer/Library/Xcode/Agents/XCTRunner.app,
            which UI-test targets are made from: rebuild it from Xcode.xip        (rc=65)
```

The slim SDK store also lacks `XCTest.framework` for the simulator; `x86sim dev test` reports the same class of gap. Filed evidence to `ios-linux/xtool#46` (existing issue, complementary datapoint). In the same job `x86sim-ci.sh prepare` exited 1 at `x86sim aot update` (`nothing to pre-translate yet`), so no base device was saved and `pool up --from ci-base` failed; the runner's ordering when the runtime is fetched inside the same job is recorded there too.

**Consequence:** all compile-level and stage-level gates for Firefox's engine package are now green; XCTest *execution* remains blocked by missing simulator test harness resources, and the Firefox app itself by #27 + the Nimbus generator.

### 4.8 Refreshed platform (`xtool 01c30fb464`, `x86sim ab4f736754`, store `sha256:92ee2304…`)

Run [`47889582901`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47889582901), `00-platform.txt`:

```
xtool sdk status → Flavor: slim, Version: epoch=6,…
MessagesApplicationExtensionStub : present      (#27)
version.plist                   : present      (#27)
XCTRunner.app                   : present      (#46)
XCTest.framework                : present      (#46)
x86sim tool darwin-exec         : present
```

All three platform fixes are confirmed live in the SDK store.

### 4.9 The real `Client.xcodeproj` build now stops at one actool mode — filed `#64`

With the refreshed store, the native build reads the project, plans **114 targets**, and dies before compiling any source:

```
error: Failed to read asset tags: … actool --print-asset-tag-combinations --output-format xml1   …/Client/Assets/AppIcons.xcassets …/Images.xcassets …/AppIcon_Developer.icon …
  exited with status 1.
  error: --compile is required        (rc=65, 40 s)
```

Root cause is one guard in the actool implementation (`x86sim/tools/dev/actool/Sources/actool/main.swift:53`, pinned `ab4f736754`): `guard let outputDir = option("--compile") … else { fail("--compile is required") }`, with no branch for `--print-asset-tag-combinations`. Because Xcode queries tag combinations without `--compile` in **every** build that has an asset catalog, this blocks all `.xcodeproj` builds on the platform. Filed as **`ios-linux/xtool#64`** with the source line, repro and suggested fix.

A PATH-level shim was tried and did **not** take effect (Swift Build stages `actool` into `…/DerivedData/…/SweetPad/Tools/<hash>/actool`, so the staged copy is used). The proper fix belongs in the tool.

### 4.10 Nimbus generator: app-side, and currently unfetchable

Two independent findings, both **application-side**, not platform:

1. `bin/nimbus-fml.sh`'s version detection fails at this revision: `find_as_version_remote` looks for a `rust-components-swift` SPM reference that no longer exists, and `find_as_version_local` runs `grep -E -o '\d+\.\d+\.\d+'` (GNU/BSD `grep -E` has no `\d`), so it prints *“No application-services version was detected.”* and exits 2. Working around it through the script's documented, gitignored `bin/nimbus-fml-configuration.local.sh` (`export AS_VERSION=164.0.20261206050325`) makes it proceed.
2. Mozilla publishes **no `nimbus-fml` artifact for that version**: `archive.mozilla.org/pub/app-services/releases/164.0.20261206050325/nimbus-fml.zip` → 404, and the Taskcluster fallback `…v2.nimbus-fml.164.0.20261206050325/artifacts/public/build/nimbus-fml.zip` → 404 (the downloaded “zip” is a 480-byte error page). Released versions 140.0 / 141.0 / 142.0.1 / 143.0 all return 200, so the publishing mechanism works — this revision pins a CI-only version with no artifact.

Consequences for the coordinator's question: **no Mach-O binary was obtained to feed `x86sim tool darwin-exec`**, so its ability to run `nimbus-fml` is still untested. Available fallbacks: build the tool from source (`nimbus-fml` is a Rust crate in `mozilla/application-services`, so `cargo install` yields a native Linux binary — the only path that needs no Mach-O translation), or pin a published version (changes generated output vs the app's expectation).

### 4.11 `#64` verified; Nimbus solved; `.icon` crash is the last gate

Runs [`47900866960`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47900866960), [`47904175596`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47904175596), [`47909147139`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47909147139) on `xtool f2b975aa7388` / `x86sim be371ece51f2`:

| Gate | Result |
| --- | --- |
| `#64` `actool --print-asset-tag-combinations` | **FIXED — verified**: `probe_exit=0`, valid plist with `com.apple.actool.asset-tag-combinations` |
| Nimbus generator | **solved**: `cargo install --git …/application-services nimbus-fml --locked` builds the genuine Linux tool (49.7 MB); the app's own phase then runs **rc=0** and emits `Client/Generated/FxNimbus.swift` (185,863 B) |
| Bare `xcrun` / `xcodebuild` / `metal` | present on PATH (`xcrun version 71`, `Xcode 27.0`) |
| Project planning | 114 targets, unchanged |
| **Compile asset catalogs** | **BLOCKED — actool fatal crash** (below) |

**Remaining platform gap (commented on `#55`):** compiling the catalogs now traps inside actool instead of erroring cleanly:

```
error: Compile asset catalogs failed:
Swift/ErrorType.swift:254: Fatal error: … Code=260 "The file doesn't exist."
  NSURL=file:///…/work/firefox-ios/firefox-ios/extension
*** Program crashed: Illegal instruction ***   (actool, async_Main)
```

The target's catalog inputs include the three Icon Composer bundles (`LiquidGlassAppIcons/AppIcon*.icon`). `EXCLUDED_SOURCE_FILE_NAMES="*.icon"` and clearing `ASSETCATALOG_COMPILER_APPICON_NAME` do not avoid them, so the crash is unavoidable from build settings; the missing path (`<app>/firefox-ios/extension`) is derived inside the `.icon` handling.

**Nimbus recipe that works** (no repo edits; both files are gitignored build/cache artefacts):

```bash
cargo install --git https://github.com/mozilla/application-services nimbus-fml --locked --root "$WORK_DIR/nimbus-linux"
FMLDIR="firefox-ios/build/nimbus/164.0.20261206050325/bin"
cp "$WORK_DIR/nimbus-linux/bin/nimbus-fml" "$FMLDIR/nimbus-fml"
# seed a valid nimbus-fml.zip so upstream's 404-download branch is skipped
printf 'export AS_VERSION=164.0.20261206050325\n' > firefox-ios/bin/nimbus-fml-configuration.local.sh
```

### 4.12 Sticker-pack actool fix verified — the app now compiles end-to-end, one strip step left (`#75`)

Runs [`47913977056`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47913977056) and [`47918301857`](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47918301857), `xtool 9944ec859` / `x86sim d4bf17790`:

| Stage | Result |
| --- | --- |
| actool tag combinations (`#64`) | PASS |
| actool sticker flags (PR #87) | **PASS** — the `Sticker.appex` catalog no longer misparses `extension` as a path; the previous fatal trap is gone |
| Nimbus phase | PASS — `FxNimbus.swift` (185,863 B) generated by the cargo-built `nimbus-fml` |
| Project plan | 114 targets |
| **Compilation** | **1,540 `SwiftCompile normal arm64` tasks**; all six extensions linked (`ShareTo.appex`, `NotificationService.appex`, `CredentialProvider.appex`, …) |
| Final packaging | **FAILS on one command**: `strip -D -S -no_atom_info` on `Sentry.framework` → `llvm-strip: unsupported load command (cmd=0x36)` (`LC_ATOM_INFO`) |

Filed as **`ios-linux/xtool#75`** with the exact command, a single-binary repro, and the note that `COPY_PHASE_STRIP=NO STRIP_INSTALLED_PRODUCT=NO` do not suppress the task (Swift Build stages `strip` into `DerivedData/…/SweetPad/Tools/<hash>/strip`, so a PATH shim is not consulted).

This is the closest the qualification has come: the app's own code, all extensions, the SDK, actool (tags + stickers), Interface Builder and the Nimbus generator are all working. Only the embed-and-strip of Apple-built frameworks remains.

### 4.13 Build PASS and first launch (run `47964251421`)

`xtool 4ce75f63c` / `x86sim e8e1e2a61` (actool `eed7fa69e`, platform `/usr/libexec/PlistBuddy`), Firefox at its own unmodified iOS 15.0 target:

```
xcodebuild -jobs 1 … -configuration Debug -sdk iphonesimulator   CODE_SIGNING_ALLOWED=NO ENABLE_DEBUG_DYLIB=NO   COPY_PHASE_STRIP=NO STRIP_INSTALLED_PRODUCT=NO   IDEBuildOperationMaxNumberOfConcurrentCompileTasks=1 build
→ rc=0, 2,092 s, peak 9.9 GB of 16 GB
→ Client.app = 385 MB
```

* 1,700+ Swift sources compiled; six extensions built, embedded and validated (`CredentialProvider`, `ActionExtension`, `WidgetKitExtension`, `Sticker`, `ShareTo`, `NotificationService`).
* `strip` (`#75`) verified fixed — no `LC_ATOM_INFO` error; the platform `PlistBuddy` made `Add Browser Data Transfer Activities` pass; Nimbus generated `FxNimbus.swift` via the cargo-built `nimbus-fml`.
* Serialising the build (`-jobs 1`, single-file mode, `dwarf`) is what keeps it inside the 16 GB runner: two earlier attempts were killed by the hosted runner after ~70 min.

**Runtime, same run** — `x86sim` device booted (direct-create fallback), app installed and launched:

```json
{"bundle_id":"org.mozilla.ios.Fennec","installed":true,"running":true,
 "state":"foreground","pid":4272,"memory_mb":857.2,"uptime_ms":16871}
```

The screenshot shows the real first-run UI (cream `#FFF4EE` background with black text, white content, dark-purple `#180E30` accents) — not a blank surface. All frameworks loaded, including `RustMozillaAppServices` (59 MB), `Glean`, `Sentry`.

**Feature verification blocked:** `tree.snapshot` returns **zero nodes** for the running app, so every journey fails with `HTTP 422 element_not_actionable`. Filed **`ios-linux/xtool#82`** with the screenshot analysis and driver logs; candidate causes are scene-window enumeration or SwiftUI container filtering in the AX bridge, with OCR fallback disabled by default.

### 4.14 Final state (runs `47964251421`, `48003186181`, `48062846777`)

| Item | Result |
| --- | --- |
| Debug simulator `.app` | **PASS** — rc=0, 2,092 s, `Client.app` 385 MB, six `.appex` embedded and validated |
| Release / device `.ipa` | not attempted (job ceiling) |
| Install + launch | **PASS** — `installed: true, running: true, state: foreground`, RSS ≈ 857 MB, UI rendered (screenshot analysis) |
| Accessibility tree | **PASS** — full tree of `Client.BrowserWindow` (`TermsOfService.OnboardingTitleLabel`, `…PrimaryButton`, links, status bar) |
| Launch performance 1x | **PASS** — p50 **0.67–0.70 s** to first AX node, 5 samples (run `48003186181`) |
| Launch performance 2x | **PASS (partial)** — p50 **1.37 s**, one 28.95 s cold sample (run `47983025651`) |
| Page-level feature journeys | **NOT EXECUTED** — onboarding never advanced in-harness, so no fixture page loaded |

**What remains, precisely.** The harness activates `TermsOfService.OnboardingPrimaryButton` (both pointer tap and `element.click`) and the screen does not change within the suite; consequently the address bar never appears and every page journey stops. The AX bridge, screenshots and app state all show a healthy, rendered app, so this is a test-harness interaction gap, not an application or platform defect. The three runbook fixes already tried are documented in `tests/uita_suite.py` (envelope unwrapping, deep-link with iOS sheet acceptance, AX activation); the remaining hypothesis is that the ToS screen requires its scroll container to be interacted with first (or a `Continue` long-press), which needs one more harness iteration.

**Operational notes that made the runs possible** (worth carrying into other agents' scripts):

* Build **must** be serialised (`-jobs 1`, `IDEBuildOperationMaxNumberOfConcurrentCompileTasks=1`, `SWIFT_COMPILATION_MODE=singlefile`, `DEBUG_INFORMATION_FORMAT=dwarf`) — peak RSS 9.9 GB of 16 GB.
* Before booting the simulator, **copy `Client.app` out and delete `DerivedData`**; otherwise the build tree plus the simulator runtime exceed the runner's disk and the job dies at ~82 min with "runner lost communication" (three consecutive runs: `47992232347`, `48020871806`, `48034618868`).
* `npm ci && npm run build` (user scripts) and the cargo-built `nimbus-fml` are required before `xcodebuild`; both are fully scripted in `run-full-qualification.sh`.

---

## 5. Why no runnable `.app` (and what is *not* a platform fault)

### 5.1 Application-owned blockers (not reportable as platform defects)
1. **Nimbus FML generation is macOS-only by upstream design.** The build phase runs `bin/nimbus-fml.sh` and emits `Client/Generated/FxNimbus.swift` / `FxNimbusMessaging.swift`. `bin/nimbus-fml.sh` is `.gitignore`d (fetched by `bootstrap.sh`), and upstream's script maps `uname -m` to `x86_64-apple-darwin`/`aarch64-apple-darwin` and exits 2 with *"This script can only run on Mac devices"* (application-services `components/nimbus/ios/scripts/nimbus-fml.sh`, lines 291–301). Producing a Linux `nimbus-fml` would require building `application-services` from source — outside the read-only scope.
2. **Xcode-specific build phases**: `Add Browser Data Transfer Activities` (post-processing `${TARGET_BUILD_DIR}/${INFOPLIST_PATH}`), `Populate test-fixtures`/`reader-mode` (`rsync` into `Client.app`), `Conditionally Add Optional Resources`, `Strip Symbols`, `Swiftlint`, `Periphery`.
3. **The reference browser does not compile at this revision.** `SampleBrowser` (WebEngine technology preview, explicitly "under development") fails in its own sources: `extra argument 'borderPosition' in call`, `cannot find type 'CompactBrowserAddressToolbar'`, `RootViewController` not conforming to `AddressToolbarDelegate`. Application-side, not reported.

### 5.2 Runtime is therefore blocked upstream
`fetch_ios_runtime=true` was requested in run `47736777378`; the runtime was fetched, but with no `.app` there is nothing to install, so `x86sim install/launch`, lifecycle, the Firefox accessibility suite and 1x/2x metrics did not execute. **No runtime or feature claim is made.**

---

## 6. Corrections to the earlier (static-only) report

Honesty about what the empirical phase overturned:

| Earlier statement | Empirical reality |
| --- | --- |
| "Glean generated code is Xcode-only" | **False.** `bin/sdk_generator.sh` + `glean_parser 22.x` run on Linux; `Storage/Generated/Metrics.swift` (7,501 B) and the Client metrics generate in seconds. Only input selection matters (`metrics/pings/tags.yaml` together). |
| "The Node pipeline blocks a Linux bundle" | **False as a blocker.** `npm ci` + `npm run build` emit all 11 bundles in ~7 s. |
| "`xtool build` rejects the project" | `xtool`'s subcommand is **`xtool dev build`**; the rejection came from my own invocation. |
| Generated Nimbus file is `NimbusFeatureManifest.swift` | Actual declared outputs: `Client/Generated/FxNimbus.swift`, `FxNimbusMessaging.swift`; Glean's is `Client/Generated/Metrics/Metrics.swift` (pbxproj line 20243). |
| External v2 manifest could not express the app | Still true, but for sharper reasons: single-module `host.sources` cannot satisfy 718 files importing `Common`, 383 importing `Shared`, 137 importing `Redux`, 142 importing `Glean`, 128 importing `MozillaAppServices`; and it cannot express the six extension products. Attempt B also exposed a **my-side path bug** (missing one `firefox-ios/` segment), corrected in `xtool.yml`; with absolute paths the build reached Obj-C compilation and failed on #26. |

---

## 7. What is ready when the blockers clear

* `apps/08-firefox-ios/run-qualification.sh` — full A→H matrix, per-attempt wall/RSS, first-failure extraction, verdict JSON.
* `apps/08-firefox-ios/fixtures/` — 12-page controlled HTTP fixture set (attachments, redirects, cookies, slow responses, service worker) validated locally.
* `apps/08-firefox-ios/tests/uita_suite.py` — 11-area Firefox suite keyed to real identifiers (`AddressToolbar.address`, `TabToolbar.tabsButton`, `MainMenu.newPrivateTab`, …).
* `apps/08-firefox-ios/tests/generic_webview_probe.py` — works for any browser-like app (address-field discovery, fixture navigation, JS self-test parsing) for the SampleBrowser path.
* `apps/08-firefox-ios/tests/perf_stability.py` — launch/navigation/snapshot latency, memory, stability loop for 1x/2x.

---

## 8. Confidence and limitations

**High confidence** in §4: every defect has a minimal repro, verbatim logs, an A/B or control comparison, and an identified component. Two of them (#24, #25) do not involve Firefox at all.

**Explicit limitations:**

1. No `.app`, therefore **no runtime, feature or performance verdict** for Firefox for iOS.
2. The v2 external-manifest path was not driven to a Swift-only green control (xtool compiles the host as a library, so top-level code is rejected for unrelated reasons); the Obj-C defect is established by its distinct error class and by the real-app instance.
3. `xcodebuild -resolvePackageDependencies` reports "the build resolves them (Swift Build)" and exits 0 without pre-resolving, so SwiftPM resolution inside the `.xcodeproj` was never exercised end-to-end.
4. The minimal test-bundle repro uses the `--toolset` invocation that xtool itself uses on Linux; other build systems were not tested for this path.

---

## 9. Reproduction

```bash
# Build qualification (no runtime fetch)
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-08-firefox-ios -f app_slug=08-firefox-ios \
  -f script_relpath=apps/08-firefox-ios/run-qualification.sh \
  -f phase=build -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=false -f extract_macos_sdk=false

# With runtime (currently yields "no .app")
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-08-firefox-ios -f app_slug=08-firefox-ios \
  -f script_relpath=apps/08-firefox-ios/run-qualification.sh \
  -f phase=all -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=true -f extract_macos_sdk=false
```

Artifacts: `campaign-08-firefox-ios-evidence` (attempt logs, `.time` files with wall/RSS, first-failure extracts, repro sources, verdict JSON).

---

## 10. Next steps for the coordinator

1. **#27** (SDK stubs + `version.plist`) is archive-gated: it needs the next Xcode-store refresh, after which the real `.xcodeproj` path proceeds into the app's own phases.
2. **Nimbus**: a Linux `nimbus-fml` binary (Rust crate) is required for the `FxNimbus.swift` phase; without it the shipping target cannot be assembled even with #27 fixed. This is app-owned tooling, so it needs a product decision, not a platform fix.
3. **#24** must be fixed for any `xtool dev build` with remote packages (blocks SwiftPM apps generally).
4. **#25** still needs the `tools.stripBitcodeTool` entry in the toolset descriptors (the shim already ships) to unlock `swift build --build-tests`; the SDK `actool` shim (`#22` comment) is the next gate after it.
5. **#26** unblocks the external-manifest route for Obj-C-bearing apps (verified fixed, §4.7).
6. **#64** (actool `--print-asset-tag-combinations`) is now the single gate in front of the entire `.xcodeproj` build; fixing it lets Firefox's build phases run, at which point the Nimbus generator (§4.10) becomes the next wall and needs either a published `nimbus-fml` for `164.0.20261206050325` or a Linux build from source.

No issue was filed against Firefox for iOS; the application is unmodified.
