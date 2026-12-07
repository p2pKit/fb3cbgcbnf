# [xtool] CocoaPods integration is absent: `Pods/Pods.xcodeproj` cannot be consumed and pod targets are never built

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P1 (a large share of real-world iOS apps are CocoaPods-based)
**Blocking scope:** build
**Status:** CONFIRMED capability gap (repo-wide source verification; reproduced)

---

## Summary

`xtool` has no CocoaPods awareness at all. It cannot run the equivalent of `pod install` as
part of a build, cannot read `Pods/Pods.xcodeproj`, and cannot compile or link pod targets.
An application whose entire dependency surface lives in `Podfile`/`Podfile.lock` therefore
cannot be built, even when the app's own sources are expressible.

## Evidence (pinned revision, 193 Swift files)

```text
$ grep -rniE "cocoapods|podfile|pod install|\bpod\b" --include=*.swift Sources/ | wc -l
0
```

* No `Podfile`/`Podfile.lock` parsing, no `[CP]` script-phase emulation, no pod target graph.
* The only workspace model in the tree is `Sources/XcodeProjects/XcodeWorkspace.swift`
  (XML read/write of `contents.xcworkspacedata`), used solely by `XcodePacker` to *emit* a
  workspace for a generated project (`Sources/PackLib/XcodePacker.swift:227-230`). Nothing
  resolves the file references and builds their targets.
* `Sources/PackLib/PackSchema.swift` v2 has `frameworks[].producer: gradle|prebuilt` only —
  there is no discovered/buildable "pod" producer kind.

## Reproduction (what the application actually needs)

`vlc-ios` declares 7 pods + 8 transitive (`Podfile.lock`, CocoaPods 1.16.2):

```
GoogleAPIClientForREST/Drive 4.2, GoogleSignIn 9.2, GTMAppAuth 5.0, ADAL 1.2.10 (git, code.videolan.org),
OneDriveSDK 1.3.0 (git), ObjectiveDropboxOfficial 7.4.2, box-ios-sdk-v2 1.2.3 (git)
```

Its `Podfile` also applies `use_modular_headers!`, `inhibit_all_warnings!`, and a
`post_install` hook that rewrites `ARCHS`, `SUPPORTED_PLATFORMS`, `IPHONEOS_DEPLOYMENT_TARGET`
and `CLANG_CXX_LIBRARY` for every pod target. `VLC.xcworkspace/contents.xcworkspacedata`
references `Pods/Pods.xcodeproj`, which exists only after `pod install`.

Empirical attempt (inside the pinned SDK runner):

```bash
gem install --user-install cocoapods -v 1.16.2      # Ruby 3.2.3 on ubuntu-24.04
pod --version                                        # (see run evidence)
cd <vlc-ios>; pod install
xtool dev build --triple arm64-apple-ios-simulator -c debug
# => Error: Could not find Package.swift in this directory.
```

CocoaPods itself can run on Linux (it is Ruby), but its output is an Xcode project that only
`xcodebuild` consumes — which does not exist here (see issue "No Linux build path for
existing Xcode projects/workspaces").

## Proposed solution

1. **Pod graph ingestion:** parse `Podfile`/`Podfile.lock` (or shell out to `pod install
   --deployment` and read `Pods/Pods.xcodeproj` + `Pods/Target Support Files/*.xcconfig`).
2. **Per-pod compilation:** build each pod target with xtool's clang/swift cross-compilation,
   honouring `use_modular_headers!` and the `post_install` build-setting rewrites.
3. **Linkage:** produce a static `libPods-<target>.a` equivalent (or per-pod archives) and link
   it into the app; copy `[CP] Copy Pods Resources` output.
4. **Failure mode:** if a pod is unsupported (git-sourced pod, `prepare_command`), fail with
   the pod name and reason instead of a generic SwiftPM error.
5. Document that pods which run `xcodebuild` inside `prepare_command` remain out of scope.

## Acceptance criteria

* On the pinned `vlc-ios` checkout, `xtool build --triple arm64-apple-ios-simulator`
  resolves all 28 pod graph entries (7 declared + transitive, including the 4 git-sourced pods), compiles them, and links `VLC-iOS` without unresolved
  symbols from `GoogleSignIn`/`GTMSessionFetcher`/`OneDriveSDK`/`ADAL`.
* The produced `.app` contains `Frameworks/libPods*.dylib` or an equivalent static link, and
  `llvm-objdump --macho --dylibs-used` shows the pod products.
* `pod install` is invoked by xtool when `Podfile.lock` is newer than `Pods/Manifest.lock`,
  mirroring the `[CP] Check Pods Manifest.lock` phase.
* A fixture app with one podyfied static library builds and launches on `x86sim` at 1x.

## Duplicate check

No existing issue (`gh issue list -R p2pKit/fb3cbgcbnf --state all` → 0 at filing). This is
the first CocoaPods report.
