# Firefox for iOS — Build-System Compatibility Audit

**Application:** `mozilla-mobile/firefox-ios` @ `8b3f186d830e52ffa9f2582f00f427d9dff06450` (MPL-2.0, public)
**Targets:** `xtool 4af76c88` + `Xcode 27.2 / 27B52` on `ubuntu-24.04`, `x86sim 0b82626e` + runtime `24B8117`
**Method:** every statement below is either **STATIC** (read from the pinned tree through the GitHub API) or **EMPIRICAL** (produced by `.github/workflows/qualify-08-firefox-ios.yml`, which could not execute because the repository secrets are not provisioned — see `CHECKPOINT.md`).

No application file, dependency, toolchain, SDK or runtime was modified or patched to reach any conclusion in this document.

---

## 1. Verdict summary

| Question | Answer | Class |
| --- | --- | --- |
| Does the app have an existing `Package.swift` that xtool can build? | **No.** The only root manifest builds `DangerDependencies` (the Danger PR-lint tool), not the app. | STATIC |
| Is the app an Xcode project? | **Yes.** `firefox-ios/Client.xcodeproj`, object version 70, 22 native targets, 17 shell-script build phases. | STATIC |
| Can an external `xtool.yml` (v2 `host`) express this build? | **No, not faithfully.** The schema has no build-phase execution, no generated-source steps, no per-target SwiftPM dependency wiring, no extension product builds. | STATIC |
| Does the app depend on prebuilt Rust binaries? | **Yes.** `MozillaRustComponents.xcframework` via SwiftPM `binaryTarget(url:checksum:)` from Taskcluster. | STATIC |
| Does the app need Node-built JavaScript resources? | **Yes.** 9 webpack entry points whose outputs are `.gitignore`d. | STATIC |
| Does the app need Xcode-only generated Swift sources? | **Yes.** Glean metrics/pings and Nimbus FML features; all `Generated/` trees are `.gitignore`d and absent from the checkout. | STATIC |
| Is a Linux `.app` build achievable inside the read-only policy? | **No.** Reachable only by replacing Xcode build phases with an external re-implementation, which the policy forbids. | STATIC |
| Can the browser engine package be built independently? | **Probably** — `BrowserKit` (`WebEngine`) is a self-contained SwiftPM package. This is the one positive Build probe the workflow attempts. | EMPIRICAL (pending) |

**Classification:** *blocked by unsupported build system* (Xcode project + generated code + Rust XCFramework + Node resource pipeline + multi-extension embedding). It is **not** an `xtool` defect: no supported input form of this project exists, and the parts that `xtool` does support (SwiftPM, XCFramework consumption) are exercised separately.

---

## 2. Evidence: the project is Xcode-only

### 2.1 Root `Package.swift` is tooling, not the app

```swift
// swift-tools-version:5.7
let package = Package(
    name: "Danger",
    platforms: [.iOS("15"), .macOS("11")],
    products: [.library(name: "DangerDepsFirefox", type: .dynamic, targets: ["DangerDependencies"])], // dev
    dependencies: [
        .package(url: "https://github.com/danger/swift.git", revision: "53887414329bbf7deecde31f7d1d20bb15e6c4d3"),
        .package(url: "https://github.com/f-meloni/danger-swift-coverage", exact: "1.2.1")
    ],
    targets: [.target(name: "DangerDependencies", ...)]
)
```

Running `xtool build` at the repository root therefore succeeds at nothing useful and fails at nothing informative: it would try to build a macOS/iOS `DangerDeps` dynamic library from `Sources/DangerDependencies` (a single wrapper target). This is recorded so the Phase B attempt does not mistake it for progress.

### 2.2 The real project

| Property | Value |
| --- | --- |
| Project | `firefox-ios/Client.xcodeproj/project.pbxproj` — 3,277,092 bytes, 35,240 lines |
| `objectVersion` | 70 |
| `compatibilityVersion` | Xcode 3.2 |
| `SDKROOT` | `iphoneos` |
| Deployment target | `IPHONEOS_DEPLOYMENT_TARGET = 15.0` and `16.4` (two values across targets) |
| Swift language version | `SWIFT_VERSION = 6.0` |
| Configurations | `Debug`, `Release`, `Firefox`, `FirefoxBeta`, `FirefoxStaging`, `Fennec`, `Fennec_Enterprise` |
| Schemes (shared) | `Fennec`, `Firefox`, `FirefoxBeta`, `FirefoxStaging`, `Fennec_Enterprise`, `Account`, `Storage`, `Sync`, `ShareTo`, `Today`, `Telemetry`, `L10nSnapshotTests`, `Periphery` |

### 2.3 Native targets (22)

| Kind | Targets |
| --- | --- |
| Application | `Client` |
| App extensions | `ShareTo`, `ActionExtension`, `CredentialProvider`, `NotificationService`, `WidgetKitExtension`, `Sticker` (Messages sticker pack) |
| Frameworks | `Sync`, `RustMozillaAppServices`, `Localizations` |
| Static libraries | `Account`, `Storage` |
| Unit tests | `ClientTests`, `AccountTests`, `SharedTests`, `StorageTests`, `StoragePerfTests`, `SyncTests`, `SyncTelemetryTests`, `UITests` |
| UI tests | `XCUITests`, `L10nSnapshotTests` |

`xmltool`'s v2 schema models exactly one host executable and a list of `extensions` with their own Info.plist/entitlements, but those extension slots are fed from SwiftPM products, not from `.xcodeproj` targets. None of the six extensions above exists as a SwiftPM product in this repository.

### 2.4 Shell-script build phases (17) — the decisive blockers

Verbatim from `project.pbxproj` (escaped newlines shown as `|`):

| Phase name | Script (abridged) | Why it blocks a schema-only build |
| --- | --- | --- |
| **Glean SDK Generator Script** ×3 | `bash "$PWD/bin/sdk_generator.sh" -g Glean -o "$SRCROOT/Storage/Generated"` and `OUTPUT_DIR="${SRCROOT}/Client/Generated/Metrics/"; rm Metrics.swift; bash "$PWD/bin/sdk_generator.sh" -g Glean -o "$OUTPUT_DIR"` | Declared output: `$(SRCROOT)/Client/Generated/Metrics/Metrics.swift` (pbxproj line 20243) and `$(SRCROOT)/Storage/Generated/Metrics.swift` (line 20221) — both compiled **into the target**. Requires `glean_parser~=22.0` (Python) and is skipped only for index builds. Neither tree exists in a clean checkout. |
| **Nimbus Feature Manifest Generator Script** | `/usr/bin/env -i HOME="$HOME" PROJECT="$PROJECT" CONFIGURATION="$CONFIGURATION" SOURCE_ROOT="$SOURCE_ROOT" bash "$SOURCE_ROOT/bin/nimbus-fml.sh" --verbose` | Declared outputs: `$(SRCROOT)/Client/Generated/FxNimbus.swift` and `$(SRCROOT)/Client/Generated/FxNimbusMessaging.swift`, generated from `nimbus.fml.yaml` + `nimbus-features/messaging/messaging.fml.yaml`. Its declared inputs include `bin/nimbus-fml.sh` and `bin/nimbus-fml-configuration.local.sh`, both `.gitignore`d and produced by `bootstrap.sh`. Upstream `nimbus-fml.sh` maps `uname -m` to `x86_64-apple-darwin`/`aarch64-apple-darwin` and exits 2 with *"This script can only run on Mac devices"* on anything else (application-services `components/nimbus/ios/scripts/nimbus-fml.sh`, lines 291–301). |
| **Add Browser Data Transfer Activities** | `"${SRCROOT}/bin/add-browser-data-transfer-activities.sh" "$CONFIGURATION" "${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"` | Rewrites the built `Info.plist` after processing (`NSUserActivityTypes`, activity type graph). A post-processing step on the product, not expressible in `infoOverrides`. |
| **Populate test-fixtures script** | `rsync -zvrt --update "$fixtures" "$outpath"` where `outpath="${TARGET_BUILD_DIR}/Client.app"` | Copies `test-fixtures/` (46 HTML files, 5 SQLite placeholders) into the built app bundle. The UITest web server serves them. |
| **Populate reader-mode script** | `rsync -zvrt --update "$readermode" "$outpath"` | Copies `Client/Assets/reader-mode` into the bundle. |
| **Conditionally Add Optional Resources** | `cp -R "${PROJECT_DIR}/${TARGET_NAME}/Assets/Debug/" "${BUILT_PRODUCTS_DIR}/${PRODUCT_NAME}.app/"` when `CONFIGURATION = Debug` | Debug-only resource injection. |
| **Strip Symbols** | `strip -rSTx "$APP_DIR_PATH/$EXECUTABLE_NAME"` for `CONFIGURATION = Firefox` | Release-only binary mutation with Apple's `strip` and a `Frameworks/` walk. |
| **Swiftlint** | `git -C "$SWIFTLINT_ROOT" diff HEAD --name-only ... | xargs swiftlint` | Lints changed files; requires the pinned SwiftLint binary (`.tools/`, installed by `scripts/install-swiftlint.sh`). |
| **Run Periphery** | `periphery scan --config "${SRCROOT}/.periphery.yml" ...` | Dead-code scan; harmless but Xcode-specific invocation. |
| **Remove `Frameworks/` from resources** ×4 | `cd "${CONFIGURATION_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}/"; rm -fr Frameworks` | Bundle hygiene for duplicated nested frameworks. |
| **Move nested frameworks** | moves `*.framework/Frameworks/*` up one level in `CODESIGNING_FOLDER_PATH` | Post-link bundle surgery that `xtool`'s packer performs differently (unique nested bundle IDs). |

None of these can run under `xtool`'s v2 `host` schema: it compiles a source list and assembles a bundle from declared resources, but it has no notion of pre-compile code generation, post-processing of the product, per-configuration resource injection, or Xcode environment variables such as `TARGET_BUILD_DIR`, `UNLOCALIZED_RESOURCES_FOLDER_PATH`, `CODESIGNING_FOLDER_PATH`.

### 2.5 Generated sources are absent from the checkout

`.gitignore` (pinned) contains, verbatim:

```
# Required for Glean
firefox-ios/Client/Generated
firefox-ios/Sync/Generated
firefox-ios/Storage/Generated
...
# Nimbus
nimbus-fml/
...
# Nimbus build artifacts.
bin/nimbus-fml.sh
firefox-ios/bin/nimbus-fml.sh
```

GitHub contents API at the pinned SHA returns **HTTP 404** for `firefox-ios/Client/Generated`, `firefox-ios/Storage/Generated`, `firefox-ios/Sync/Generated`, and `firefox-ios/Client/ContentBlocker/Lists`. The application's own sources reference these generated types (`import Glean` plus generated `GleanMetrics`/`Metrics` types, `Generated/NimbusFeatureManifest.swift`). A source-list build necessarily fails at the first such reference; this is the expected first failure of external-manifest attempt **B**.

### 2.6 Content-blocking lists are also generated

`firefox-ios/Client/ContentBlocker/Lists/*` is `.gitignore`d; the `Localizations` target and content-blocker resource bundle rely on lists fetched by `taskcluster`/scripts. Their absence does not break compilation but removes a runtime feature (tracker blocking) from any externally assembled bundle — recorded as a fidelity caveat rather than a build failure.

---

## 3. Dependency graph the schema cannot reproduce

### 3.1 SwiftPM packages declared inside the `.xcodeproj`

`XCRemoteSwiftPackageReference` entries in the pinned project:

| Package | Pinning |
| --- | --- |
| `glean-swift` | version range (resolved in `firefox-ios/Client.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`) |
| `Kingfisher` | `8.17.0` |
| `GCDWebServer` (`nbhasin2` fork) | `branch: master` |
| `KIF` | version range |
| `Fuzi` (`nbhasin2` fork) | `branch: master` |
| `MappaMundi` | version range |
| `sentry-cocoa` | `9.32.0` |
| `swift-certificates` | version range |
| `ModifiedCopyMacro` | Swift macro (`CompilerPluginSupport`) |

`Package.resolved` at the repository root pins **Danger's** dependencies only; the app's resolution lives under the Xcode project's workspace data. A `Package.swift` wrapper for the app would need to re-declare all nine, including two branch-pinned forks whose `master` can move, and a macro plugin — none of which exist in a manifest the project does not own.

### 3.2 Rust XCFramework

`MozillaRustComponents/Package.swift` (pinned) is a real SwiftPM package with two `binaryTarget`s:

```swift
let checksum = "80421ff50a300c4a7b8b02e272790934c16693fa2bf60457d66257773dbcdaaa"
let version  = "164.0.20261206050325"
let url = "https://firefox-ci-tc.services.mozilla.com/api/index/v1/task/project.application-services.v2.swift.164.20261206050325/artifacts/public/build/MozillaRustComponents.xcframework.zip"
```

plus `FocusRustComponents.xcframework.zip` (checksum `69e95761…`). This is the *consumption* side that `xtool` supports, and the workflow probes it directly (HEAD + `swift package resolve`) so the report can distinguish "xtool cannot consume XCFrameworks" (false) from "this app cannot be assembled without Xcode" (true).

The `.xcodeproj` links `RustMozillaAppServices.framework` into 14 build files across `Client`, the extensions and the test bundles (`43BE578A278BA4D900491291`), which is the *wrapper* target over that binary.

### 3.3 Node/webpack resources

`package.json` (`build: webpack --config webpack.config.js`) and `webpack.config.js` define 11 entry points whose outputs land in `firefox-ios/Client/Assets/`:

```
AllFramesAtDocumentStart.js          AllFramesAtDocumentEnd.js
MainFrameAtDocumentStart.js          MainFrameAtDocumentEnd.js
WebcompatAllFramesAtDocumentStart.js ProxyLeakGuardAllFramesAtDocumentStart.js
NightModeAllFramesAtDocumentStart.js AutofillAllFramesAtDocumentStart.js
AddressFormManager.js                TranslationsEngine.js
translations-engine.worker.js
```

Every one of them is listed in `.gitignore`, so a clean checkout contains none. These are the *user scripts* `WKUserScript` injects into every page — i.e. the mechanism behind reading mode, night mode, autofill, proxy-leak guard, translations and the `window.__firefox__` bridge. Without them the app compiles no `WKUserScript` content and silently loses the majority of its in-page features. `bootstrap.sh` is the only supported producer (`npm install && npm run build`), and it additionally downloads `nimbus-fml.sh` from `mozilla/application-services` and installs `.githooks`.

### 3.4 Entitlements that a Linux ad-hoc bundle cannot honour

`firefox-ios/Client/Entitlements/FennecApplication.entitlements` (channel under test):

```xml
com.apple.developer.browser.app-installation            true
aps-environment                                        development
com.apple.developer.authentication-services.autofill-credential-provider  true
com.apple.developer.networking.multipath               true
com.apple.security.application-groups                  [group.org.mozilla.ios.Fennec]
keychain-access-groups                                 [$(AppIdentifierPrefix)org.mozilla.ios.Fennec]
com.apple.developer.web-browser                        true
```

`FirefoxApplication.entitlements` adds `com.apple.developer.applesignin` and `com.apple.developer.associated-domains`. All of these are entitlement-gated Apple services; a simulator build may carry them in the binary but cannot obtain the server-side capability. `$(AppIdentifierPrefix)` is only resolvable by a provisioning profile, so keychain access groups are expected to fall back to the default group on an ad-hoc signed simulator bundle.

---

## 4. What `xtool` can and cannot take as input (verified against the pinned source)

From `Sources/XToolSupport/DevCommand.swift` @ `4af76c88`:

```swift
let contents = try FileManager.default.contentsOfDirectory(atPath: ".")
guard contents.contains("Package.swift") || contents.contains(where: { $0.hasPrefix("Package@") && $0.hasSuffix(".swift") })
  else { throw Console.Error("Could not find Package.swift in this directory.") }
```

and, for the v2 path:

```swift
if let explicitSchema, explicitSchema.version == .v2 {
    try await EnsureSDKOperation(quiet: true).run()
    if xcode {
        if let project = explicitSchema.host?.project { return URL(fileURLWithPath: project) }
        throw Console.Error("xtool.yml (v2) has no 'host.project' to open.")
    }
    return try await OriginalHostBuildOperation(schema:triple:configuration:...).run()
}
```

Consequences:

1. `xtool build` has exactly two inputs: a `Package.swift` (v1/default schema) or a v2 `xtool.yml` with a `host` block. An `.xcodeproj` alone is rejected before any compiler runs.
2. `host.project` exists only to *open* a project (`xtool dev --xcode` → generate/open an Xcode project on macOS), not to build one on Linux.
3. `OriginalHostBuildOperation` resolves `host.sources`, compiles them with `OriginalHostCompiler`, and packs resources declared in the schema. There is no hook for build phases, generated sources, `postCompile` product mutation, or extra build products (extensions, appex plists).
4. `PackSchema` validation rejects `host`, `frameworks` and `resourceMappings` unless `version: 2`, and requires `host.sources` to contain at least one Swift/Obj-C file. It has no field for generated code, script phases, or SPM dependency re-declaration.

This is why the audit calls the app **blocked by an unsupported build system** rather than "xtool failed".

---

## 5. The read-only boundary

To assemble a `.app` for this project on Linux one would have to, at minimum:

* re-declare nine SwiftPM packages plus a macro in an external manifest (possible only by re-implementing the project's dependency graph);
* run `sdk_generator.sh` with `glean_parser` 22.0 and merge its output (feasible on Linux with Python, but it is an Xcode build phase being re-implemented);
* replace the Nimbus FML generator with a Linux build of `nimbus-fml` (does not exist as a published Linux binary; would require building `application-services` from source);
* run `npm install && npm run build` (feasible) and add 11 generated bundles plus their licensing sidecars to the bundle;
* build five extensions as separate products and embed them with their own Info.plists/entitlements;
* post-process `Info.plist` (browser data transfer activities) and, for Release, strip symbols.

Every one of those is a re-implementation of app-owned build configuration. The read-only policy forbids it, so the correct outcome is an honest build block, not a synthetic bundle.

---

## 6. What the workflow still establishes empirically

When `QUALIFICATION_COMPONENT_AGE_IDENTITY` and `IOS_LINUX_GHCR_TOKEN` are provisioned, `qualify-08-firefox-ios.yml` produces:

| Attempt | Output | Qualification value |
| --- | --- | --- |
| A — existing config | `xtool build` at `firefox-ios/` | Confirms the tool's rejection message verbatim (`.xcodeproj` is not an input) |
| B — external manifest | full compiler log of the best-effort `host` build | Identifies the *first* concrete missing symbol/type, i.e. the exact generated-code boundary |
| C — SwiftPM engine | `swift build --swift-sdk arm64-apple-ios-simulator --target WebEngine` (debug + release) | Separates "the browser engine compiles on Linux" from "the app project cannot be expressed" |
| C2 — SwiftPM tests | `swift build --build-tests --target WebEngineTests` | Whether unit tests can at least be compiled for the simulator triple |
| D — XCFramework | `swift package resolve` in `MozillaRustComponents/`, plus HEAD of the Taskcluster URL | Proves Rust binary consumption works/fails independently of the project |
| E — device build | `xtool build --triple arm64-apple-ios -c release` (only if A/B yield a simulator app) | Release IPA/dSYM evaluation, or an honest upstream block |

Runtime, feature and performance phases are gated on a produced `.app`; without one they report **BLOCKED (no .app)** rather than fabricating results.
