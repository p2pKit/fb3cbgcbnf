# Phase A — Source & feature inspection: Mobile Release Kit

Independent, strictly read-only qualification. Application pinned at
`Apdelrahman1911/mobile-release-kit@d0e72a06e565d689967f8839e026d40764ea881b`
(2026-12-04, `main`). MIT licensed, public repository, 4,292 tracked files, ~165 MiB working tree.

Assignment: **can the macOS build of this application be produced, and can its automated
tests run, on a stock `ubuntu-24.04` GitHub-hosted runner** — with `xtool`
`4af76c88`, LLVM/Clang 20, Swift 6.4.3 and the encrypted Xcode 27.2 (27B52) OCI
store, and with **no macOS runner** and **no iOS Simulator phase**.

---

## 1. What the application actually is

The campaign table labels this application "mobile release kit". It is **not** an
iOS application and contains **no Swift app target, no `Package.swift`, no
`xtool.yml`, and no Podfile**:

| Layer | Technology | Files |
| --- | --- | --- |
| Release CLI / policy engine | Python ≥ 3.11, package `mobile_release` | 399 source modules |
| Store lanes | pinned Ruby 3.3.12 + Fastlane (Google Play, App Store Connect) | 34 `fastlane/` files |
| Desktop application | Rust 1.98.x + Tauri 2 + React/TypeScript (Vite) | 13 Cargo crates, 156 Node test files |
| Desktop native helpers | Objective-C / C against Cocoa, AppKit, ServiceManagement | 24 `.m`/`.c` sources (+9 headers) |
| Embedded runtime | CPython built from source on macOS, statically linked | `desktop/cpython-source-inputs`, `desktop/macos-cpython-source-inputs` |
| Distribution | `.app` → `.dmg` → signed `Install.pkg` / `Remove.pkg`, notarized | `desktop/packaging/macos-*.md`, 50 workflows |

So the macOS "application build" is a **Rust + Tauri + Objective-C + embedded
CPython + Xcode UI-test + Apple notarization** pipeline, not a Swift/iOS build.
`xtool` is a tool that builds SwiftPM/packaged Swift application bundles; this
product has no SwiftPM graph for `xtool` to consume. That is a structural
inapplicability, not a defect (see §6).

## 2. Target identity

| Item | Value |
| --- | --- |
| macOS deployment target | `26.0` (`MACOSX_DEPLOYMENT_TARGET=26.0`, `-mmacosx-version-min=15.0` for the native C/ObjC helpers) |
| Architectures | `aarch64-apple-darwin` (primary), `x86_64-apple-darwin` (Intel) |
| Bundle IDs | `dev.mobile-release-kit.desktop`, `…desktop.android-register` |
| Desktop version | 0.2.13 (CLI 0.3.0) |
| Hosted reference runner used by the app itself | `macos-26`, `macos-26-intel` |

## 3. macOS build system, step by step

The application's own macOS pipeline (`desktop-ci.yml`, `desktop-macos-*`,
`desktop/packaging/macos-*.md`, `desktop/tools/macos_*.py`) performs:

1. **Frontend build** — `tsc --noEmit` + `vite build` (Node ≥ 22.12). Host-independent.
2. **Rust compile/link** — `cargo build --locked --bin mobile-release-kit-desktop`
   for each Darwin target, with `cargo`/`rustc` 1.98.1 (arm64) / 1.98.0/1.98.1 (Intel)
   and `rust-version = 1.88`.
3. **Objective-C/C compile** — the `mrk-macos-installed-native` crate's `build.rs`
   invokes `cc` over `src/*.m`, `src/*.c` with `-mmacosx-version-min=15.0`
   (`desktop/native/macos-installed-native/build.rs:342`); imports are
   `Foundation`, `AppKit`, `ServiceManagement`, `Security`, `ApplicationServices`,
   `CoreFoundation`, `dispatch`.
4. **Tauri bundle assembly** — macOS `.app` with `Contents/MacOS`, `Info.plist`,
   `Resources`, embedded `dist/`, ad-hoc/Developer-ID signing of nested code.
5. **Embedded CPython** — CPython configured/compiled with the macOS sysroot, then
   signed into the bundle (`desktop/tools/macos_cpython_source_build.py`,
   `desktop-macos-cpython-source-build*.yml`).
6. **Store runtime** — Ruby 3.3.12 + OpenSSL 3.5.9 + libyaml built with
   `xcrun --sdk macosx --find clang` and `darwin64-arm64-cc`
   (`desktop/tools/build_macos_store_runtime.sh:12,15,38`). The script **hard-fails
   unless `uname -s` is `Darwin`** (exit 69) and unless the build account is non-root.
7. **Packaging/signing** — `pkgbuild`/`productbuild` → `productsign` →
   `xcrun notarytool` → `xcrun stapler staple`; `hdiutil` for the DMG;
   `codesign --verify --strict --deep` readback (`desktop/tools/macos_release_media.py:82,100,114,140`).
8. **UI test** — `desktop/native/macos-normal-ui/MRKNormalAppUI.xcodeproj`, an
   XCUITest target driven by `desktop/tools/macos_normal_ui_runner.py` under
   `xcodebuild`.

Hard-coded macOS tool invocations in application Python (count of `/usr/bin/<tool>`):

| tool | refs | tool | refs |
| --- | ---: | --- | ---: |
| `codesign` | 60 | `xcodebuild` | 6 |
| `hdiutil` | 50 | `pkgbuild` | 6 |
| `xcrun` | 32 | `productsign` | 2 |
| `security` | 23 | | |

These are unconditional `/usr/bin/*` paths, not `PATH` lookups, so no Linux
shim can intercept them.

## 4. Automated test inventory

| Suite | Files | Runs on ubuntu-24.04? |
| --- | ---: | --- |
| Python `tests/unit` (`unittest`) | 180 files / 8,095 `test_` methods across `tests/` | **Yes** — pure Python contracts, no Apple input |
| Python `tests/desktop` | 280 files | Partly: platform-gated cases assert `sys.platform == "darwin"`; macOS-native cases cannot run |
| Python `tests/workflow` | fixtures/harness | Yes (harness) |
| Node `desktop/tests/*.test.mjs` | 156 files, `node --test --experimental-strip-types` | **Yes** |
| Rust `cargo test --lib --no-default-features` | desktop crate | **Yes** — the app's own `desktop-ci.yml` runs this on `ubuntu-24.04` |
| Swift XCUITest (`MRKNormalAppUIUITests`) | 1 target | **No** — needs `xcodebuild` + a macOS UI session |
| Installed-app / pkg / notarization / Vault / Keychain journeys | `handover/BEHAVIOR-LEDGER.md` (119 cases) | **No** — need a real Mac with admin prompts |

The application already ships an Ubuntu lane (`ci.yml` → `test-linux`,
`desktop-ci.yml` → `native (ubuntu-24.04)`), which is why the Ubuntu-testable
fraction is real and measurable rather than hypothetical.

## 5. External dependencies that are macOS-only

| Dependency | Why it cannot be satisfied on Ubuntu |
| --- | --- |
| macOS SDK (`MacOSX*.sdk`, `libSystem.tbd`, Cocoa/AppKit/WebKit `.tbd` + headers) | Apple-proprietary; the only lawful source is Xcode on Apple hardware. Needed for `cc` ObjC, `cargo` link, Tauri `.app`, CPython sysroot, Ruby store runtime. |
| `xcodebuild` | Absent from Linux; needed for the XCUITest target and the CLI's `ios archive/export` lane. |
| `hdiutil` | APFS/HFS+ DMG creation and attach/verify; no Linux equivalent produces a Gatekeeper-acceptable UDIF image. |
| `pkgbuild` / `productbuild` / `productsign` | Flat `.pkg` construction and Developer ID Installer signature. |
| `codesign` | Mach-O and bundle signature creation/validation, nested-code sealing. |
| `xcrun notarytool` / `xcrun stapler` | Notarization submission and offline ticket stapling. |
| Developer ID certificates + notary credentials | Apple-issued secrets; out of scope here and not provisioned. |

## 6. Read-only `xtool` macOS capability audit (pinned `4af76c88`)

Inspected read-only at `/root/.t3/scratch/2026-12-04-make-a-new-folder-in-4d03bfca/repos/xtool`
(same pinned revision as the OCI image).

**What exists for macOS**

- `Sources/XToolSupport/SDKBuilder.swift:560` — the SDK importer knows a `macOS = "MacOSX"` platform.
- `Sources/XToolSupport/SDKBuilder.swift:566` — it maps `arm64-apple-macosx`, `x86_64-apple-macosx`.
- `Sources/XToolSupport/SDKBuilder.swift:650` — a macOS SDK is **required** unless the
  operation is `.app` + `.buildSlim` (`allowsIOSOnly`), i.e. the "slim, iOS-only" store.
- `Sources/PackLib/Packer.swift:234` — `cfBundleSupportedPlatforms` maps a `macos`/`macosx`
  triple to `["MacOSX"]`.

**What does not exist for macOS**

- `Sources/PackLib/AppleBuildDestination.swift:8-10` — the destination model has exactly two
  platforms: `iPhoneSimulator` and `iPhoneOS`.
- `Sources/PackLib/AppleBuildDestination.swift:84` — any triple that is not
  `arm64/x86_64-apple-ios[-simulator]` throws
  `"Unsupported Apple destination triple"`. This is the path used by `xtool.yml` v2 /
  Option A (`OriginalHostBuildOperation`), so **`xtool.yml v2 has no macOS target**.
- `Sources/PackLib/Packer.swift:29-33` — the generated builder package declares
  `platforms: [.iOS(deploymentTarget)]` only.
- `Sources/PackLib/BundleAssembler.swift:716` — the assembled bundle always sets
  `LSRequiresIPhoneOS = true`, and `UIRequiredDeviceCapabilities` / iOS-shaped
  `Info.plist` keys are written unconditionally.
- `Sources/PackLib/Planner.swift:327` — the app payload is placed at the bundle **root**
  (iOS layout), never `Contents/MacOS`.

**Conclusion of the audit:** `xtool` can *import* a macOS SDK if one is present in the
Xcode tree it is given, and it can label a bundle `MacOSX`, but it cannot produce a
launchable macOS application bundle and its modern (`v2`) path rejects macOS triples
outright. Even in the best case this is irrelevant here: the application has no
SwiftPM graph, and its product is a Rust/Tauri/ObjC/CPython bundle.

## 6a. Empirical addendum — measured on ubuntu-24.04 with the real store

Measured through `campaign-14app-runner.yml` (run `47727461572`) with
`extract_macos_sdk=true`. Names, sizes and versions only — no SDK bytes were copied.

| Question | Answer |
| --- | --- |
| Does the pinned store contain a macOS SDK? | **Yes.** `MacOSX.platform` with `MacOSX.sdk` (`CanonicalName=macosx27.2`, `Version=27.2`, 888,520,828 B), plus `iPhoneOS.sdk` and `iPhoneSimulator.sdk`. The store is **not** iOS-only. |
| Does `xtool sdk install --slim` import macOS? | **Yes.** `swift-sdk.json` `targetTriples` = `arm64-apple-ios`, `arm64-apple-ios-simulator`, `x86_64-apple-ios-simulator`, **`arm64-apple-macosx`**, **`x86_64-apple-macosx`**, with `sdkRootPath` → `MacOSX27.2.sdk`. |
| Does `xtool dev build --triple arm64-apple-macosx26.0` work? | **Partly.** The v1 (`Packer`) path compiles the package for the macOS triple, then fails at `ProcessProductPackagingDER`: `unable to spawn process '/usr/bin/derq'`. See §6b. |
| Does the v2 / `xtool.yml` path support macOS? | **No.** `AppleBuildDestination.resolve` throws `Unsupported Apple destination triple`. |

## 6b. Measured xtool macOS blockers

1. **`/usr/bin/derq` is Darwin-only.** `xtool dev build --triple arm64-apple-macosx26.0`
   reaches `ProcessProductPackagingDER` and dies with
   `error: unable to spawn process '/usr/bin/derq' (No such file or directory)`.
   No `derq` exists in the Linux-hosted store, so no macOS `.app` can be sealed even
   though compilation succeeded.
2. **The *host* `ld64.lld` (Ubuntu LLVM 20.1.2) cannot parse Xcode 27.2 stubs.**
   `ld64.lld -arch arm64 -platform_version macos 26.0 26.0 -syslibroot MacOSX.sdk …
   -lSystem` → `could not load TAPI file …/libSystem.tbd: malformed file` /
   `unknown architecture` on the `arm64e.x1-macos` (and `arm64e.x1-maccatalyst`)
   spellings. The **iPhoneOS** stubs fail identically (`arm64e.x1-ios`), so this is a
   TAPI-spelling gap in LLD 20, not a macOS-specific one. xtool's own SwiftPM path is
   unaffected because it drives the **darwin-tools bundle's LLD 21.1.6**
   (`$SWIFT_SDK_BUNDLE/toolset/bin/ld64.lld`), which parses both and links both.
   Filed as `ios-linux/xtool#32`.
3. **`swiftc` cross-compilation to macOS itself works** through the bundle:
   `swiftc -target arm64-apple-macosx26.0 -sdk MacOSX.sdk -resource-dir
   <bundle>/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift -typecheck`
   exits 0.

## 7. Encrypted Xcode 27.2 store — what the baseline does and does not say

- The pinned OCI reference is
  `ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…b74c`.
- The campaign baseline warns that `xtool sdk install --slim` may target iOS only and that
  Agent 02 must verify `MacOSX.platform` empirically. **It is resolved in §6a: the pinned
  store does contain `MacOSX.platform` / `MacOSX.sdk`.**
- The reference project documents two seals for the same Xcode: an **iOS-only**
  package (`sdk_scope: ios-only`, "all macOS/watchOS/tvOS/visionOS SDK trees are outside
  the allowlist") and a `sealed-full-xctrunner` variant kept "for consumers that still
  need the macOS SDK"
  (`cross-mac/docs/LINUX_NATIVE_XCODE_STORE.md`). Its own qualification scripts extract the
  store with `--exclude='MacOSX.platform' --exclude='MacOSX*.sdk'` and then assert absence
  (`cross-mac/scripts/qualification/xtool-v2-parity.sh:24,28`).
- Therefore the presence of `MacOSX.platform` in **our pinned digest** is an empirical
  question. Probe **P08** answers it by listing archive member *names* only — no SDK
  bytes are read, printed, or uploaded.

**Resolution:** `p2pKit/fb3cbgcbnf` intentionally holds no platform secrets. Phase B runs
through `campaign-14app-runner.yml` in `ios-linux/ios-linux-qualification`, which holds them,
unsets them before invoking this agent's script, and wipes decrypted SDK material
afterwards (BASELINE.md §3). The store was decrypted there with
`extract_macos_sdk=true`; results are in §6a/§6b and REPORT.md.

## 8. Read-only compliance statement

No application file, build configuration, dependency, `xtool`, `x86sim`,
`metal2vulkan`, `ui-test-actions` or Apple SDK/runtime was modified. The application
is cloned at one pinned SHA into `RUNNER_TEMP` per job, verified clean with
`git status --porcelain`, and never patched. All writes are confined to
`apps/02-mobile-release-kit/**` and `.github/workflows/qualify-02-mobile-release-kit.yml`
in `p2pKit/fb3cbgcbnf`.
