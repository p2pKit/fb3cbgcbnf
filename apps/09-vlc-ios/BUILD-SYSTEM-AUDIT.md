# VLC for iOS — Build-System Audit (Phase A deliverable / Phase B pre-analysis)

**Revision audited:** `7d44018ecc91962a4a46e0cdc0703bfe518b7ce5` (`videolan/vlc-ios`, `master`)
**Target platform baseline:** `xtool 4af76c8807293861beb9fe948b781477ec3d35bf` on `ubuntu-24.04`, Xcode 27.2 / 27B52 store, Swift 6.4.3, LLVM 20.
**Policy:** no application source, build configuration, dependency or toolchain modification; findings only.

---

## 1. What the project actually is

`vlc-ios` is an **Xcode workspace project**, not a SwiftPM package:

```
VLC.xcworkspace/                 (workspace = VLC.xcodeproj + Pods/Pods.xcodeproj)
  contents.xcworkspacedata       → FileRef group:VLC.xcodeproj, group:Pods/Pods.xcodeproj
VLC.xcodeproj/project.pbxproj    (812 KB, 10 native targets, 13 script phases)
Podfile / Podfile.lock           (CocoaPods 1.16.2, 7 pods + 8 transitive)
VLC.xcworkspace/xcshareddata/swiftpm/Package.resolved  (9 SwiftPM pins)
Buildsystem/gitlab-ci.yml        → xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS …
```

There is **no `Package.swift` in the repository** (`git ls-files | grep -i package.swift` → empty),
and no `Makefile`, `CMakeLists.txt`, `Tuist`, `Bazel` or `xcodegen` spec. Upstream's own CI
(`Buildsystem/gitlab-ci.yml`) runs on macOS runners tagged `macos-xcode26` and drives
`pod update` + `xcodebuild -workspace … -scheme … -destination "platform=iOS Simulator,…"`.

`Podfile` note: VLCKit is *not* a pod any more — it is a SwiftPM binary package referenced
from `project.pbxproj` (`XCRemoteSwiftPackageReference "VLCKit"`, `exactVersion 4.0.0-a27`).
A stale `PBXFileReference` to `Pods/VLCKit/VLCKit.xcframework` remains in the project and is
unused by the current build graph (it has no build-file entry pointing at it).

## 2. Build entry points and what each requires

| Entry point | Requires | Available on `ubuntu-24.04`? |
|---|---|---|
| `xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS` | `xcodebuild`, Xcode build system, CocoaPods integration, SwiftPM workspace resolution, `actool`, `ibtool`, `codesign` | **No** — `xcodebuild` does not exist on Linux (stated in `BASELINE.md` §4 and re-verified in the CI run log) |
| `pod install` (pre-condition of the workspace) | Ruby + CocoaPods 1.16.2, git access to `code.videolan.org` and the CocoaPods CDN, then an *Xcode* project to consume `Pods.xcodeproj` | CocoaPods can *run* on Linux (pure Ruby) but produces a `Pods.xcodeproj` that only `xcodebuild` can consume |
| `xtool dev build` (SwiftPM path) | a `Package.swift` manifest declaring the app's targets | **No manifest exists** |
| `xtool` external manifest (`xtool.yml`, schema v2) | declarative description of sources, resources, frameworks, Info.plist/entitlements, extensions | Partially — schema covers a *single* app plus extensions, see §4 |

## 3. Why the pinned `xtool` cannot consume this project as-is

The pinned `xtool` (`Sources/PackLib/*`, `Sources/XToolSupport/*`) compiles a **SwiftPM
package graph** (`Planner.swift` reads `graph.root.platforms`, i.e. a `PackageDescription`
graph) into an app, optionally delegating app-host sources to `OriginalHostCompiler`
(Swift + Objective-C + bridging header) and consuming prebuilt `.xcframework`s
(`FrameworkConfig{producer: prebuilt, xcframeworkPath}`).

`Sources/PackLib/XcodePacker.swift` *generates* a throwaway `.xcodeproj` from the SwiftPM
plan (for host-Xcode/macOS-side use, via `OriginalHostBuildOperation`); it does not parse or
honour an existing `project.pbxproj`'s targets, build settings, script phases or workspace
membership. There is also no CocoaPods, `.xcworkspace`, WatchKit/ExtensionKit embedding, or
`xcodebuild -scheme` surface anywhere in the pinned tool.

Therefore a Linux build of `VLC-iOS` is not reachable by pointing `xtool` at the checkout;
it would require an external declarative re-description of a 812 KB project. §4 quantifies
how much of that re-description the schema can express.

## 4. External-manifest feasibility (schema v2, `Sources/PackLib/PackSchema.swift`)

The v2 schema exposes (verified field-by-field in the pinned source):

```
version, orgID, bundleID, product, infoPath, entitlementsPath, iconPath, resources,
extensions[], skipLSP,
host: { project, target, moduleName, executableName, sources[], assetCatalogs[], appIcon,
        storyboards[], stringsFiles[], stringsOverrides{}, processedResourcesDirectory,
        bridgingHeader, infoPath, xcodegenSpecPath, xcodegenTarget, infoDefaults{},
        infoOverrides{}, entitlementsPath, entitlementsOverrides{},
        simulatorEntitlementsOverrides{}, deploymentTarget, marketingVersion, buildVersion,
        emitDSYM, swiftLanguageMode, swiftDefines[], debugSwiftDefines[], releaseSwiftDefines[],
        linkedFrameworks[], linkedLibraries[], extraSwiftFlags[], extraLinkerFlags[] },
frameworks: [{ producer: gradle|prebuilt, root, wrapper, module, name, bundleID, linkage,
               xcframeworkPath, frameworkPath, gradleTask, … }],
resourceMappings: [{ source, destination, optional }]
```

Mapping against what `VLC-iOS` needs:

| VLC-iOS requirement | Expressible? | Notes |
|---|---|---|
| 267 Swift + 218 ObjC sources of one app | **Yes** (`host.sources[]`) — but must be enumerated/globbed externally | Globs are not documented in the schema; an explicit 485-entry list is the safe form |
| `Sources/Headers/VLC-iOS-Prefix-Header.pch` (PCH compiled into every TU) | **No** | `host` has `bridgingHeader` only; there is no prefix-header field. Omitting the PCH changes compilation of essentially every file |
| Bridging header + `gnu++20`, `libc++`, `GCC_ENABLE_CPP_EXCEPTIONS` per-config | Partial (`bridgingHeader`, `extraSwiftFlags`, `extraLinkerFlags`) | Per-configuration ObjC flags (`GCC_ENABLE_CPP_EXCEPTIONS YES/NO`, `CLANG_CXX_LANGUAGE_STANDARD`) are not in the schema |
| VLCKit.xcframework (946 MB binary, dynamic) | **Yes** (`frameworks[].producer: prebuilt`, `xcframeworkPath`, `linkage: dynamic`) | Must download+verify the 0.95 GB zip first (checksum from `Package.swift`) |
| VLCMediaLibraryKit + 6 Mac-only SwiftPM source packages | **No** | SwiftPM source packages are resolved by `xcodebuild`, not by `xtool.yml`; `frameworks[]` only models KMP/Gradle or prebuilt xcframeworks |
| CocoaPods (Google Drive/SignIn/GTMAppAuth/OneDrive/Dropbox/Box/ADAL + transitive) | **No** | No CocoaPods concept in the schema; each pod's compiled product would need a prebuilt xcframework that does not exist for Linux |
| 113 localizations × 387 `.strings`, `.stringsdict`, `AppIntentVocabulary.plist` | Partial (`host.stringsFiles[]`, `resources[]`) | `stringsFiles` targets `String` catalog compilation; the per-`.lproj` copy layout, `InfoPlist.strings` and `AppIntentVocabulary.plist` merging are not modelled |
| 5 `.xcassets` (892 entries), 2 storyboards, 33 XIBs | **Yes** (`assetCatalogs[]`, `storyboards[]`) — via host `actool` / `x86sim tool ibtool` | |
| `Resources/iOS/Info.plist` (URL schemes, background modes, `UIRequiredDeviceCapabilities`, scene manifest, Bonjour) | **Yes** (`infoPath` / `infoOverrides`) | |
| Entitlements: app group `group.$(BUNDLE_IDENTIFIER_PREFIX).vlc-ios`, keychain group, `$(AppIdentifierPrefix)` | Partial (`entitlementsPath`, `entitlementsOverrides`) | `$(AppIdentifierPrefix)` has no value without a signing identity; simulator builds must strip it (`simulatorEntitlementsOverrides`) |
| 3 app extensions embedded (share, widget, watch) + TopShelf + ExtensionKit | Partial (`extensions[]`: product, bundleID, infoPath, resources, entitlementsPath) | No per-extension sources/Info overrides beyond that, no WatchKit app embedding, no `Embed ExtensionKit Extensions` phase |
| Script phases: `Generate Localized Strings`, `Run SwiftLint`, `[CP] Check Pods Manifest.lock`, `[CP] Copy Pods Resources` | **No** | `preLinkTasks` exists only for Gradle framework producers |
| `-scheme VLC-iOS` unit/UI test bundles (`VLC-iOSTests`, `VLC-iOSUITests`) with `TEST_HOST`, `BUNDLE_LOADER` | **No** | No XCTest/test-host concept in the schema; `x86sim test --xctestrun` needs an `xctestrun` produced by an Xcode build |

**Conclusion (feasibility):** the external-manifest route can express the *leaf mechanics*
(sources, resources, a prebuilt VLCKit xcframework, Info.plist, entitlements) but cannot
express the PCH, per-config ObjC/C++ settings, CocoaPods products, SwiftPM source
dependencies, extension embedding or test hosts — i.e. it cannot produce a faithful build of
this app without modifying app-owned configuration, which the campaign forbids. The honest
classification is therefore *blocked by unsupported build system*, unless a future pinned
`xtool` gains real `project.pbxproj` + CocoaPods support.

`manifests/xtool-09-vlc-ios.yml` records this contract explicitly (it is a **feasibility
artifact**, annotated as non-runnable; it is not a workaround and is never claimed as a build).

## 5. CocoaPods / VLCKit binary xcframework / Xcode-build-system: three distinct blockers

| Layer | Blocker | Independent of secrets? | Would a secret fix it? |
|---|---|---|---|
| B-1 | No Apple SDK / toolchain provisioned on the runner (`QUALIFICATION_COMPONENT_AGE_IDENTITY`, `IOS_LINUX_GHCR_TOKEN` absent) | **Yes** — nothing can compile for Apple at all | Yes: provision the two repo secrets |
| B-2 | No `xcodebuild`; project is `.xcworkspace` + `.xcodeproj` with CocoaPods integration and PCH/script phases | Yes | No — platform capability gap |
| B-3 | VLCKit/VLCMediaLibraryKit are prebuilt binary xcframeworks (946 MB, dynamic, `minos 15.0`) | Yes (inspectable statically) | No — consumable if B-1/B-2 were solved |
| B-4 | Runner disk: ~0.95 GB zip + ~3 GB extracted VLCKit, plus toolchain and (for runtime phase) ~27–45 GB for the simulator runtime; hosted runner `/` has ~14 GB free | Yes | No — needs `/mnt`-scoped data dir + cache budget |

B-2 is the decisive one: even with secrets and unlimited disk, `VLC-iOS` has no Linux build
entry point, so Phase B cannot reach a `.app` and Phases C–E cannot start. This is exactly
the case `BASELINE.md` §4 describes ("`.xcodeproj`/`.xcworkspace` projects require either an
existing SwiftPM layout or an external declarative `xtool.yml` + SwiftPM wrapper manifest (if
feasible without modifying app source) OR must be honestly documented as blocked by an
unsupported build system").

## 6. Resource budget if the build path is ever unblocked

| Item | Size | Where |
|---|---|---|
| Xcode 27.2 store (decrypted, slim SDKs only) | multi-GB | `$RUNNER_TEMP` (disk) |
| VLCKit zip | 0.95 GB | `$RUNNER_TEMP` |
| VLCKit extracted slice (ios sim only, if trimmed) | ~1.6 GB (iOS device+sim slices ≈ 2 × 545 MB total across all platforms it is 3.0 GB) | build dir |
| CocoaPods install (`pod install` + gems) | ~0.4 GB | `~/.cocoapods`, `$GEM_HOME` |
| SwiftPM SourcePackages | ~0.2 GB | build dir |
| Simulator runtime (runtime phase) | ~27 GB steady, ~45 GB peak | must live on `/mnt` (`x86sim` action `data-dir`) |

Reference: `x86sim` CI docs require ~45 GB free while the runtime unpacks and note that
"on GitHub's hosted runners `/mnt` has the room, the home directory does not"; the repo's
Actions cache is capped at 10 GB by default, so the 27 GB runtime cannot be cached without
raising the limit (`cache: false` otherwise).

## 7. Exact secret prerequisite (blocking Phase B)

`gh secret list -R p2pKit/fb3cbgcbnf` returns **no secrets** at 2026-12-07T00:1xZ; the only
configured variable is `QUALIFICATION_COMPONENT_REGISTRY_REF`
(`ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`).

Required, and sufficient for the provisioning step alone:

| Name | Kind | Purpose |
|---|---|---|
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` | secret | age identity that decrypts the Xcode 27.2 OCI package |
| `IOS_LINUX_GHCR_TOKEN` | secret | `read:packages` on `ghcr.io/ios-linux` for `qualification-xtool-ci`, `qualification-x86sim-ci`, `qualification-xcode-*` |

Without them, `shared/provision-baseline.sh` exits at
`: "${GH_TOKEN:?GH_TOKEN (secrets.IOS_LINUX_GHCR_TOKEN …) is required}"` and
`shared/setup/receive-xcode-registry.sh` exits at
`: "${PACKAGE_AGE_IDENTITY:?No age decryption identity configured}"`. The qualification
workflow is written to detect this, run everything that does not need the SDK (Phase A
audit + static dependency probe), and report the missing secrets as the single blocking
prerequisite instead of failing opaquely.
