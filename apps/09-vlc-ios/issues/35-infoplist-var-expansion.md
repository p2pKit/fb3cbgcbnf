# SwiftPM path does not expand `$(…)` in the app Info.plist, so a macro overrides `CFBundleExecutable` and the bundle cannot be installed

**Component:** `xtool 4af76c8807293861beb9fe948b781477ec3d35bf`, SwiftPM (plan/pack) path
**Priority:** P2 — produces a build that looks successful but cannot be installed
**Status:** reproduced on the campaign runner (install refused with the literal macro in the error)
**Found by:** Agent 09 — VLC for iOS (`videolan/vlc-ios@7d44018e`); discovered through a probe app that links and embeds VLCKit

## Summary

When the application's `Info.plist` (declared via `infoPath`) contains Xcode build-setting
references such as `$(EXECUTABLE_NAME)`, the SwiftPM path **copies them literally** and lets them
override the values xtool itself generated. The bundle then declares

```
CFBundleExecutable = $(EXECUTABLE_NAME)
```

which makes `x86sim install` refuse the `.app` (and would make a device install fail the same
way). The v2 original-host path expands `$(…)` (`BundleAssembler.expandXcodeVariables`); the
SwiftPM path does not, so behaviour diverges between the two build modes.

## Reproduction (real run)

Run [47748657923](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47748657923),
artifact `campaign-09-vlc-ios-evidence`.

Probe package (SwiftPM, one auto library product with an `@main` SwiftUI app) that links and
embeds VLCKit 4.0.0-a27; `Info.plist` contains the conventional Xcode keys:

```xml
<key>CFBundleExecutable</key><string>$(EXECUTABLE_NAME)</string>
<key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
```

```bash
xtool dev build --triple arm64-apple-ios-simulator -c debug     # rc=0, .app produced (100 MB)
x86sim --phone vlc09 install .../VLCKitProbeLib.app
```

```
VLCKitProbeLib.app: its executable "$(EXECUTABLE_NAME)" (CFBundleExecutable) is missing or not a Mach-O
```

and launch consequently fails:

```
FBSOpenApplicationServiceErrorDomain, code=4: Simulator device failed to launch com.example.vlckitspmprobe
x86sim logs: no app com.example.vlckitspmprobe on device
```

## Cause (source)

`Sources/PackLib/Planner.swift` (~L171-190) builds correct defaults:

```swift
var infoPlist: [String: Sendable] = [
    "CFBundleIdentifier": bundleID,
    "CFBundleName": library.name,
    "CFBundleExecutable": library.name,
    …
]
```

then merges the host plist **verbatim**, with no expansion step:

```swift
if let plist {
    let data = try await Data(reading: URL(fileURLWithPath: plist))
    let info = try PropertyListSerialization.propertyList(from: data, format: nil)
    if let info = info as? [String: Sendable] {
        infoPlist.merge(info, uniquingKeysWith: { $1 })     // "$(EXECUTABLE_NAME)" wins
    }
}
```

`Sources/PackLib/Packer.swift` (~L198-217) then writes `product.infoPlist` unchanged into the
bundle's `Info.plist` (it only adds `UIRequiredDeviceCapabilities`, `LSRequiresIPhoneOS`,
`CFBundleSupportedPlatforms`, icon keys).

The expansion machinery already exists for the other path:
`Sources/PackLib/BundleAssembler.swift:663-672` (variable set) and `:723-740`
(`expandXcodeVariables`).

## Proposed fix

1. In `Planner`/`Packer`, expand `$(KEY)` / `${KEY}` in every string of the merged Info.plist
   before writing it, reusing `BundleAssembler.expandXcodeVariables` with at least:
   `PRODUCT_NAME`, `EXECUTABLE_NAME`, `PRODUCT_BUNDLE_IDENTIFIER`, `MARKETING_VERSION`,
   `CURRENT_PROJECT_VERSION`, `DEVELOPMENT_LANGUAGE`, `PRODUCT_BUNDLE_PACKAGE_TYPE`.
2. Never let an unexpanded value override a key xtool generated: if a reference cannot be
   resolved, fail with "unresolved build setting `KEY` in Info.plist" instead of shipping `$()`.
3. Show the effective Info.plist in the build receipt (it already records frameworks/UUIDs).

## Acceptance criteria

* The probe above installs: `x86sim install <app>` returns 0, `x86sim listapps` shows the bundle,
  and `x86sim launch` starts it.
* The installed `Info.plist` contains `CFBundleExecutable = VLCKitProbeLib` and a resolved
  `CFBundleIdentifier`, with no `$(` anywhere.
* An unresolvable reference fails the build naming the key (not a silent `$()` in a product).
* v2 original-host output is unchanged (expansion still applied there).

## Duplicate check

`gh issue list -R ios-linux/xtool --state all` before filing: #15 Metal, #16 workspace builds,
#17 KMP Swift Export, #18 extension debug dylib, #19 AppIntents phrases, #20 ObjC header search,
#21 unknown manifest keys, #22 actool/ibtool staging, #24 LD_LIBRARY_PATH leak, #25 test bundles,
#26 SDK modules, #27/#28 Messages stubs, #29 simulator parts, #30 ibtool <barButtonItem>,
#32 lld stubs, #33 macOS triple, #34 genstrings. None covers Info.plist variable expansion in the
SwiftPM path.
