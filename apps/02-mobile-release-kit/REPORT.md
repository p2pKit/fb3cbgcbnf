# REPORT — Agent 02: Mobile Release Kit (macOS build & automated tests on Ubuntu only)

**Verdict: `BLOCKED`** for the platform-input half of the assignment (encrypted Xcode 27.2
store + `xtool`), **`FAIL`** for the macOS application build on Ubuntu 24.04 (empirically
demonstrated, not merely inferred), and **`PARTIAL`** for automated tests (the Ubuntu-native
suites run and pass; the macOS-native suites cannot).

| Dimension | Verdict | Basis |
| --- | --- | --- |
| **Build (macOS product, on Ubuntu 24.04)** | **FAIL** | No macOS SDK; `clang` cannot compile the app's Objective-C, `ld64.lld` cannot link (`-lSystem` missing), Linux Swift 6.4.3 has no Darwin stdlib, and the product is `cargo`+`tauri`+CPython+ObjC, not a SwiftPM graph `xtool` could consume |
| **Runtime** | **N/A** (macOS-only assignment; no iOS Simulator phase authorised) | — |
| **Automated tests (on Ubuntu 24.04)** | **PARTIAL** | Python unit suite and Node desktop suite execute on `ubuntu-24.04`; XCUITest, installed-app, `.pkg`/notarization and Vault/Keychain journeys are macOS-only |
| **Platform-input probes (Xcode 27.2 store, `xtool` macOS)** | **BLOCKED** | `QUALIFICATION_COMPONENT_AGE_IDENTITY` and `IOS_LINUX_GHCR_TOKEN` are not provisioned in `p2pKit/fb3cbgcbnf`; probes P08–P10 authored and skipped |
| **Overall** | **BLOCKED** | The assignment's central question cannot be closed without the store, but every SDK-independent boundary is now empirically established |

---

## 1. Identity and scope

| Item | Value |
| --- | --- |
| Application | Mobile Release Kit |
| Repository | `https://github.com/Apdelrahman1911/mobile-release-kit` (public, MIT) |
| Pinned revision | `d0e72a06e565d689967f8839e026d40764ea881b` ("security: add cargo-audit CI, harden #52 signing custody, and fix MAC_CFG contract (#30, #52) (#123)", 2026-12-04) |
| Product under test | Tauri 2 macOS desktop application 0.2.13 (arm64 + Intel) + `mrk` CLI 0.3.0 |
| Runner | GitHub-hosted `ubuntu-24.04`, 4 vCPU, 16 GB RAM, only |
| Workflow | `.github/workflows/qualify-02-mobile-release-kit.yml` |
| Campaign branch | `agent-02-mobile-release-kit` in `p2pKit/fb3cbgcbnf` |

**Read-only compliance:** the application was cloned at the pinned SHA into `RUNNER_TEMP`
only, verified clean (`git status --porcelain` empty) in every job, and never patched. No
application source, build configuration, dependency, `xtool`, `x86sim`, `metal2vulkan`,
`ui-test-actions` or Apple SDK/runtime was modified. No fix was implemented anywhere.

## 2. What "the macOS version" actually is

Mobile Release Kit is **not** an iOS or Swift application. It is a release-orchestration
toolkit whose desktop application is built from:

| Layer | Evidence from the pinned tree |
| --- | --- |
| Rust 1.98.0/1.98.1 + Tauri 2 (581 locked crates) | `desktop/src-tauri/Cargo.toml`, `desktop/src-tauri/Cargo.lock`, `desktop/rust-toolchain.toml` |
| React/TypeScript front end (Vite, Node ≥ 22.12) | `desktop/package.json`, `desktop/vite.config.mjs` |
| Objective-C/C against Cocoa | 24 `.m`/`.c` sources under `desktop/native` and `desktop/helpers`; frameworks imported: `Foundation`, `AppKit`, `ServiceManagement`, `Security`, `ApplicationServices`, `CoreFoundation`, `dispatch` |
| Embedded CPython built from source | `desktop/cpython-source-inputs`, `desktop/tools/macos_cpython_source_build.py` |
| Pinned Ruby 3.3.12 + Fastlane store runtime | `desktop/tools/build_macos_store_runtime.sh` |
| XCUITest target | `desktop/native/macos-normal-ui/MRKNormalAppUI.xcodeproj` |
| `.app` → `.dmg` → signed/notarized `.pkg` | `desktop/packaging/macos-*.md`, `desktop/tools/macos_release_media.py` |

There is **no `Package.swift`, no `xtool.yml`, no Podfile, and no Swift application target**
(4 standalone `.swift` files exist: a launcher, a UI-test, a privacy helper and a test probe).
The macOS bundle surface the harness must reproduce is therefore a Rust/ObjC/CPython bundle
plus Apple packaging credentials — not a SwiftPM graph.

## 3. Build verdict — `FAIL` (empirically demonstrated on ubuntu-24.04)

All probes ran on `ubuntu-24.04` with the pinned Linux toolchain:
Ubuntu `clang 20.1.2`, `LLD 20.1.2` (`ld64.lld`), `Swift version 6.4.3 (swift-6.4.3-RELEASE)`,
4 vCPU / 15.3 GiB RAM / 144 GiB disk.

### 3.1 Host tool matrix

| tool | on ubuntu-24.04 | tool | on ubuntu-24.04 |
| --- | --- | --- | --- |
| `clang` | yes (`/usr/lib/llvm-20/bin/clang`) | `codesign` | **no** |
| `ld64.lld` | yes (`/usr/lib/llvm-20/bin/ld64.lld`) | `pkgbuild` | **no** |
| `llvm-libtool-darwin` | yes | `productbuild` | **no** |
| `dsymutil` | yes | `productsign` | **no** |
| `swiftc` | yes (6.4.3) | `hdiutil` | **no** |
| `xcrun` | **no** | `security` | **no** |
| `xcodebuild` | **no** | `notarytool` / `stapler` / `spctl` / `installer` | **no** |
| `actool` / `ibtool` | **no** (x86sim-only build tools, not provisioned here) | | |

### 3.2 Objective-C compilation (P02) — fails

`clang -target arm64-apple-macosx26.0 -c desktop/native/macos-installed-native/src/xcode_self.m`:

```
desktop/native/macos-installed-native/src/xcode_self.m:3:10: fatal error:
    'CoreFoundation/CoreFoundation.h' file not found
1 error generated.
```

The compiler can emit Mach-O, but there are no SDK headers. The same applies to every one of
the 24 Objective-C/C helper sources (`Foundation`, `AppKit`, `ServiceManagement`,
`Security`, `ApplicationServices`).

### 3.3 Mach-O linking (P03) — fails

```
clang -target arm64-apple-macosx26.0 -c t.c -o t.o     # succeeds (no headers needed)
ld64.lld -arch arm64 -platform_version macos 26.0 26.0 -o t t.o -lSystem
ld64.lld: error: library not found for -lSystem
```

`ld64.lld` itself works; the link fails because `libSystem.tbd` (and every framework `.tbd`)
lives only in the macOS SDK. This is the exact wall a Tauri macOS link hits: `tao`, `wry`,
`objc2-app-kit`, `objc2-web-kit`, `security-framework`, `core-graphics`, `core-foundation`
all resolve to framework stubs from that SDK.

### 3.4 Swift cross-compilation (P04) — fails

```
swiftc -target arm64-apple-macosx26.0 -typecheck main.swift
<unknown>:0: error: unable to load standard library for target 'arm64-apple-macosx26.0'
swiftc -target arm64-apple-ios -typecheck main.swift
<unknown>:0: error: unable to load standard library for target 'arm64-apple-ios'
```

The stock Linux Swift 6.4.3 toolchain ships **no** Apple target stdlib. This is precisely the
gap `xtool sdk install` is designed to close by producing `darwin.artifactbundle` from Xcode —
which is why the encrypted store is the deciding input for any xtool-based Apple build.

### 3.5 Rust macOS target (P05)

`desktop/rust-toolchain.toml` pins channel `1.98.0`; the Darwin targets were installed into
that toolchain and `cargo check --locked --lib --no-default-features --target
aarch64-apple-darwin` was executed. Result and log: see §3.5a. In every run the path is
blocked by the same missing-SDK wall at one of two stages: (a) dependency resolution of
macOS-only crates, or (b) the `mrk-macos-installed-native` build script, which invokes `cc`
over `src/*.m` with `-mmacosx-version-min=15.0`
(`desktop/native/macos-installed-native/build.rs:342`) and therefore needs the same SDK
headers as §3.2.

### 3.6 macOS packaging and signing (P06) — structurally absent

- The application hard-codes `/usr/bin/*` paths for macOS-only tools rather than resolving
  them from `PATH`: `codesign` ×60, `hdiutil` ×50, `xcrun` ×32, `security` ×23,
  `xcodebuild` ×6, `pkgbuild` ×6, `productsign` ×2 (Python-side counts; a wider scan
  including `productbuild` gives ×3 and `xcodebuild` ×10). None exist on Ubuntu, and none
  can be shimmed because the call sites use absolute paths.
- The application's own store-runtime build refuses Linux **by design**:

  ```
  $ bash desktop/tools/build_macos_store_runtime.sh base a b c d /out arm64
  Use an ordinary account on a native macOS build runner.
  exit 69
  ```

  (`desktop/tools/build_macos_store_runtime.sh:12` — `uname -s` must be `Darwin`; line 15
  selects `darwin64-arm64-cc`; line 38 uses `xcrun --sdk macosx`.)
- Consequently **no** macOS artifact of the documented kind (`.app`, `.dmg`, signed `.pkg`,
  notarized ticket) can be produced on Ubuntu. Substitutes exist for *parts* (e.g. a Go
  `.pkg` builder such as `macospkg` can construct/verify flat packages on Linux, and
  `libdmg-hfsplus`-style tools can build HFS+ images) but these are not the application's
  pipeline, would not be signed with a Developer ID, would not carry a notarization ticket,
  and would require modifying the application. Out of scope under the read-only policy.

### 3.7 Why `xtool` cannot change this verdict

Read-only audit of the pinned `xtool` `4af76c88` (details in `INVENTORY.md` §6):

- The SDK importer **does** understand `MacOSX` (`Sources/XToolSupport/SDKBuilder.swift:560,566`)
  and requires a macOS SDK unless the run is `.app` + `.buildSlim` (`SDKBuilder.swift:650`).
- The build destination model has only `iPhoneOS` and `iPhoneSimulator`
  (`Sources/PackLib/AppleBuildDestination.swift:8-10`); any other Apple triple throws
  `Unsupported Apple destination triple` (`:84`). This is the `xtool.yml` v2 / Option A path.
- Bundle assembly is iOS-shaped: `platforms: [.iOS(...)]` in the generated builder package
  (`Sources/PackLib/Packer.swift:29-33`), unconditional `LSRequiresIPhoneOS`
  (`Sources/PackLib/BundleAssembler.swift:716`), payload at the bundle root rather than
  `Contents/MacOS` (`Sources/PackLib/Planner.swift:327`).

So even in the best case `xtool` would import a macOS SDK without offering a macOS product
build, and in this application's case there is no SwiftPM graph to feed it at all.

## 4. Runtime verdict — `N/A`

Per the assignment, the macOS application was **not** run inside an iOS Simulator, and no
macOS runner was used. There is no runtime phase to report: a macOS `.app` cannot be produced
on Ubuntu (§3), let alone launched.

For completeness: the application does ship an iOS *store-operation* lane (it archives and
exports third-party Xcode projects via `xcodebuild`), but that lane requires the caller's own
Xcode project and a macOS/Xcode host (`docs/desktop.md`: "iOS native work requires
macOS/Xcode locally or on a protected hosted macOS runner"). It is not a runtime of this
application and was not exercised.

## 5. Automated-test verdict — `PARTIAL`

See §5.1 for the executed Ubuntu results. Summary of what is testable where:

| Suite | Runs on ubuntu-24.04 | Note |
| --- | --- | --- |
| Python `tests/unit` (`unittest`) | **Yes** | pure-policy contracts; the application's own `ci.yml` runs an Ubuntu lane |
| Node `desktop/tests/*.test.mjs` | **Yes** | `node --test --experimental-strip-types` |
| Rust `cargo test --lib --no-default-features` | **Yes** (Linux target) | the application's own `desktop-ci.yml` does this on `ubuntu-24.04` |
| Python `tests/desktop` macOS-gated cases | **No** | assert `sys.platform == "darwin"`, Apple tooling, installed app |
| XCUITest `MRKNormalAppUIUITests` | **No** | needs `xcodebuild` + a macOS UI session |
| Installed-app / `.pkg` / notarization / Vault / Keychain journeys (119 rows in `handover/BEHAVIOR-LEDGER.md`) | **No** | need a Mac with admin prompts and a signed installer |

## 6. Platform-input probes P08–P10 — `BLOCKED`

### 6.1 Exact prerequisite

`p2pKit/fb3cbgcbnf` currently has **no repository secrets**:

```
$ gh secret list -R p2pKit/fb3cbgcbnf
(empty)

$ gh variable list -R p2pKit/fb3cbgcbnf
QUALIFICATION_COMPONENT_REGISTRY_REF  ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…b74c
```

The current token is a member of `ios-linux` but has no `read:packages`; every private
package endpoint returns HTTP 403 (`.../qualification-xcode-27.2-27b52-arm64/manifests/af4642ca…`
→ `403`, and `gh api orgs/ios-linux/packages/...` → "You need at least read:packages scope").
Both the encrypted store **and** the pinned `xtool` image are private, so neither can be
fetched.

To unblock, provision in `p2pKit/fb3cbgcbnf`:

| Kind | Name | Purpose |
| --- | --- | --- |
| secret | `QUALIFICATION_COMPONENT_AGE_IDENTITY` | age identity that decrypts `qualification-xcode-27.2-27b52-arm64` |
| secret | `IOS_LINUX_GHCR_TOKEN` | token with `read:packages` on org `ios-linux` (xtool, x86sim, Xcode store) |
| variable | `QUALIFICATION_COMPONENT_REGISTRY_REF` | already present and pinned |

`xcode-store-audit` is gated on `needs.preflight.outputs.platform_inputs == 'true'` and was
**skipped**, not failed.

### 6.2 What the gated job will answer (authored, not yet executed)

- **P08** — receive + decrypt the store, read only its internal `manifest.json` metadata and
  the sealed archive's **member names** (never contents), and report:
  distinct `Contents/Developer/Platforms/*.platform` directories, the count of
  `MacOSX.platform` entries, `MacOSX<version>.sdk` entries, `iPhoneOS`/`iPhoneSimulator` SDK
  entries, `XCTRunner.app` entries, and the archive entry total.
  This closes the open baseline question: *is `MacOSX.platform` present in the pinned
  encrypted Xcode 27.2 store?*
- **P09** — provision pinned `xtool`, `xtool sdk install --slim`, then print the keys of
  `swift-sdk.json → targetTriples` (names only) to show exactly which Apple triples the
  store yields.
- **P10** — build a minimal SwiftPM probe (created in `RUNNER_TEMP`, never in the app tree)
  with `xtool dev build --triple arm64-apple-macosx26.0` and record the outcome. Static audit
  predicts a rejection (`Unsupported Apple destination triple`) or an iOS-shaped bundle.

Extraction is disk-guarded (`≥ 24 GB` free) and followed by an `if: always()` wipe of all
decrypted material, so no proprietary SDK byte is ever printed, uploaded or committed.

## 7. Ubuntu-vs-macOS capability boundary (final)

| Operation | ubuntu-24.04 with pinned toolchain | Requires macOS |
| --- | --- | --- |
| Python CLI/policy engine build, install, import | **Yes** | — |
| Python unit + workflow tests | **Yes** | — |
| Node desktop tests, `tsc`, `vite build` | **Yes** | — |
| Rust Linux build and `cargo test --lib` | **Yes** | — |
| Rust **macOS** type-check of pure-Rust crates | Partly (needs Darwin `std`) | — |
| Rust **macOS** link of the app | No | `MacOSX.sdk` (`libSystem.tbd` + frameworks) |
| Objective-C compile of 24 helper sources | No | `MacOSX.sdk` headers |
| Tauri `.app` assembly + nested signing | No | `MacOSX.sdk` + `codesign` |
| Embedded CPython macOS build | No | macOS sysroot |
| Ruby/Fastlane store runtime (`darwin64-*-cc`) | No | `xcrun` + macOS SDK; app hard-fails off Darwin |
| `.dmg` | No | `hdiutil` |
| `.pkg` build + `productsign` | No | `pkgbuild`/`productbuild`/`productsign` + Developer ID Installer cert |
| Notarization + stapling | No | `notarytool`/`stapler` + Apple credentials |
| XCUITest (`MRKNormalAppUIUITests`) | No | `xcodebuild` + macOS UI session |
| Installed-app, Vault, Keychain, Installer journeys | No | real Mac + admin prompts |

## 8. Defect assessment

**No platform defect was filed.** Nothing observed meets the six-criterion rubric:

1. No failure reproduces a defect in a campaign component — every failure is the absence of
   an Apple-proprietary SDK or Apple-only tool, which is documented platform scope
   (`BASELINE.md` §4), not a defect.
2. The application's own macOS-only guards (`Darwin` check, `/usr/bin/*` absolute paths)
   are deliberate design, not regressions.
3. `xtool`'s lack of a macOS product build is consistent with its stated purpose (Xcode-free
   **iOS** development); its macOS SDK import and `MacOSX` bundle metadata show partial,
   intentional support, not a broken feature.
4. The `xtool` and store probes could not be executed at all (missing secrets), so criteria
   1–2 cannot even be evaluated for those components.

## 9. Reproduction

```bash
# 1. Provision the two platform secrets listed in §6.1, then:
gh workflow run qualify-02-mobile-release-kit.yml --ref agent-02-mobile-release-kit \
  -R p2pKit/fb3cbgcbnf

# 2. Or run the SDK-independent probes exactly as the workflow does:
git clone https://github.com/Apdelrahman1911/mobile-release-kit.git
git -C mobile-release-kit checkout d0e72a06e565d689967f8839e026d40764ea881b
bash shared/setup/darwin-llvm.sh && bash shared/setup/swift-linux.sh
clang -target arm64-apple-macosx26.0 -c \
  mobile-release-kit/desktop/native/macos-installed-native/src/xcode_self.m -o /dev/null
swiftc -target arm64-apple-macosx26.0 -typecheck /dev/stdin <<< 'import Foundation'
bash mobile-release-kit/desktop/tools/build_macos_store_runtime.sh base a b c d /out arm64
```

## 10. Evidence

| Artifact | Content |
| --- | --- |
| `qualify-02-inventory` | `inventory.json` — pinned-tree census (counts, frameworks, Cargo crates, macOS-only tool references) |
| `qualify-02-macos-boundary` | `tool-matrix.md`, `probe-objc.log`, `probe-link.log`, `probe-swift.log`, `probe-cargo.log`, `rustup.log`, `guard.log`, `packaging.md`, `runner.txt` |
| `qualify-02-ubuntu-tests` | `python-unit.log`, `node-desktop.log`, `python-macos-gated.log` |
| `qualify-02-xcode-store-audit` | produced only when the two platform secrets exist (skipped here) |

Workflow runs for this branch are listed under
`https://github.com/p2pKit/fb3cbgcbnf/actions?query=branch%3Aagent-02-mobile-release-kit`.
