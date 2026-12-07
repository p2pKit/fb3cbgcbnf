# Swift Build: `@AppIntent` / `@AppEntity` macro expansion fails — `plugin for module 'AppIntentsMacros' not found`

**Component:** Swift Build / Sweetpad cross-compilation (`x86sim 7a134e6e1` + `xtool d3a10c399`, Xcode 27.2 SDK)
**Priority:** P2 — blocks any app whose Swift sources use Apple's macro-based frameworks
**Status:** reproduced; deterministic
**Found by:** Agent 09 — VLC for iOS (`videolan/vlc-ios@7d44018e`), 12 Swift files use App Intents macros

## Summary

Once the asset-catalog, Interface Builder and SwiftPM-product issues are resolved, the VLC
app target reaches Swift compilation and fails while expanding App Intents macros:

```
error: external macro implementation type 'AppIntentsMacros.AppEntityMacro' could not be found
       for macro 'AppEntity(schema:)'; plugin for module 'AppIntentsMacros' not found

error: external macro implementation type 'AppIntentsMacros.AppIntentMacro' could not be found
       for macro 'AppIntent(schema:)'; plugin for module 'AppIntentsMacros' not found
```

`SwiftEmitModule` and `SwiftCompile` both fail, so the target never links.

## Reproduction

```bash
x86sim dev setup swiftbuild && x86sim dev setup cocoapods
cd vlc-ios && pod install
x86sim tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
  -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO build
```

Failing tasks (`logs/12d3-xcodebuild-icon-off.log`):

```
SwiftCompile normal arm64 (in target 'VLC-iOS-no-watch' from project 'VLC')
SwiftEmitModule normal arm64 Emitting module for VLC
error: … plugin for module 'AppIntentsMacros' not found
```

Macro usage in this application (12 files):

| Macro | Occurrences |
|---|---|
| `@AppEntity` | 6 |
| `@AppEnum` | 3 |
| `@AppIntent` | 4 |
| `@Parameter` | 9 |

Files include `Sources/App/iOS/PlayPauseIntent.swift`, `VideoIntents.swift`,
`VideoEntities.swift`, `RadioStationEntity.swift`, `AppShortcuts.swift`.

## Why it blocks

Macros are compiler plugins: the plugin must be built for the **host** and passed to the
compiler (`-load-plugin-executable` / `-plugin-path`), with the plugin's own dependencies
available. In a cross-compilation setup that requires building `AppIntentsMacros` (and
`SwiftSyntax`-based plugins generally) for the Linux host and wiring them into the
`SwiftCompile`/`SwiftEmitModule` invocations. Nothing in the current invocation supplies them,
so every file that uses an App Intents macro fails.

This is the same class as `BASELINE.md` §4's "Swift Macro host plugins (`CompilerPluginSupport`)"
constraint — now reproduced concretely.

## Possible fixes

1. Discover macro targets from the project/SwiftPM graph, build them for the host toolchain,
   and pass `-load-plugin-executable <host-bin>#<module>` (or a plugin search path) to
   `SwiftCompile` and `SwiftEmitModule`.
2. Support `CompilerPluginSupport`/`-plugin-path` in the generated build description and in
   Sweetpad's PIF mapping.
3. If a plugin genuinely cannot be built for the host, fail with an explicit
   "macro plugins unsupported" diagnostic naming the macro and the module — never a raw
   "plugin not found" from inside the compiler.

## Acceptance criteria

* A fixture target using `@AppIntent(schema:)` + `@AppEntity(schema:)` compiles (`rc=0`) and the
  expansion is visible in the emitted Swift interface.
* `VLC-iOS-no-watch` compiles all 12 App-Intents files and links `VLC for iOS.app`.
* The build log/receipt lists each macro plugin used and the host binary it was loaded from.
* A missing plugin produces the explicit diagnostic above.

## Duplicate check

`gh issue list -R ios-linux/xtool --state all` before filing: #19 concerns
`appintents-phrases.json` at **release** time, not macro expansion; #38 is Info.plist expansion.
No macro/compiler-plugin issue exists.
