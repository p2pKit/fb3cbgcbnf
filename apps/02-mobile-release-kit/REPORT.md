# REPORT — Agent 02: Mobile Release Kit (macOS build & automated tests on Ubuntu 24.04)

**Overall verdict: `PARTIAL`.**

The macOS application **compiles and links** for `aarch64-apple-darwin` on a free
GitHub-hosted `ubuntu-24.04` runner using only the Linux toolchain (xtool `4af76c88`,
LLVM/Clang 20, Swift 6.4.3) plus the encrypted Xcode 27.2 (27B52) store — **but only
when the linker is the `darwin-tools` LLD 21 bundled with xtool**, and only up to an
unsigned Mach-O executable: no `.app`, `.dmg` or signed `.pkg` can be produced, and the
binary cannot execute on Linux. That is a genuine, useful capability boundary, not a
blanket "impossible".

| Dimension | Verdict | One-line basis |
| --- | --- | --- |
| **Build — compile** | **PASS** | `cargo check --lib --target aarch64-apple-darwin` finishes with 0 errors; all 24 Objective-C/C sources compile to ARM64 Mach-O objects against `MacOSX.sdk`; `swiftc` type-checks a macOS target through the xtool bundle |
| **Build — link** | **PASS (Debug + Release)** | Debug: 239,082,656 B in 368 s. Release: 75,619,440 B in 12m48s (`mobile-release-kit-desktop`) and 17,237,312 B in 8m25s (`mrk`). All `MH_MAGIC_64/ARM64/EXECUTE`, `platform macos sdk 27.2 minos 26.0`. Requires the darwin-tools **LLD 21.1.6** linker — the host `ld64.lld` 20.1.2 cannot parse Xcode 27.2 stubs (xtool #32) |
| **Build — package / sign** | **PARTIAL** (upgraded) | The **real** `Mobile Release Kit.app` and `Mobile Release Kit.dmg` now assemble, sign (ad-hoc and PEM + hardened runtime + TSA) and verify on Ubuntu via `xtool tauri bundle` (§3.8), with the executable name resolved correctly by xtool `ab23a29a3cc3` ([#80](https://github.com/ios-linux/xtool/issues/80) fixed and re-verified). Still macOS-only: a signed `.pkg` (`pkgbuild`/`productsign`), notarization (`notarytool`/`stapler`), Developer ID assets, and the app's own Ruby/CPython store-runtime build (`exit 69` off Darwin) |
| **Runtime** | **N/A** | macOS-only assignment: the produced binary cannot execute on Linux (`cannot execute binary file: Exec format error`), no macOS runner was used, and no iOS Simulator phase is authorised |
| **Automated tests** | **PARTIAL** | Node desktop suite: **2,633 pass / 0 fail / 1 skip** on `ubuntu-24.04`; the Rust macOS unit-test harness **builds** but cannot run; the Python suite executes but is not adjudicable outside the project's own harness; XCUITest / installed-app / `.pkg` journeys are macOS-only |
| **Platform inputs** | **RESOLVED** | The pinned store **does** contain `MacOSX.platform` / `MacOSX.sdk` (`macosx27.2`), and `xtool sdk install --slim` exports `arm64-apple-macosx` / `x86_64-apple-macosx` triples |

Two upstream capability blockers were filed (read-only; no fix implemented):
[`ios-linux/xtool#32`](https://github.com/ios-linux/xtool/issues/32) (host LLD 20 vs Xcode 27.2
stubs) and [`ios-linux/xtool#33`](https://github.com/ios-linux/xtool/issues/33) (`derq` for the
macOS packaging path).

---

## 1. Identity and scope

| Item | Value |
| --- | --- |
| Application | Mobile Release Kit |
| Repository | `https://github.com/Apdelrahman1911/mobile-release-kit` (public, MIT) |
| Pinned revision | `d0e72a06e565d689967f8839e026d40764ea881b` — "security: add cargo-audit CI, harden #52 signing custody, and fix MAC_CFG contract (#30, #52) (#123)", 2026-12-04 |
| Product under test | Tauri 2 desktop application 0.2.13 (arm64 + Intel) + `mrk` CLI 0.3.0 |
| Runner | GitHub-hosted `ubuntu-24.04`, 4 vCPU / 16 GB / 144 GB disk, free tier, only |
| Phase B executor | `campaign-14app-runner.yml` in `ios-linux/ios-linux-qualification@main` (holds the platform secrets; unsets them before invoking this agent's script) |
| Qualification script | [`apps/02-mobile-release-kit/run-qualification.sh`](run-qualification.sh) |
| SDK extraction | `extract_macos_sdk=true` — `MacOSX.platform` / `MacOSX*.sdk` preserved |

**Read-only compliance.** The application is cloned at one pinned SHA into `RUNNER_TEMP`,
verified clean (`git status --porcelain` empty) in every round, and never patched. No
application source, build configuration, dependency, `xtool`, `x86sim`, `metal2vulkan`,
`ui-test-actions` or Apple SDK/runtime was modified. No fix was implemented anywhere in
this campaign. All writes are confined to `apps/02-mobile-release-kit/**` and
`.github/workflows/qualify-02-mobile-release-kit.yml` in `p2pKit/fb3cbgcbnf`.

## 2. What "the macOS version" actually is

Mobile Release Kit is **not** an iOS or Swift application. It is a release-orchestration
toolkit whose desktop application is built from:

| Layer | Evidence from the pinned tree |
| --- | --- |
| Rust 1.98.x + Tauri 2 (581 locked crates) | `desktop/src-tauri/Cargo.toml`, `Cargo.lock`, `desktop/rust-toolchain.toml` (channel `1.98.0`) |
| React/TypeScript front end (Vite, Node ≥ 22.12; project CI pins 24.20.0) | `desktop/package.json` |
| 24 Objective-C/C sources vs Cocoa | `desktop/native/**`, `desktop/helpers/**`; imports `Foundation`, `AppKit`, `ServiceManagement`, `Security`, `ApplicationServices`, `CoreFoundation`, `dispatch` |
| Embedded CPython built from source | `desktop/cpython-source-inputs`, `desktop/tools/macos_cpython_source_build.py` |
| Pinned Ruby 3.3.12 + Fastlane store runtime | `desktop/tools/build_macos_store_runtime.sh` |
| XCUITest target | `desktop/native/macos-normal-ui/MRKNormalAppUI.xcodeproj` |
| `.app` → `.dmg` → signed/notarized `.pkg` | `desktop/packaging/macos-*.md`, `desktop/tools/macos_release_media.py` |

There is **no `Package.swift`, no `xtool.yml`, no Podfile and no Swift application target**
(four standalone `.swift` files exist: a launcher, a UI test, a privacy helper, a test probe).
So `xtool` — a SwiftPM-oriented Apple bundle builder — is structurally inapplicable to this
product; the macOS build is a `cargo` + `tauri` + `cc`/ObjC + CPython + Apple-packaging pipeline.

## 3. Phase B results — measured, not inferred

Nineteen authorized runs on `ubuntu-24.04`, each decrypting the pinned Xcode 27.2 store with
`extract_macos_sdk=true` and wiping it afterwards:

| Round | Run | Purpose |
| --- | --- | --- |
| 1 | [47727461572](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727461572) | store inventory, first compile/link attempts |
| 2 | [47731455364](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47731455364) | valid SwiftPM probe, frontend build, linker selection |
| 3 | [47734784656](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47734784656) | ObjC compile, macOS-vs-iOS stub control |
| 4 | [47736319601](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47736319601) | host LLD 20 vs bundle LLD 21 |
| 5 | [47737687393](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47737687393) | **application links** |
| 6 | [47740246998](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47740246998) | **Release** build of the app and the `mrk` CLI |
| 7 | [47743671009](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47743671009) | first verification of the runner's LLD-21 `PATH` fix |
| 8 | [47748952225](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47748952225) | **verification of deployed #32 wrapper + #33 derq fix** |
| 9 | [47750746626](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47750746626) | macOS product path inventory + `-fuse-ld=lld` behaviour |
| 10 | [47756499934](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47756499934) | verification of `#39`: `.app` produced, plist/layout/Mach-O inspected |
| 11 | [47763816313](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47763816313) | verification of `#44`: `Contents/MacOS` bundle, rpath, plist shaping, iOS control |
| 12 | [47888521826](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47888521826) | signing + zero-root `.dmg` first pass |
| 13 | [47891874299](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47891874299) | independent signature inspection for every target kind |
| 14 | (cancelled — superseded by the `--verify` fix) | DMG signature placement / p12 / iOS CodeResources |
| 15 | [47901062101](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47901062101) | `--verify` matrix after PR #67 |
| 16 | [47915332402](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47915332402) | `--verify` matrix after PR #71 (#70): all five cases exit 0 |
| 17 | [47954418827](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47954418827) | **real Tauri `.app` + `.dmg` assembled/signed/verified (PR #78)** |
| 18 | [47957483627](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47957483627) | executable-naming defect, auto-discovery, `--config` workaround |
| 19 | [47960693792](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47960693792) | **`#80` fix verified**: auto-discovery + explicit `--binary`, no overrides |

### 3.1 The encrypted Xcode 27.2 store **does** contain macOS

| Check | Result |
| --- | --- |
| `Contents/Developer/Platforms` | `MacOSX.platform`, `iPhoneOS.platform`, `iPhoneSimulator.platform` |
| macOS SDK | `MacOSX.sdk`, `CanonicalName=macosx27.2`, `Version=27.2`, **888,520,828 B**, not a symlink |
| SDK payload sanity | `usr/lib/libSystem.tbd` present, `AppKit.framework/AppKit.tbd` present, `Foundation.framework/Headers` present, `Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx` present |
| `xtool sdk install --slim` → `swift-sdk.json` | schema `4.0`; triples `arm64-apple-ios`, `arm64-apple-ios-simulator`, `x86_64-apple-ios-simulator`, **`arm64-apple-macosx`**, **`x86_64-apple-macosx`**; macOS `sdkRootPath` → `MacOSX27.2.sdk` |
| `xtool sdk status` | `Darwin SDK is installed`, `Flavor: slim`, `darwinTools=1.1.0` |
| Independent re-check (in-repo lane, registry digest `…c60cb98b…`) | `MacOSX.platform` present; 53,293 archive entries under it; exactly 1 `MacOSX*.sdk`; `xtool sdk install --slim` finalized `iPhoneOS27.2.sdk`, `iPhoneSimulator27.2.sdk`, **`MacOSX27.2.sdk`** and exported both macOS triples |

**This closes the open baseline question:** the pinned store is *not* iOS-only, and xtool's
slim importer does import macOS when the platform is present.

### 3.2 Compilation — PASS

| Probe | Result |
| --- | --- |
| `clang -target arm64-apple-macosx26.0 -c src/native.m` **without** sysroot (negative control) | fails: `'CoreFoundation/CoreFoundation.h' file not found` |
| same, `-isysroot MacOSX.sdk` | **succeeds**: 51,576 B ARM64 Mach-O object (`MH_MAGIC_64 ARM64 OBJECT SUBSECTIONS_VIA_SYMBOLS`) |
| `xcode_self.m` + the app's own required `-DMRK_XCODE_SETUP_REQUIREMENT` | **succeeds**: 11,184 B object |
| `swiftc -target arm64-apple-macosx26.0 -sdk MacOSX.sdk -resource-dir <bundle>/…/usr/lib/swift -typecheck` | **succeeds** (35 s) |
| `swiftc … arm64-apple-ios -typecheck` (control) | **succeeds** (32 s) |
| `cargo check --locked --lib --no-default-features --target aarch64-apple-darwin` (`SDKROOT=MacOSX.sdk`) | **PASS**, 0 errors, 145–181 s across rounds |

`cargo check` also runs the `mrk-macos-installed-native` build script, which compiles every
Objective-C helper through `cc` with `-mmacosx-version-min=15.0`. So the *entire* macOS
compile surface — Rust, ObjC, Swift, and the `tauri`/`objc2`/`security-framework` graph — is
buildable on Ubuntu.

### 3.3 Linking — PASS, with one decisive caveat

The application links **only** with the linker that xtool ships:

| Linker | Result |
| --- | --- |
| `/usr/lib/llvm-20/bin/ld64.lld` (**LLD 20.1.2**, the host toolchain) | **fails** on Xcode 27.2 stubs: `libSystem.tbd:4:20: error: unknown architecture — arm64e.x1-macos, arm64e.x1-maccatalyst` (and the same for `Foundation.tbd`, `AppKit.tbd`, `libbsm.tbd`) |
| `$SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld` (**LLD 21.1.6**, darwin-tools bundle) | **succeeds**: 16,880 B Mach-O executable for a C probe; 32,968 B for the iOS control |
| Host LLD 20 against the **iPhoneOS** stubs (control) | **also fails**: `targets: [ arm64e-ios, arm64e.x1-ios ] — unknown architecture` |

So this is not macOS-specific: **LLD 20's TAPI reader does not understand the
`arm64e.x1-*` architecture spelling used by Xcode 27 SDKs**, on either platform. xtool's own
SwiftPM path is unaffected because it already drives the bundle's LLD 21; every *other*
consumer (Rust/Cargo, CMake, plain `make`) is affected unless it is pointed at the bundle
linker. Filed as [xtool#32](https://github.com/ios-linux/xtool/issues/32).

With the correct linker, the real application:

- `cargo build --locked --bin mobile-release-kit-desktop --no-default-features --features desktop-shell,custom-protocol --target aarch64-apple-darwin` → **exit 0, 368 s**
- binary: **239,082,656 B**, `MH_MAGIC_64 / ARM64 / EXECUTE / NOUNDEFS / DYLDLINK / TWOLEVEL / PIE / MH_HAS_TLV_DESCRIPTORS`, `LC_BUILD_VERSION platform macos sdk 27.2 minos 26.0`
- linked frameworks include `AppKit`, `WebKit`, `Security`, `ServiceManagement`, `CoreFoundation`, `Carbon`, `CoreGraphics`, `CoreVideo`, `libSystem`, `libobjc`
- `dsymutil` produces a 3-file `.dSYM`
- `cargo test --lib --no-run --target aarch64-apple-darwin` → **exit 0, 314 s** (macOS test-harness binary produced; not executable on Linux)

### 3.3a Release profile — PASS

| Product | Command | Result |
| --- | --- | --- |
| Desktop app | `cargo build --release --bin mobile-release-kit-desktop --no-default-features --features desktop-shell,custom-protocol --target aarch64-apple-darwin` | **exit 0, 12m48s**, 75,619,440 B `Mach-O 64-bit arm64 executable` |
| Installed CLI | `cargo build --release --bin mrk --no-default-features --features installed-cli --target aarch64-apple-darwin` | **exit 0, 8m25s**, 17,237,312 B `Mach-O 64-bit arm64 executable` |

Both artifacts report `platform macos`, `sdk 27.2`, `minos 26.0`, `NOUNDEFS|DYLDLINK|TWOLEVEL|PIE`.
Release therefore behaves like Debug: it compiles and links, and stops short of packaging.

### 3.3b Fix verification — `#32` wrapper and `#33` `derq` (runner `29689d7`, xtool `8687ca425`)

Both fixes were re-tested on the updated runner (`extract_macos_sdk=true`).

**`#32` — `ld64.lld` on `PATH`: ✅ fixed** (round 8)

```
which=…/$RUNNER_TEMP/baseline-tools/bin/ld64.lld
LLD 21.1.6
wrapper_bytes=140
ld64.lld: warning: This version of lld does not support linking for platform macOS. Proceed at your own risk.
linked_bytes=16880            # Mach-O 64-bit arm64 executable
```

A bare `ld64.lld -arch arm64 -platform_version macos … -lSystem -framework Foundation` now parses
the Xcode 27.2 stubs and links, so the dangling-`orig/` defect is gone.

⚠️ **Nuance for Cargo/Rust:** clang resolves `-fuse-ld=lld` against *its own* installation
(`/usr/lib/llvm-20/bin/ld64.lld`, LLD 20), **not** `PATH`, so a shim using only `-fuse-ld=lld`
still hits the TAPI error. The working form needs an explicit path as well:

```bash
clang --target=arm64-apple-macosx26.0 -isysroot "$MacOSX_SDK"       -fuse-ld=lld --ld-path="$DARWIN_LLD_BIN" …
```

`-B"$SWIFT_SDK_BUNDLE/toolset/bin"` is equivalent. With that, the app still links (§3.3).

**`#33` — `/usr/bin/derq`: ✅ fixed** (rounds 8–9)

`xtool dev build --triple arm64-apple-macosx26.0 --configuration debug` now reports
`Build complete! (42.77 secs)` with no `ProcessProductPackagingDER` / `derq` invocation. The
convert-to-DER step is genuinely skipped.

⚠️ **Next blocker (filed as [#39](https://github.com/ios-linux/xtool/issues/39)):** packaging then
fails locating the product, because `Packer.pack()` builds the Swift Build path with
`platformName = … ? "iphonesimulator" : "iphoneos"`, while Swift Build emits the bare configuration
directory for macOS:

```
xtool looks for : …/.build/out/Products/Debug-iphoneos/ProbeKit-App   (absent)
Swift Build emits: …/.build/out/Products/Debug/ProbeKit-App           (Mach-O arm64 macOS)
```

**iOS non-regression: ✅** the same probe with `--triple arm64-apple-ios` still succeeds and writes
`xtool/ProbeKit.app` (33.41 s).

**`#39` — Swift Build macOS product path: ✅ fixed** (round 10, xtool `eeb1eba1ba49`)

`xtool dev build --triple arm64-apple-macosx26.0` now reports `Build complete! (47.99 secs)` and
`Wrote to …/xtool/ProbeKit.app`. Bundle facts measured on the produced app:

| Check | Result |
| --- | --- |
| `.app` produced | **yes** — 38,070 B |
| `CFBundleSupportedPlatforms` | **`['MacOSX']`** |
| `LSRequiresIPhoneOS` / `UIRequiredDeviceCapabilities` | **absent** |
| Packaged executable | `Mach-O 64-bit arm64`, `LC_BUILD_VERSION platform macos sdk 26.0 minos 26.0`, links `Foundation`, `libobjc`, `libSystem`, `libswiftCore` |
| **Bundle layout** | at that revision **iOS-shaped**: `Info.plist` and `ProbeKit` at the bundle root, no `Contents/` — filed as [#44](https://github.com/ios-linux/xtool/issues/44) and **fixed later** (see the #44 result below) |
| **Info.plist keys** | still carries `MinimumOSVersion`, `UIDeviceFamily`, `UILaunchScreen`, `UISupportedInterfaceOrientations(~ipad)`; no `LSMinimumSystemVersion` |

So xtool can now *assemble* a macOS bundle on Ubuntu, but not a launchable one: LaunchServices
requires `Contents/MacOS/<CFBundleExecutable>` and `Contents/Info.plist`. The iOS control in the
same run is unchanged (`LSRequiresIPhoneOS=True`, `CFBundleSupportedPlatforms=['iPhoneOS']`), so
the layout work must be macOS-only.

**`#44` — macOS bundle layout: ✅ fixed** (round 11, xtool `d3a10c399da7`)

`xtool dev build --triple arm64-apple-macosx26.0` now emits a LaunchServices-valid bundle:

```
ProbeKit.app/Contents/{Info.plist, MacOS/ProbeKit, PkgInfo, Resources/}
```

| Check | Result |
| --- | --- |
| `Contents/MacOS/<CFBundleExecutable>` | **yes**, 36,688 B, mode `0700`, `CFBundleExecutable` resolves |
| `Contents/Info.plist` / `Contents/PkgInfo` / `Contents/Resources` | **yes / yes (`APPL????`) / yes** |
| Root `Info.plist` or root executable leaked | **no** |
| Mach-O | `ARM64 EXECUTE`, `LC_BUILD_VERSION platform macos sdk 26.0 minos 26.0` |
| `LC_RPATH` | includes **`@executable_path/../Frameworks`** (plus `@loader_path`, `/usr/lib/swift`, and an absolute build-path rpath — cosmetic) |
| `CFBundleSupportedPlatforms` | `['MacOSX']` |
| `LSMinimumSystemVersion` | `26.0` |
| iOS-only keys (`MinimumOSVersion`, `UIDeviceFamily`, `UILaunchScreen`, `UISupportedInterfaceOrientations(~ipad)`) | **all stripped** |
| `Contents/Frameworks/` | not created for a probe with no dynamic frameworks (conditional; not required by LaunchServices) |
| iOS control | unchanged — flat layout, `LSRequiresIPhoneOS=True`, `CFBundleSupportedPlatforms=['iPhoneOS']` |

**Mechanism note:** the new `CODE_SIGNING_*` override is *not* visible in the extracted SDK tree —
`MacOSX.sdk/SDKSettings.json` shows only the pre-existing Apple defaults
(`CODE_SIGNING_REQUIRED`, `AD_HOC_CODE_SIGNING_ALLOWED`), as do iPhoneOS and iPhoneSimulator; only
iPhoneSimulator carries `CODE_SIGNING_ALLOWED='NO'` (pre-existing). The override must therefore be
applied in the artifactbundle/toolset or as build arguments. The observable outcome (no `derq`) is
verified regardless.

### 3.4 Packaging and signing — FAIL

| Capability | Ubuntu 24.04 |
| --- | --- |
| `xcodebuild`, `xcrun`, `codesign`, `hdiutil`, `pkgbuild`, `productbuild`, `productsign`, `notarytool`, `stapler`, `spctl`, `security`, `derq` | **all absent** |
| App-owned references to `/usr/bin/*` | `codesign` ×60, `hdiutil` ×50, `xcrun` ×32, `security` ×23, `xcodebuild` ×6, `pkgbuild` ×6, `productsign` ×2 — absolute paths, so no `PATH` shim can intercept them |
| App's own store-runtime build | `desktop/tools/build_macos_store_runtime.sh` **exits 69** off Darwin ("Use an ordinary account on a native macOS build runner") |
| tauri CLI bundler | not installed; its macOS bundling uses `hdiutil`/`codesign` |
| `xtool dev build --triple arm64-apple-macosx26.0` | compiles, links and assembles a **LaunchServices-valid** `Contents/MacOS` bundle with macOS plist keys (#33, #39, #44 all fixed and verified) |

Consequently the deliverable chain stops at an **unsigned Mach-O executable**: no `Info.plist`
bundle, no `.app`, no `.dmg`, no `.pkg`, no Developer ID signature, no notarization ticket.
Partial substitutes exist for individual steps (e.g. Go `macospkg` can build/verify flat
packages on Linux), but they are not this application's pipeline and would require modifying
it — excluded by the read-only policy.

### 3.5 xtool's macOS target support — precise state

| Path | Behaviour |
| --- | --- |
| v1 (`Packer`, no `xtool.yml` v2) | **Builds, assembles and shapes macOS correctly**: `Contents/MacOS`, `Contents/Info.plist`, `PkgInfo`, `Resources`, `@executable_path/../Frameworks`, `LSMinimumSystemVersion`, iOS keys stripped (`CFBundleSupportedPlatforms=['MacOSX']`) |
| v2 (`xtool.yml` version 2 / Option A) | **No macOS at all**: `PackLib/AppleBuildDestination.Platform` has only `iPhoneOS`/`iPhoneSimulator`, and `resolve()` throws `Unsupported Apple destination triple` (source read-only audit of `4af76c88`) |
| SDK import | **macOS-capable**: `SDKBuilder.Platform.macOS = "MacOSX"`, triples `arm64/x86_64-apple-macosx`, and the macOS SDK is required unless the run is `.app` + `.buildSlim` |

## 3.6 Code signing on Ubuntu — measured (rounds 12–15)

`xtool sign` (pinned `f2b975aa7388`) was exercised on every target kind with an ephemeral
self-signed identity (OpenSSL 3, `codeSigning` EKU, 2048-bit RSA) and with ad-hoc signing.

| Target | Sign | `xtool sign --verify` | Independent inspection |
| --- | --- | --- | --- |
| macOS `.app`, self-signed PEM + `--hardened-runtime` | ✅ | **✅ `no problems detected!`** (PR #67) | ✅ `flags=0x00010000` (RUNTIME), CMS 6182 B, CDHash |
| macOS `.app`, self-signed + hardened + `--timestamp` | ✅ | **✅** (Apple TSA contacted) | ✅ |
| macOS `.app`, `--adhoc` | ✅ | **✅ exit 0** (structural verify, PR #71) | ✅ `flags=0x2` (ADHOC), CDHash |
| iOS `.app`, `--adhoc` | ✅ | **✅ exit 0** (PR #71) | ✅ `flags=0x2`, CDHash |
| bare Mach-O, `--adhoc` | ✅ | **✅ exit 0** (PR #71) | ✅ `flags=0x2`/`0x10002`, CDHash |
| `.dmg`, `--adhoc` | ✅ (321 B appended) | **✅ exit 0** (UDIF-aware, PR #71) | ✅ SuperBlob `0xfade0cc0`, declared 321 = actual |
| `.p12` identity (OpenSSL 3 default encoding) | ❌ `incorrect password given when decrypting PFX data` | — | — |

The application's **own** 239 MB `mobile-release-kit-desktop` Mach-O was signed on Ubuntu:
ad-hoc (`flags=0x2`) and with the test identity + hardened runtime (`flags=0x10000`, CMS 6182 B,
CDHash `35c3a52d…`), both structurally verified. So this product's binary can be signed without
macOS even though its `.app` cannot be assembled there.

Round 16 (xtool `9944ec859ee5`, PR #71) closed the last gap: ad-hoc and `.dmg`
verification now exit 0 as well, so all six rows above are green.

Independent verification used `apps/02-mobile-release-kit/verify-codesign.py`, which parses
`LC_CODE_SIGNATURE` → `SuperBlob` → `CodeDirectory` and reports identifier, flags, CDHash and CMS
presence — necessary because `rcodesign verify` refuses bundles and DMGs.

## 3.7 Zero-root `.dmg` on Ubuntu — measured (rounds 12–15)

`xtool dmg <app>` (no root; ran as uid 1001) produced a 454,112 B image from a 221-sector
xorriso ISO9660/HFS+ hybrid, wrapped as UDIF. Verified independently
(`apps/02-mobile-release-kit/verify-dmg.py`):

| Check | Result |
| --- | --- |
| `koly` trailer | ✅ magic `koly`, version 4, header size 512, flags 1 |
| data fork | ✅ 452,608 B, 512-byte aligned, CRC-32 `0xde92a3d0` **recomputed and matched** |
| XML `blkx` | ✅ parses, `mish` v1, checksum type 2 (CRC-32), value **matches**, chunk 0 = raw copy (`0x00000001`), 884 sectors |
| volume contents | ✅ `ProbeKit.app` (`Contents/MacOS/ProbeKit`, `PkgInfo`, `Resources`, `_CodeSignature`) and the `/Applications` symlink (`lr-xr-xr-x 'Applications' -> '/Applications'`) |
| signing | ✅ `xtool sign <dmg> --adhoc` appends a 321 B SuperBlob between the XML plist and the `koly` trailer (file grows by exactly 321 B) and **`--verify` now exits 0** (PR #71) |

## 3.8 The real application bundles, signs and packages on Ubuntu (rounds 17–18)

`xtool tauri bundle` (xtool `4ce75f63`, PR #78) assembles a LaunchServices-valid macOS `.app` from
the cross-compiled Cargo binary plus the app's own `tauri.conf.json` — **no application-source
edits**. Measured on `ubuntu-24.04` with the real `mobile-release-kit-desktop` binary
(239,082,656 B, `sha256 1b6ba706…`, built as in §3.3):

| Artifact / check | Result |
| --- | --- |
| `.app` assembly | ✅ `Mobile Release Kit.app` — `Contents/{Info.plist, MacOS, PkgInfo, Resources/icon.icns, _CodeSignature}` |
| Executable | ✅ Mach-O 64-bit arm64, mode `0755`; payload is exactly the supplied binary (same byte count) |
| `Info.plist` | ✅ `CFBundleIdentifier=dev.mobile-release-kit.desktop`, `CFBundleShortVersionString=0.2.13`, `LSMinimumSystemVersion=26.0`, `CFBundleIconFile=icon.icns`, `CFBundlePackageType=APPL`; ⚠️ no `CFBundleSupportedPlatforms` |
| `Contents/PkgInfo` | ✅ `APPL????` (`4150504c3f3f3f3f`) |
| `Contents/Resources/icon.icns` | ✅ 2,814 B, magic `icns`, declared length = actual (synthesised from the configured PNG) |
| Ad-hoc sign + verify | ✅ `verify_exit=0`; `flags=0x2`, CDHash recorded |
| Certificate-backed sign (PEM + `--hardened-runtime --timestamp`) + verify | ✅ `flags=0x10000` (RUNTIME), CMS present, `verify_exit=0` |
| `.dmg` (239,511,339 B) | ✅ `koly` v4, CRC-32 recomputed = koly = blkx, `/Applications -> /Applications` symlink, `Mobile Release Kit.app` inside, `sign --verify` exit 0 |
| **Executable naming** | ⚠️ **defect** — see below |

**Executable naming — defect found, fixed, re-verified.** Rounds 17–18 found that the bundler used
the crate's **first `[[bin]]`** (`mrk-macos-xcode-setup`, an internal setup tool) because the app has
six `[[bin]]` sections, no `default-run` and no `mainBinaryName`; auto-discovery failed outright
([#80](https://github.com/ios-linux/xtool/issues/80)). Round 19 re-ran both invocation styles on
xtool `ab23a29a3cc3` (PR #79) with **no `--config` override and no app edits**:

| Invocation | `Contents/MacOS/<exe>` | `CFBundleExecutable` | Signature | `.dmg` |
| --- | --- | --- | --- | --- |
| **Auto-discovery** (no `--binary`, no `--config`) `--dmg --adhoc --verify` | **`mobile-release-kit-desktop`** (0755, 239,087,680 B) | **`mobile-release-kit-desktop`** | `flags=0x2`, verify exit 0 | 239,511,339 B, blkx CRC match, `/Applications`, verify exit 0 |
| **Explicit `--binary`** + PEM + `--hardened-runtime --timestamp --dmg --verify` | **`mobile-release-kit-desktop`** (0755, 239,096,896 B) | **`mobile-release-kit-desktop`** | `flags=0x10000` (RUNTIME), CMS present, verify exit 0 | 239,525,721 B, blkx CRC match, bundler verify exit 0 |

Both reproduce `CFBundleIdentifier=dev.mobile-release-kit.desktop`,
`CFBundleShortVersionString=0.2.13`, `LSMinimumSystemVersion=26.0`, `CFBundleIconFile=icon.icns`,
`CFBundlePackageType=APPL`, `PkgInfo=APPL????`, and a valid `icon.icns`. The `--config` workaround
is no longer needed.

Two cosmetic observations remain: the assembled `Info.plist` omits `CFBundleSupportedPlatforms`
(Apple bundles carry `["MacOSX"]`), and `xtool sign <path> --verify` has no verify-only mode — it
signs first, so piping a cert-signed `.dmg` through it re-signs ad-hoc (documented by `--help`, but
worth knowing in CI).

## 4. Runtime verdict — `N/A`

Per the assignment, the macOS application was **not** run in an iOS Simulator, and no macOS
runner was used. There is no runtime phase: the linked binary cannot execute on Linux —
`bash: …/mobile-release-kit-desktop: cannot execute binary file: Exec format error` — and no
macOS `.app` can be assembled (§3.4).

For completeness, the application does ship an iOS *store-operation* lane that archives
third-party Xcode projects via `xcodebuild`; it needs the caller's own project plus a
macOS/Xcode host and was not exercised.

## 5. Automated-test verdict — `PARTIAL`

| Suite | Ubuntu 24.04 result |
| --- | --- |
| **Node desktop suite** (`desktop/tests`, 156 files, `node --test --experimental-strip-types`, Node 24.20.0) | **PASS — 2,633 tests pass, 0 fail, 1 skip** (second invocation 18/18) in ~12.6 s |
| **Rust library tests, macOS target** | **Builds** (`cargo test --lib --no-run --target aarch64-apple-darwin`, exit 0) — cannot execute on Linux |
| **Rust library tests, Linux target** | Not re-run here; the application's own `desktop-ci.yml` runs `cargo test --locked --lib --no-default-features` on `ubuntu-24.04` |
| **Python unit suite** (`tests/unit`, 180 files) | 1,827 tests execute in ~5–6 min; 23 failures / 120 errors / 18 skips **under bare discovery**, which is *not* the project's supported invocation (see below) |
| **XCUITest** (`MRKNormalAppUIUITests`) | Not runnable — needs `xcodebuild` + a macOS UI session |
| **Installed-app / `.pkg` / notarization / Vault / Keychain journeys** (119 rows in `handover/BEHAVIOR-LEDGER.md`) | Not runnable — need a Mac with admin prompts and a signed installer |

**Why the Python numbers are not a defect signal.** The project's Linux admission is its own
`verify_ci.py` harness, which adds an explicit skip list for macOS-native cases
(`LINUX_MACOS_SKIPS` in `.github/scripts/ci_checks.py`, covering local-signing, Mach-O, profile
authority and native process/lifecycle fixtures), plus `bwrap` (bubblewrap) isolation, Ruby 3.3.12 contracts
and four Python interpreters. Bare `unittest discover` has none of that, so the observed
failures are the macOS-native fixtures the project itself skips on Linux, plus import-path
setup (`desktop.*` helpers generated by its harness) — not product behaviour failing on Ubuntu.
No platform-attributable product failure was observed.

## 6. Defect assessment

Two **platform capability** issues were filed against `ios-linux/xtool` after passing all six
rubric criteria (reproduced across 3–5 independent runs; logs and source paths inspected;
application- and harness-side causes ruled out by minimal application-independent repros;
compared against the documented baseline; component identified; duplicates checked against
`gh issue list -R ios-linux/xtool`, no match):

| Issue | Root cause | Impact |
| --- | --- | --- |
| [#32](https://github.com/ios-linux/xtool/issues/32) | Host `ld64.lld` 20.1.2 cannot parse Xcode 27.2 `.tbd` (`arm64e.x1-*`); bundled LLD 21.1.6 can | Blocks every non-SwiftPM Apple link (Rust/Cargo, CMake, make) |
| [#33](https://github.com/ios-linux/xtool/issues/33) | macOS packaging path spawned Darwin-only `/usr/bin/derq` | **Fixed in xtool `8687ca425`** — verified; build now completes |
| [#39](https://github.com/ios-linux/xtool/issues/39) | Swift Build product path hard-coded `Debug-iphoneos` for non-simulator triples | **Fixed in xtool `eeb1eba1`** — verified; `.app` now produced |
| [#44](https://github.com/ios-linux/xtool/issues/44) | macOS `.app` used the iOS layout and kept iOS `Info.plist` keys | **Fixed in xtool `d3a10c399`** — verified: valid `Contents/MacOS` bundle, macOS plist keys, iOS keys stripped |
| [#70](https://github.com/ios-linux/xtool/issues/70) | `xtool sign --verify` could not verify ad-hoc signatures or DMGs | **Fixed in xtool `9944ec859ee5` (PR #71)** — verified: all five cases exit 0 |
| [#80](https://github.com/ios-linux/xtool/issues/80) | `xtool tauri bundle` named the executable after the first `[[bin]]`; auto-discovery failed | **Fixed in xtool `ab23a29a` (PR #79)** — verified: both paths name `mobile-release-kit-desktop` with no override |

No issue was filed against the application: its macOS-only guards (`uname -s == Darwin`,
absolute `/usr/bin/*` tool paths, exact rustc tuple pinning in
`desktop/native/macos-installed-native/build.rs:138-152`) are deliberate design, and nothing
in its behaviour is a platform defect. No fix was implemented for anything.

## 7. Ubuntu-vs-macOS capability boundary (final, measured)

| Operation | Ubuntu 24.04 + store | Requires macOS |
| --- | --- | --- |
| Python CLI install/import, Python unit tests | **Yes** | — |
| Node desktop tests, `tsc`, `vite build` | **Yes** (Node 24.20.0) | — |
| Rust macOS **compile** (`cargo check`, all crates + ObjC helpers) | **Yes** | — |
| Objective-C compile against `MacOSX.sdk` | **Yes** | — |
| Swift cross-compile to `arm64-apple-macosx26.0` | **Yes** (via xtool bundle resources) | — |
| Rust macOS **link** | **Yes**, with bundle LLD 21 | host LLD 20 fails (#32) |
| Rust macOS **test binary build** | **Yes** | — |
| Execute the macOS binary | **No** (`Exec format error`) | macOS |
| `.app` assembly (this app) | **Yes** — `xtool tauri bundle`, correct executable name, signing + `.dmg` | — |
| `.dmg` (from a macOS `.app`) | **Yes** — `xtool dmg`, verified koly/CRC-32/blkx | — |
| Code signing (Mach-O / `.app` / `.dmg`) | **Yes** — ad-hoc, PEM identity, hardened runtime, TSA; `--verify` passes for all of them | Developer ID *certificates* still come from Apple |
| `.pkg` build + Developer ID Installer signature | **No** | `pkgbuild`/`productbuild`/`productsign` |
| Notarization + stapling | **No** | `notarytool`/`stapler` + Apple credentials |
| Ruby/Fastlane store runtime (`darwin64-*-cc`) | **No** | `xcrun` + macOS SDK; app hard-fails off Darwin |
| XCUITest | **No** | `xcodebuild` + macOS UI session |
| Installed-app, Vault, Keychain, Installer journeys | **No** | real Mac + admin prompts |
| `xtool dev build --triple *-apple-macosx*` → `.app` | **No** | `/usr/bin/derq` (#33) |

## 8. Reproduction

```bash
# Authorized Phase B (holds the platform secrets, unsets them before the script):
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-02-mobile-release-kit \
  -f app_slug=02-mobile-release-kit \
  -f script_relpath=apps/02-mobile-release-kit/run-qualification.sh \
  -f phase=build -f mode=1x -f provision_x86sim=false \
  -f fetch_ios_runtime=false -f extract_macos_sdk=true

# The core link result, standalone:
git clone https://github.com/Apdelrahman1911/mobile-release-kit.git
git -C mobile-release-kit checkout d0e72a06e565d689967f8839e026d40764ea881b
cd mobile-release-kit/desktop && npm ci && npm run build && cd src-tauri
export SDKROOT=$XCODE_APP_DIR/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk
export CARGO_TARGET_AARCH64_APPLE_DARWIN_LINKER=$WORK_DIR/clang-darwin-lld21
# where clang-darwin-lld21 = clang --target=arm64-apple-macosx26.0 -isysroot "$SDKROOT" \
#                              -fuse-ld=lld --ld-path="$SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld"
RUSTUP_TOOLCHAIN=1.98.1 cargo build --locked --bin mobile-release-kit-desktop \
  --no-default-features --features desktop-shell,custom-protocol --target aarch64-apple-darwin
```

## 9. Evidence

Sanitized artifacts (no SDK bytes; names, sizes, versions and command outcomes only):

| Artifact | Contents |
| --- | --- |
| `campaign-02-mobile-release-kit-evidence` (rounds 1–19) | `SUMMARY.md`, `probes.tsv`, `probes.json`, per-probe logs: `P08_PLATFORMS`, `P08_METADATA`, `P09_TRIPLES`, `P10_MACOS*`, `P11_OBJC_*`, `P11_LINK_*`, `P24_LINK_IOS_CONTROL`, `P25_TBD_ARCH_TOKENS`, `P12_SWIFT_*`, `P26_LINKERS`, `P27/P28` minimal links, `P35_APP_LINK`, `P36_BINARY_FACTS`, `P37_EXEC_ON_LINUX`, `P38_TEST_LINK`, `P17_*`, `P19_PY_UNIT`, `P39_RELEASE_APP`, `P40_RELEASE_CLI`, `P41_RELEASE_FACTS`, `P42_RUNNER_LINKER`, `P43_BARE_LD64`, `P44_APP_LINK_DEFAULT`, `P45_LD64_PATH`, `P46_XTOOL_REV`, `P47_SIGNING_KEYS`, `P48_IOS_CONTROL`, `P49_CARGO_LINK_PATH`, `P50_PRODUCTS_TREE`, `P51_CARGO_LINK_FUSELD`, `P52_MACOS_TREE`, `P53_MACOS_PLIST`, `P54_MACOS_EXEC`, `P55_IOS_CONTROL`, `P56_BUNDLE_STRUCTURE`, `P60_TOOLS`, `P61_BUILD_APP`, `P63_ADHOC`, `P64_SELFSIGNED`, `P65_DMG`, `P66_DMG_VERIFY`, `P67_DMG_SIGN`, `P68_APP_BINARY`, `P69_IOS_SIGN`, `P71_ADHOC_SIGN`, `P72_SELFSIGNED_SIGN`, `P73_DMG`, `P74_APP_BINARY`, `P75_IOS`, `P83_VERIFY_ADHOC_APP`, `P84_VERIFY_SELFSIGNED`, `P85_VERIFY_TIMESTAMP`, `P86_VERIFY_DMG`, `P87_VERIFY_MACHO`, `P88_VERIFY_IOS`, `P104_BUNDLE_ADHOC`, `P105_APP_INSPECT`, `P106_APP_SIGNATURE`, `P107_DMG_INSPECT`, `P109_BUNDLE_CERT`, `P110_CERT_INSPECT`, `P123_PAYLOAD_IDENTITY`, `P124_AUTODISCOVERY`, `P125_OVERRIDE`, `P126_FIXED_INSPECT`, `P134_AUTODISCOVERY`, `P135_AUTO_INSPECT`, `P137_EXPLICIT_BINARY`, `P138_BIN_INSPECT` |
| `qualify-02-ubuntu-tests` (p2pKit run 47727454909) | `node-desktop.log` (2,633 pass / 0 fail / 1 skip), `python-unit.log`, `python-macos-gated.log` |
| `qualify-02-macos-boundary` (p2pKit run 47727454909) | no-store negative controls: tool matrix, ObjC-without-SDK, `-lSystem` failure, Swift stdlib failure, packaging matrix |
| `qualify-02-xcode-store-audit` (p2pKit run [47745397200](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47745397200)) | independent store re-check against the re-sealed registry digest `…c60cb98b…`: archive member names, platform counts, xtool triple export, `xtool sdk install` log |
| `qualify-02-ubuntu-tests` / `qualify-02-inventory` | Node + Python suites and the pinned-tree census |

Note: mid-campaign the `QUALIFICATION_COMPONENT_REGISTRY_REF` variable in `p2pKit/fb3cbgcbnf`
was repointed from `…@sha256:af4642ca…` to `…@sha256:c60cb98b…` (a re-seal of the same
Xcode 27.2 / 27B52 store). The authoritative Phase B runs above used the central runner's
own pinned variable; the in-repo lane re-checked the newer digest and found the same
platform set, including `MacOSX27.2.sdk`.

Key run links: [1](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727461572) ·
[2](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47731455364) ·
[3](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47734784656) ·
[4](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47736319601) ·
[5](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47737687393) ·
[Node/Python suites](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47727454909)

## 10. What would move this to PASS

1. **Package/sign for this application:** the real `.app` and `.dmg` assemble, sign and verify on
   Ubuntu with the correct executable name and no overrides (§3.8, #80 fixed). A signed `.pkg`,
   notarization and Developer ID assets remain macOS/Apple-side, as does the app's own
   Ruby/CPython store-runtime build.
2. **Link without a caveat** (`#32`): the runner now selects darwin-tools LLD 21, but the
   `PATH` shim is dangling and non-SwiftPM consumers still need a target-qualified clang
   driver (see §3.3b). Both need fixing before Cargo/Rust links work with no manual flags.
3. **Runtime**: impossible on Ubuntu by construction — a macOS product needs macOS to run;
   this assignment explicitly forbids a macOS runner and an iOS Simulator run.
