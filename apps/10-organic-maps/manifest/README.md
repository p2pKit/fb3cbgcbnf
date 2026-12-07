# External build manifest attempt (NOT a working app build)

This directory records the external, non-invasive build manifest that the qualification workflow
probes. It exists so that the platform's intake can be tested without touching the application
tree. It is **not** presented as a substitute for the real Xcode build.

## `xtool.yml`

`xtool.yml` describes bundle metadata and resources for a SwiftPM product. It cannot describe a
`com.apple.product-type.metal-library`, a workspace of 43 projects, or an Objective-C++/Swift mixed
app target. It is kept here as the declarative half of the attempt.

## Why there is no `Package.swift`

Adding a `Package.swift` that compiles a stub would produce an `.app` that is not Organic Maps.
Adding one that lists the real 1 088 app sources cannot work:

- SwiftPM targets are single-language; the app mixes 396 Swift and 127 ObjC++ files behind one
  bridging header;
- the 30 static libraries are Xcode targets with per-target flags and module maps;
- SwiftPM has no Metal-library product type, and the pinned toolchain has no Metal compiler.

The qualification therefore records an honest **blocked** result for the build phase instead of a
fabricated artifact. See `../BUILD-ANALYSIS.md` for the full evaluation and evidence.

## What the workflow does with this directory

The `build-qualification` job (when secrets exist) provisions the pinned baseline, then records:

1. `xtool --help` / `xtool dev build --help` — the actual build intake of the pinned CLI;
2. the presence of `metal` / `metallib` / `xcrun metal` in the installed slim SDK;
3. the app's required Metal-library product (`com.apple.product-type.metal-library`) and the
   `shaders_metal.metallib` loader.

Those three facts are sufficient to classify the phase as platform-blocked without pretending to
have built the application.
