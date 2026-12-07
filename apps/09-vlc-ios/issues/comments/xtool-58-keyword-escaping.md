## Progress on the macro pin: `AppIntentsMacros` now loads — remaining failure is keyword escaping in generated code

Verified on `xtool f2b975aa7` / `x86sim be371ece5` (run
[47900814429](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47900814429)).

### What improved

* The previous hard failure (`plugin for module 'AppIntentsMacros' not found`) is **gone**:
  `AppIntentsMacros` is referenced in 19 compiler invocations and the build proceeds into the
  app target's Swift compilation.
* Asset catalogs and Icon Composer no longer block: the run used `build_variant=default`
  (no icon fallback), and the previous `unsupported Icon Composer fill "automatic"` is absent.

### Remaining failure (single error, no file/line)

```
SwiftDriver VLC-iOS-no-watch normal arm64 com.apple.xcode.tools.swift.compiler
error: keyword 'repeat' cannot be used as an identifier here (in target 'VLC-iOS-no-watch' from project 'VLC')
```

The diagnostic carries no source location, which is characteristic of **macro-generated code**.
The trigger is in the application (`Sources/App/iOS/AudioIntents.swift`, iOS 27 SDK branch):

```swift
@available(iOS 27.0, visionOS 27.0, *)
@AppEnum(schema: .audio.playbackAttributes)
enum PlaybackAttributes: String {
    case shuffle
    case `repeat`                                  // <- keyword, escaped in source

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .shuffle: "SHUFFLE",
        .repeat: "REPEAT_MODE"                     // valid Swift
    ]
}
```

So the source is valid Swift (the case is declared with backticks and referenced as `.repeat`),
but the `@AppEnum` implementation appears to synthesise a member/property for the case without
re-escaping the keyword, producing `…repeat…` in identifier position.

### Proposed fix

* When `@AppEnum`/`@AppIntent`/`AppEntity` code generation emits identifiers derived from case
  or parameter names, escape Swift keywords (at minimum `` `repeat` ``, `` `default` ``,
  `` `class` ``, `` `operator` ``, `` `where` ``, `` `in` ``…) with backticks, or emit the
  escaped spelling taken from the declaration rather than the raw text.
* Emit a source location for generated-code diagnostics (attach the attribute's location) so
  this class of failure is attributable without bisecting the log.

### Acceptance criteria

* `enum X: String { case `repeat` }` with `@AppEnum(schema:)` compiles, and the generated
  `caseDisplayRepresentations` round-trips (a test asserting `X.repeat` resolves).
* VLC's `AudioIntents.swift` compiles and the app target links.
* Any generated-code error names the source declaration it came from.

This is the only build error in the run — everything else (IB, assets, SwiftPM products,
framework embedding) is green on this pin.
