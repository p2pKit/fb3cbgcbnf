# External `xtool` manifest for Ice Cubes — experiment, not a faithful build

Files here express Route B of [`../BUILD-ANALYSIS.md`](../BUILD-ANALYSIS.md#4-feasibility-of-each-build-route-honest-classification):
build Ice Cubes from a hand-written SwiftPM wrapper plus an `xtool.yml`, **without editing the app**.

| File | Purpose |
|---|---|
| `Package.swift.template` | wrapper manifest: 1 app executable + 4 extension executables + 13 local packages + 4 remote packages |
| `xtool.yml.template` | `xtool.yml` **v1**: `product`, `infoPath`, `iconPath`, `resources`, `extensions[]` |
| `materialize.sh` | verifies the pinned commit, refuses dirty trees, installs both files at the checkout root, writes the git-ignored `IceCubesApp.xcconfig` |

## Verdict up front

**This route is expressible and was written, but it is not faithful and is not the recommended
qualification path.** The recommendation is Route A — the platform's own Xcode-project engine
(Swift Build via `x86sim`, `xcodebuild -scheme IceCubesApp`), which consumes the real
`IceCubesApp.xcodeproj` including its four embedded extensions.

Reason, in one line: Ice Cubes' five targets get their sources from **Xcode 16 file-system
synchronised groups** with per-target exception sets, and a SwiftPM wrapper can only re-declare
that membership by hand — so the wrapper necessarily compiles a *different* product than the
project does.

The concrete deviations are documented as D1–D7 in the header of `Package.swift.template` and are
summarised in the build analysis:

1. **D1 — membership drift.** The real project compiles `IceCubesAppIntents` four different ways
   (app: all-but-`ListEntity`; widgets: 3 files; other extensions: none). SwiftPM cannot compile
   one directory with two memberships, so the wrapper links one superset library into the app *and*
   the widgets extension.
2. **D2/D3 — assets.** `actool` is not driven the way the project drives it, and
   `xtool.yml:iconPath` accepts **PNG only**, so the Icon Composer `AppIcon.icon` /
   `AppIcon.solidimagestack` cannot be reproduced; the wrapper falls back to the 1024×1024 source
   PNG and loses dark/tinted/layered variants.
3. **D4 — entitlements** are attached but inert without signing (App Group, Keychain, CloudKit, APS).
4. **D5 — build settings** stored in the project (18.5 deployment target, `SWIFT_VERSION 6.0`,
   `complete` strict concurrency, `GENERATE_INFOPLIST_FILE`, `ASSETCATALOG_*`, alternate icons,
   `UIAppFonts`) are only partly representable.
5. **D6 — binary SDKs.** `RevenueCat` and `WishKit` are `.xcframework` binary targets; slice
   selection for a SwiftPM-on-Linux Darwin destination is unverified at the pinned `xtool` revision.
6. **D7 — string catalog** `Localizable.xcstrings` is copied, not compiled by `xcstringstool`.

## How to use (only after the baseline secrets exist)

```bash
# 1. checkout the pinned app
git clone https://github.com/Dimillian/IceCubesApp.git "$RUNNER_TEMP/ice"
git -C "$RUNNER_TEMP/ice" checkout 98098b9c4b5928f89f338203193c2bf40ab7f38c

# 2. install the manifest (adds exactly 2 new files + the git-ignored xcconfig)
apps/05-ice-cubes/xtool/materialize.sh "$RUNNER_TEMP/ice"

# 3. build with the pinned xtool (SDK already installed by the workflow)
cd "$RUNNER_TEMP/ice" && xtool dev build --configuration debug
```

Every artifact produced this way must be labelled
`REDUCED-FIDELITY (external xtool manifest)` and must never be used to claim an application or
platform defect. Defects are only asserted from the faithful Route A build.

## Status

Written and statically reviewed against `xtool@4af76c88`'s `PackSchema.swift`, `XcodePacker.swift`
and `Examples/DemoExtensions/xtool.yml`. **Never executed**: the pinned `xtool` image and Xcode 27.2
SDK store are behind repository secrets that are not provisioned yet — see
[`../CHECKPOINT.md`](../CHECKPOINT.md).
