# [xtool] Objective-C prefix headers and per-configuration C/C++/ObjC build settings cannot be expressed

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P2 (silent miscompilation risk for any pre-PCH-era Objective-C codebase)
**Blocking scope:** build (correctness, not just linkage)
**Status:** CONFIRMED capability gap (source-verified; falsifiable probe in the Phase B run)

---

## Summary

The v2 manifest models a bridging header but has **no prefix header** (`GCC_PREFIX_HEADER`)
and no per-configuration Objective-C/C++ settings. Unknown keys are decoded leniently, so a
manifest that declares `prefixHeader:` is accepted and ignored — the build then compiles
translation units without the macros the code depends on. For a codebase where the PCH
carries ubiquitous imports/defines, that is either a hard compile failure or, worse, a
silently different program.

## Evidence (pinned revision)

1. `Sources/PackLib/PackSchema.swift:102-133` — the complete v2 `host` field set: `sources`,
   `assetCatalogs`, `storyboards`, `stringsFiles`, `bridgingHeader`, `infoPath`,
   `entitlementsPath`, `deploymentTarget`, `swiftDefines`, `debugSwiftDefines`,
   `releaseSwiftDefines`, `linkedFrameworks`, `linkedLibraries`, `extraSwiftFlags`,
   `extraLinkerFlags`. No `prefixHeader`, no ObjC/C++ flag map.
2. Repo-wide, `prefixHeader` / `-include` handling does not exist
   (`grep -rniE "prefixheader|-include\b|prefix_header" --include=*.swift Sources/` → 0 hits).
3. `Sources/PackLib/OriginalHostCompiler.swift:63-150` (swiftc) and `:180-220` (clang) build
   argument lists from that field set only; the only per-configuration distinction is
   `debugSwiftDefines`/`releaseSwiftDefines`.
4. `Sources/PackLib/OriginalHostCompiler.swift:143` and `:215` — linking takes
   `linkedFrameworks`/`linkedLibraries`, so framework/library flags are expressible, but
   compile-time ObjC flags (`-fobjc-arc`, `-fexceptions`, `-std=gnu++20`, `-stdlib=libc++`)
   are not, beyond what the compiler defaults to.

What VLC for iOS depends on (`VLC.xcodeproj/project.pbxproj`):

* `GCC_PREFIX_HEADER = "Sources/Headers/VLC-iOS-Prefix-Header.pch"` (all iOS configs; tvOS
  variant too) — compiled into essentially every translation unit.
* `SWIFT_OBJC_BRIDGING_HEADER = "Sources/Headers/VLC-iOS-Bridging-Header.h"` (expressible).
* `CLANG_CXX_LANGUAGE_STANDARD = gnu++20`, `CLANG_CXX_LIBRARY = libc++`,
  `GCC_ENABLE_CPP_EXCEPTIONS = YES` (Debug) / `NO` (Release) — per configuration.

## Reproduction / falsifiable probe

The Phase B run builds `probe B`, a dependency-free app whose `hello.m` contains:

```objc
#ifndef PROBE_PREFIX_HEADER_APPLIED
#error "prefix header was not applied to this translation unit"
#endif
```

with a manifest declaring `prefixHeader: Probe/Support/Probe-Prefix-Header.pch`. Outcomes are
unambiguous:

* build fails with the `#error` → prefix header ignored (the expected result),
* build succeeds → some mechanism applied it (would contradict the source reading).

## Proposed solution

1. Add `host.prefixHeader` (single path) and `host.prefixHeaders` (ordered list), passed as
   `-include <pch>` to **both** clang and swiftc (swiftc via `-Xcc -include -Xcc <pch>`, or by
   compiling the PCH and using `-Xcc -include-pch`).
2. Add `host.objcFlags` / `host.cxxFlags` / `host.cFlags` with `debug*`/`release*` variants,
   mirroring the existing `*SwiftDefines` pattern.
3. Turn unknown keys into an error (or a warning that names the ignored key) so a manifest
   cannot silently drop a required build setting.
4. Record the effective compiler command lines in the build receipt.

## Acceptance criteria

* `probe B` without `prefixHeader` fails with the `#error`; with `prefixHeader` it compiles,
  and the receipt/`-v` log shows `-include …/Probe-Prefix-Header.pch` on the clang line and the
  `-Xcc` equivalent on the swiftc line.
* `host.cxxFlags: ["-std=gnu++20", "-stdlib=libc++"]` appears verbatim in the clang++ invocation
  for a `.mm` file, and differs between Debug and Release when the `debug*`/`release*` variant
  is used.
* An unknown `host.*` key produces a diagnostic naming the key (non-silent).
* VLC for iOS's `Sources/Headers/VLC-iOS-Prefix-Header.pch` compiles as a PCH and is applied to
  a sample of its ObjC sources without `-Wundef`/`#error` fallout.

## Duplicate check

No existing issue at filing time.
