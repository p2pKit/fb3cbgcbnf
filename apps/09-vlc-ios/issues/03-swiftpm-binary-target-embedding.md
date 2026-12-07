# [xtool] SwiftPM: remote dynamic `binaryTarget` (.xcframework) is not linked/embedded in the plan+pack path

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P1 (the app's entire multimedia engine and media-library layer arrive as remote binary packages)
**Blocking scope:** build + launch
**Status:** CONFIRMED capability gap (source-verified; empirical probe in the Phase B run)

---

## Summary

When an app package depends on a SwiftPM **binary** package, xtool's SwiftPM path produces a
builder package that links the root library, but its own handling of binary targets only
looks for `<name>.framework/<name>` inside the SwiftPM *bin* directory. SwiftPM materialises
remote binary targets under `.build/artifacts/<package>/<Name>.xcframework/<slice>/`, a
different layout; when the expected path is absent the code silently does nothing
(`break`), so a **dynamic** framework is neither copied to `Frameworks/` nor re-signed, and
the app would fail at dyld time if it linked at all.

## Evidence (pinned revision)

1. `Sources/PackLib/Planner.swift:143-146` — binary targets are recorded as a resource:

   ```swift
   if target.moduleType == "BinaryTarget" {
       resources.append(.binaryTarget(name: targetName))
   }
   ```

2. `Sources/PackLib/Packer.swift:167-190` — the copy is attempted from the bin dir and
   silently skipped when absent:

   ```swift
   case .binaryTarget(let name):
       let src = URL(fileURLWithPath: "\(name).framework/\(name)", relativeTo: binDir)
       guard let bytes = try? FileHandle(forReadingFrom: src).read(upToCount: magic.count) else {
           // if we can't find the binary, it might be a static framework that SwiftPM
           // did not copy into the .build directory. we don't need to pack it anyway.
           break
       }
   ```

   The comment assumes the only miss case is a static framework. A **dynamic** remote
   binaryTarget is exactly the case where silent omission is fatal.

3. `Sources/PackLib/Packer.swift:64-77` — the builder package build passes
   `--disable-automatic-resolution`, so binary artifacts must already be resolved; there is
   no `swift package resolve` anywhere in the tree (see the resolution-lifecycle issue).

4. No `-F`/`-framework`/`-rpath` handling for binary-target frameworks exists in the SwiftPM
   plan path; only `OriginalHostCompiler` (the xtool.yml v2 path) passes `-F` and
   `@executable_path/Frameworks` (`Sources/PackLib/OriginalHostCompiler.swift:108-111,145,208-217`).

## Reproduction

```bash
mkdir probe && cd probe
cat > Package.swift <<'EOF'
// swift-tools-version:5.9
import PackageDescription
let package = Package(
  name: "Probe", platforms: [.iOS(.v15)],
  products: [.library(name: "Probe", targets: ["Probe"])],
  dependencies: [.package(url: "https://code.videolan.org/videolan/VLCKit.git", exact: "4.0.0-a27")],
  targets: [.target(name: "Probe", dependencies: [.product(name: "VLCKit", package: "VLCKit")])])
EOF
mkdir -p Sources/Probe && echo 'import VLCKit; public func f() -> String { String(describing: VLCMedia.self) }' > Sources/Probe/Probe.swift
printf 'version: 1\norgID: com.example\nbundleID: com.example.probe\nproduct: Probe\n' > xtool.yml
swift package resolve        # 946 MB artifact
xtool dev build --triple arm64-apple-ios-simulator -c debug
ls <output>.app/Frameworks    # VLCKit.framework missing?
```

## Impact on VLC for iOS

* VLCKit 4.0.0-a27: 946 104 876-byte zip, dynamic `VLCKit.framework`, `minos 15.0`,
  `ios-arm64_x86_64-simulator` slice linking VideoToolbox/AudioToolbox/OpenGLES/Metal
  (measured: `evidence/vlckit-4.0.0-a27-probe.json`).
* VLCMediaLibraryKit 0.15.0-b4: second binary package.
* Both are declared in `VLC.xcworkspace/xcshareddata/swiftpm/Package.resolved`, referenced
  from `XCRemoteSwiftPackageReference` in `project.pbxproj`.

## Proposed solution

1. Resolve binary targets from the SwiftPM artifact graph (`.build/artifacts/...` or
   `swift package show-dependencies --format json` plus `Package.resolved`), not by guessing
   the bin dir.
2. Select the slice for the destination (reuse `XCFrameworkSlice.resolve`, which already
   implements `ios` + variant + arch matching) and copy **dynamic** frameworks into
   `Frameworks/`, add `@executable_path/Frameworks` rpath, and re-sign ad-hoc.
3. If a needed dynamic binary target cannot be materialised, fail loudly with the target name
   and searched paths — never `break`.
4. Emit the embedded binaries in the build receipt for auditability.

## Acceptance criteria

* The reproduction above produces `VLCKitProbe.app/Frameworks/VLCKit.framework`.
* `llvm-objdump --macho --dylibs-used` on the executable lists `@rpath/VLCKit.framework/VLCKit`;
  `LC_RPATH` contains `@executable_path/Frameworks`.
* `x86sim install` + launch of the probe app reaches a running process (no dyld error).
* A missing dynamic binary target produces a non-zero exit with the framework name in the error.
* Static binary targets continue to be linked-but-not-embedded (no regression).

## Duplicate check

No existing issue at filing time (0 issues in the tracker). Distinct from the resolution
lifecycle issue: this one is about embedding/linking, not about when `resolve` runs.
