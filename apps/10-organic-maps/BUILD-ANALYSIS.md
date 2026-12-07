# Organic Maps — Build System Analysis

Pinned revision `389c466cf6c90d229cf2256b011a822fe6f36cee`. The goal of this document is to state
precisely what the app's existing build configuration is, what an external Linux manifest could
express, and where the pinned platform stops. No application file was modified.

## 1. The existing (upstream) build configuration

Upstream builds iOS with `xcodebuild` from a workspace of 43 Xcode projects:

```yaml
# .github/workflows/ios-check.yaml:103-124
xcodebuild build \
  -workspace xcode/omim.xcworkspace \
  -scheme OMaps \
  -configuration Debug|Release \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO
```

Before that it runs `xcodebuild -downloadComponent MetalToolchain` and `xcrun metal -v`, and
checks out 23 submodules recursively. There is **no** `Package.swift`, `Podfile` or `Cartfile`.

### 1.1 Build graph (machine-extracted, `evidence/build-graph.json`)

| Metric | Value |
|---|---|
| `.xcodeproj` projects | **43** |
| `PBXNativeTarget`s | **72** |
| Product types | application, app-extension, framework, static library, unit-test bundle, **metal-library**, command-line tool |
| Source entries in `OMaps` target | **1 088** |
| Cross-project target dependencies in `Maps.xcodeproj` | 3 with 20 `PBXContainerItemProxy` references |
| Static libraries linked into `OMaps` | **30** |
| Shell-script build phases | 1 (`xcode/shaders/shaders.xcodeproj`, GLSL preprocessing) |

Targets that matter:

| Project | Targets |
|---|---|
| `iphone/Maps/Maps.xcodeproj` | `OMaps` (application), `OMapsTests` (unit test), `OMapsWidgetExtension` (app extension) |
| `iphone/CoreApi/CoreApi.xcodeproj` | `CoreApi` (framework, 90 sources) |
| `iphone/Chart/Chart.xcodeproj` | `Chart` (framework, 28 sources) |
| `xcode/shaders/shaders.xcodeproj` | `shaders` (static lib), `shaders_tests`, **`shaders_metal` (metal-library)** |
| 39 × `xcode/<lib>/*.xcodeproj` | one static library per core module (base, coding, drape, map, routing, search, storage, ICU, freetype, harfbuzz, …) |

The app target consumes `Bridging-Header.h`, generates `SwiftBridge.h`, links 30 static libraries,
embeds `Chart.framework`/`CoreApi.framework`, compiles 5 storyboards, 68 xibs, 3 asset catalogs,
57 localizations and the widget extension.

### 1.2 Native dependencies

All 23 submodules are source builds (see `GRAPHICS-AUDIT.md §7`). The heaviest are full ICU
(`xcode/icu`), freetype (Organic Maps fork), harfbuzz and expat. `boost_headers` is header-only.
`CMake-MetalShaderSupport` and `Vulkan-Headers` exist for the CMake/desktop/Vulkan paths.

## 2. The pinned Linux platform's build intake

`xtool 4af76c88` (verified against the pinned source checkout):

- CLI commands: `setup`, `auth`, `sdk`, `new`, `dev`, `ds`, `devices`, `install`, `uninstall`,
  `launch` (`Sources/XToolSupport/XTool.swift:20-50`).
- The only build entry point is `xtool dev build`, which builds a **SwiftPM package** and packs the
  product into an `.app` (`Sources/XToolSupport/DevCommand.swift`).
- There is **no** code path that reads `*.xcodeproj`/`*.xcworkspace` as a build input. The
  `XcodeProjects` module only parses projects for app *packaging* (`Sources/PackLib/XcodePacker.swift`).
- `xtool sdk install --slim` keeps only `…/usr/lib/{swift,swift_static,clang}` from the toolchain and
  the platform SDKs/Frameworks; `…/usr/bin` (where `metal`, `metallib`, `actool`-equivalents live) is
  excluded by the allow-list in `Sources/XToolSupport/SDKBuilder.swift`.
- Zero occurrences of `metal`/`metallib` anywhere in the pinned xtool tree.

The baseline also expects `x86sim`'s CI helper (`shared/provision-baseline.sh` reads
`.deps/x86sim/ci/x86sim-ci.sh`), so a workflow must vendor `ios-linux/x86sim` at the pinned commit;
that repository is public and needs no additional secret.

## 3. Could an external manifest express this build?

Three honest options were evaluated. None produces the real app.

### Option A — SwiftPM wrapper + `xtool.yml` (external, no app changes)

A wrapper package can live beside the checkout and add a target whose `path` points into it. SwiftPM
requires each target to be **single-language**: Swift files in a Swift target, C-family files in a
C-family target. Organic Maps has a single app target with 396 Swift files and 127 ObjC++ files,
sharing one bridging header and 240+ private headers, plus 30 interdependent static libraries.
Reproducing that requires per-library targets, module maps, header search paths, per-file compiler
flags (`-fcxx-modules`, `-Wimplicit-retain-self`, `-Wno-missing-template-arg-list-after-template-kw`),
a generated `SwiftBridge.h`, an `.xcassets` pipeline, storyboard/xib compilation, a widget extension
and a Metal library product.

More importantly, SwiftPM has no Metal-library target type, and xtool has no Metal compiler, so
`shaders_metal.metallib` cannot be produced at all. A wrapper that skipped it would not be Organic
Maps, and forcing the GLES fallback would test a non-default configuration — both are outside the
read-only qualification contract.

**Verdict: not expressible without app-side changes and a Metal compiler.**

### Option B — CMake cross-compilation of the C++ core

The repo's CMake supports `CMAKE_SYSTEM_NAME=iOS` (`cmake/OmimPlatform.cmake:26-27`) and has a
`PLATFORM_IPHONE` branch. In principle clang-20 + `ld64.lld` could compile `libs/**` for
`arm64-apple-ios-simulator`. But CMake builds only the libraries and test executables:

- no `.app` shell, no Swift app, no storyboards/xibs/xcassets, no bridging header, no extensions;
- no Metal shader compilation (`libs/shaders/CMakeLists.txt` only embeds GLSL; the Metal target is
  Xcode-only);
- the Xcode iOS build does **not** consume CMake output — both paths are parallel and the app links
  the Xcode static-library projects.

**Verdict: can validate core compilation in isolation, cannot produce the app.**

### Option C — reconstruct the workspace via generated project files

Generating 43 `.xcodeproj` files from `evidence/build-graph.json` and building them with a
Linux `xcodebuild` stand-in is not supported by the pinned toolchain: xtool has no project build
command, and the stand-in `xcodebuild` documented by `x86sim` targets *test orchestration*
(`x86sim test`), not project compilation. This would also be a substantial reimplementation of
Xcode's build system, not a qualification.

**Verdict: not available.**

### 2.1 Upstream branch caveat

The `pre/2.x` development branch (`4f542c6d`, release `2.0.0-beta.2`) does contain an Xcode/PIF
build pipeline (`BuildCoordinator`, `XcodeBuildDescriber`, `XcodePIFBuilder`) that the pinned
revision lacks. It is unreleased, has known gaps (custom scheme configurations and
intent-definition files), and has not been exercised on a 43-project workspace. The pinned baseline therefore
still blocks; the remaining work is tracked in
<https://github.com/ios-linux/xtool/issues/16> (workspace/native multi-target builds) and
<https://github.com/ios-linux/xtool/issues/15> (Metal toolchain provisioning).

**Empirically confirmed (central runner `47728515010`).** On the pinned component an xtool SwiftPM
control app builds (`ProbeApp.app`, 47 s), while `xtool dev build --workspace …` and `--scheme …` are
rejected as unknown options (exit 64) on the pinned 43-project Organic Maps tree. C++23/ObjC++ and
CMake iOS simulator probes pass on the same runner. Sanitized logs are in
`evidence/phase-b-empirical/`.

## 4. Unit tests

| Suite | How upstream runs it | On pinned platform |
|---|---|---|
| `libs/**/*_tests` (36 dirs, GoogleTest) | CMake/CTest on desktop CI | Only if the whole C++ core is configured/built for a host or iOS target; not attempted |
| `OMapsTests` (XCTest, 45 files) | `xcodebuild test` against the booted simulator, host = `OMaps.app` | Blocked: needs the app target built and installed |
| `ChartTests`, `shaders_tests` | Xcode schemes | Blocked: Xcode project build |

`REPORT.md` records these as **not run**, with the reason.

## 5. Reproducing the graph

```sh
python3 apps/10-organic-maps/scripts/extract_build_graph.py <organicmaps-checkout> \
        apps/10-organic-maps/evidence/build-graph.json
python3 apps/10-organic-maps/scripts/static_audit.py <organicmaps-checkout> \
        apps/10-organic-maps/evidence
```

`static_audit.py` asserts the counts quoted above and fails on drift, so the report cannot silently
become stale.
