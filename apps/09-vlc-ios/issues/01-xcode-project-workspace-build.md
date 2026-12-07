# [xtool] No Linux build path for existing Xcode projects/workspaces: project phase discovery is explicitly unimplemented

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`, image `ghcr.io/ios-linux/qualification-xtool-ci@sha256:e9eaeab0…`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P1 (blocks every Xcode-native, non-SwiftPM application in the campaign)
**Blocking scope:** build (therefore launch, runtime, features)
**Status:** CONFIRMED capability gap (source-verified, reproduced)

---

## Summary

`xtool` has no supported way to build an existing `.xcodeproj`/`.xcworkspace` project on
Linux. The v2 manifest schema accepts `host.project`/`host.target`, but the builder never
uses them to discover a project's sources, build phases or build settings; the code states
this explicitly, and the SwiftPM path requires a `Package.swift` that such projects do not
have.

## Evidence (pinned revision)

1. `Sources/XToolSupport/OriginalHostBuildOperation.swift:203-207` — the builder refuses to
   discover project sources and names the missing feature verbatim:

   ```
   "xtool.yml (v2): explicit 'host.sources' are required for Linux compilation "
   "(Xcode project phase discovery is not yet automatic for '\(host.project ?? "unknown")')."
   ```

2. `Sources/XToolSupport/DevCommand.swift:45-49` — in the v2 branch, `host.project` is only
   used when `--xcode` is passed, and then only as a path to *open*:

   ```
   if xcode {
       if let project = explicitSchema.host?.project {
           return URL(fileURLWithPath: project)
       }
       throw Console.Error("xtool.yml (v2) has no 'host.project' to open.")
   }
   ```

3. `Sources/XToolSupport/DevCommand.swift:59-64` — without an `xtool.yml`, the non-v2 path
   hard-requires a SwiftPM manifest:

   ```
   guard contents.contains("Package.swift") || contents.contains(where: { $0.hasPrefix("Package@") && $0.hasSuffix(".swift") })
       else { throw Console.Error("Could not find Package.swift in this directory.") }
   ```

4. `Sources/PackLib/XcodePacker.swift:223-230` — the only `XcodeProject`/`XcodeWorkspace`
   usage *writes* a throwaway project (`xtool generate-xcode-project`) for a macOS host; no
   code path parses an existing `project.pbxproj` to drive compilation. Repo-wide, the
   `XcodeProject` type is referenced by exactly one call site (`XcodePacker.swift:224`).

5. No `xcodebuild` invocation exists anywhere in the tree
   (`grep -rn xcodebuild --include=*.swift Sources/` → 0 hits), and the CLI exposes no
   `--workspace`, `--scheme` or `--destination` options.

## Reproduction

```bash
git init vlc && cd vlc
git remote add origin https://github.com/videolan/vlc-ios.git
git fetch --depth 1 origin 7d44018ecc91962a4a46e0cdc0703bfe518b7ce5 && git checkout FETCH_HEAD
xtool dev build --triple arm64-apple-ios-simulator -c debug
# => Error: Could not find Package.swift in this directory.
```

With a minimal `xtool.yml` that only sets `version: 2`, `product` and `host.project`, the
build fails with the `host.sources are required … Xcode project phase discovery is not yet
automatic` error above.

## Impact on VLC for iOS (measured)

* `VLC.xcodeproj/project.pbxproj` is 812 207 bytes; `VLC.xcworkspace` additionally references
  `Pods/Pods.xcodeproj`.
* 10 native targets (5 apps: iOS, iOS-no-watch, tvOS, watchOS, visionOS; 3 extensions; 2 test
  bundles), 13 `PBXShellScriptBuildPhase`, 267 Swift + 218 Objective-C sources, 113 `.lproj`,
  33 `.xib`.
* Upstream's own CI uses `xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS`
  (`Buildsystem/gitlab-ci.yml`).

## Proposed solution

1. **Minimum:** make the failure actionable — when `host.project`/`host.target` are set but
   `host.sources` are absent, resolve the target's *sources build phase* from the pbxproj
   (`XcodeProject` already parses pbxproj via `XcodeProj`), instead of demanding a hand-written
   file list.
2. **Full:** an `xtool build --project P.xcodeproj --target T [--workspace W --scheme S]`
   mode that maps PBX phases to xtool operations: sources → compiler, resources → actool/
   ibtool/strings, frameworks → link, script phases → build steps (see the script-phase
   issue), CocoaPods → pods issue.
3. Document the macOS/xcodebuild boundary explicitly in the CLI help so users are not left
   with a SwiftPM-only error message for an Xcode project.

## Acceptance criteria

* `xtool dev build` in a checkout containing only `VLC.xcodeproj` (no `Package.swift`) either
  builds or fails with an error naming the *specific unsupported construct* (e.g.
  "CocoaPods workspace membership unsupported"), never the generic SwiftPM message.
* `xtool build --project … --target VLC-iOS --triple arm64-apple-ios-simulator` compiles the
  target's full sources build phase (267 Swift + 218 ObjC) and produces an `.app`.
* A receipt lists every PBX build phase with a mapping to the xtool operation that executed
  it (or an explicit `unsupported` marker), so coverage is machine-checkable.
* Regression fixture: a two-target `.xcodeproj` (app + unit test) builds on Linux.

## Independent corroboration (second application)

Agent 10's Organic Maps qualification reached the same conclusion from a different codebase:
43 `.xcodeproj` files, 72 native targets, **no** `Package.swift`/`Podfile`/`Cartfile`, and an
upstream build that requires an Xcode workspace build
(`apps/10-organic-maps/REPORT.md` on branch `agent-10-organic-maps` in this repository).
That report additionally identifies a separate, distinct gap (Apple's Metal shader compiler /
`com.apple.product-type.metal-library`) which is **not** covered by this issue.

## Duplicate check

`gh issue list -R p2pKit/fb3cbgcbnf --state all` → 0 issues at filing time (Agent 10/Organic
Maps had filed none). This is the first report of this gap.
