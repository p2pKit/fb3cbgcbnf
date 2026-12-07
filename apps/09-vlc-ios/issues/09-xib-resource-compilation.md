# [xtool] `.xib` Interface Builder files are not compiled (only `.storyboard` is accepted)

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P2 (a raw `.xib` copied into a bundle cannot be loaded at runtime)
**Blocking scope:** build + feature (any screen defined in a XIB)
**Status:** CONFIRMED capability gap (source-verified; reproduced error in the Phase B run)

---

## Summary

The native resource compiler accepts `.xcassets`, `.storyboard` and `.strings`. A `.xib` is
rejected by the `storyboards` field (it demands the `storyboard` extension) and, if placed under
`resources:`, is copied to the bundle verbatim instead of being compiled to a `.nib`. Xcode
compiles XIBs to `.nib` with `ibtool`; shipping an uncompiled XIB means
`UINib(nibName:)`/`init(nibName:)` cannot load it.

## Evidence (pinned revision)

1. `Sources/PackLib/NativeResourceCompiler.swift:32-45` — the only Interface Builder input:

   ```swift
   for path in host.storyboards ?? [] {
       let source = try input(path, extension: "storyboard", directory: false, relativeTo: workingDir)
       output.copies.append(try await compileStoryboard(source, in: temporaryDir))
   }
   ```

   `input(_:extension:directory:)` throws `Expected an existing .storyboard input at …` for a
   `.xib` path (`Sources/PackLib/NativeResourceCompiler.swift:48-58`).

2. `Sources/PackLib/NativeResourceCompiler.swift:94-105` — the compiled output is
   `<Name>.storyboardc` via `x86sim tool ibtool` with `X86SIM_IBTOOL_STRICT=1`
   (`:123-137`). There is no `.nib` production anywhere.

3. `grep -rniE "\.xib" --include=*.swift Sources/` → 0 hits.

What VLC for iOS ships: **33 `.xib` files**, including the whole player UI
(`Sources/Playback/Player/VideoPlayer-iOS/Subviews/PlayingExternallyView.xib`), queue, cloud
browsers, first-steps onboarding and the tvOS player (`VLCFullscreenMovieTVViewController.xib`).

## Reproduction / falsifiable probe

`probe D` in the Phase B run hands a valid UIKit `.xib` to the only Interface Builder field:

```yaml
host:
  storyboards:
    - Probe/ProbeView.xib
```

Expected (and recorded): `Error: Expected an existing .storyboard input at Probe/ProbeView.xib.`

## Proposed solution

1. Accept `.xib` in the same field (or a new `host.xibs`) and compile with
   `ibtool --compile <Name>.nib <Name>.xib` (via `x86sim tool ibtool`), copying the `.nib`
   into the bundle, preserving `.lproj` parents for localized XIBs.
2. Support `ibtool --flatten`/`--module` options needed for Swift classes referenced from XIBs.
3. Detect `.xib` files passed through `resources:`/`host.sources` and warn that they will not
   be loadable (or auto-route them through the compiler).

## Acceptance criteria

* `probe D` builds and the resulting `.app` contains `ProbeView.nib` (not `ProbeView.xib`).
* A localized XIB under `xx.lproj/` lands in `xx.lproj/Name.nib`.
* Runtime check: launching a probe screen that calls `UINib(nibName: "ProbeView")` succeeds
  (no `Could not load NIB in bundle`).
* All 33 VLC XIBs compile, including the tvOS player and the Storyboard-independent subviews.

## Duplicate check

No existing issue at filing time.
