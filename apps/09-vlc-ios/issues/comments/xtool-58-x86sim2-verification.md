## `v1.5.0-x86sim.2` verification: the 4 macro errors persist — diagnostics + SDK interface evidence

Run [47965660286](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47965660286)
(pin `xtool 4ce75f63c / Tauri+OAM v1.5.0-x86sim.2`, `x86sim e8e1e2a61`, 01:48:36Z → 02:05:42Z,
≈17 min, **no OOM**: with `-jobs 2`, `SWIFT_DRIVER_JOBS=2`, `SWIFT_ENABLE_EXPLICIT_MODULES=NO`,
`DEBUG_INFORMATION_FORMAT=dwarf`, `ONLY_ACTIVE_ARCH=YES` the job completes and uploads).

### Exact compiler diagnostics (4 unique errors, all inside expansions)

```
macro expansion @UnionValue:2:1: error: type 'AudioItem' does not conform to protocol '_IntentValue'
macro expansion @UnionValue:2:1: error: type 'PlaylistOwner' does not conform to protocol '_IntentValue'

macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'AlbumEntity' conform to '_IntentValue'
macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'ArtistEntity' conform to '_IntentValue'
```

(The earlier `'_IntentValueRepresentable'` and `'init()' is unavailable` messages are gone —
this build reports only `_IntentValue`.)

Failing tasks: `SwiftCompile normal arm64` and `SwiftEmitModule normal arm64` in
`VLC-iOS-no-watch`; everything else (IB, assets, pods, SwiftPM products, framework embedding)
is green.

### `AppIntents.swiftinterface` check (as requested)

`/…/iPhoneSimulator.sdk/System/Library/Frameworks/AppIntents.framework/Modules/AppIntents.swiftmodule/x86_64-apple-ios-simulator.swiftinterface`:

| Declaration | Count | Line |
|---|---|---|
| `protocol _IntentValue` | **2** | `8417` (`@_alwaysEmitConformanceMetadata public protocol _IntentValue`) |
| `protocol _IntentValueRepresentable` | **1** | `9271` (`nonisolated public protocol _IntentValueRepresentable : AppIntents::_IntentValue`) |
| `macro AppEntity` | **1** | `3356` (`@attached(memberAttribute) @attached(extension, conformances: AppIntents::AppEntity, …`) |
| `class EntityProperty` | **1** | (present; used by the expansions that fail) |

So the SDK declares both protocols and both macros; the expansion is simply not synthesising the
`_IntentValue` conformance for the entity types, and `@UnionValue` is not synthesising it for the
union enums.

### Triggering declarations (application, unmodified)

`Sources/App/iOS/AudioEntities.swift`

```swift
enum AudioItem { … }          // @UnionValue over entity cases (line 22)

@available(iOS 27, *)
@AppEntity(schema: .audio.album)
struct AlbumEntity {
    static let defaultQuery = AlbumEntityQuery()
    let id: Int
    var title: String
    var artistName: String
    var artists: [ArtistEntity]      // ← "EntityProperty requires AlbumEntity…" arises here
    var universalProductCode: String?
    var displayRepresentation: DisplayRepresentation { … }
    init(album: VLCMLAlbum) { … }    // only initialiser
}

@available(iOS 27, *)
@AppEntity(schema: .audio.artist)
struct ArtistEntity { … init(artist: VLCMLArtist) { … } }

enum PlaylistOwner { … }      // @UnionValue over entity cases (line 240)
```

### What seems still missing in the generated code

1. `@AppEntity` must emit `extension AlbumEntity: _IntentValue { … }` (and the same for
   `ArtistEntity`) **before** the `EntityProperty` members that constrain on it — the current
   expansion refers to the conformance that it never writes.
2. `@UnionValue` must emit `_IntentValue` for `AudioItem` / `PlaylistOwner` (the
   `_IntentValueRepresentable` half already works).
3. Property-level parameters that mention entity types (`artists:`, `album:`) need the same
   conformance available at member-generation time (ordering inside one expansion).

### Acceptance criteria

* `AlbumEntity`, `ArtistEntity` compile under `@AppEntity(schema:)` and
  `EntityProperty<AlbumEntity>`/`EntityProperty<ArtistEntity>` are legal.
* `@UnionValue` enums over entity cases compile (`AudioItem`, `PlaylistOwner`).
* Fixture in the OpenAppleMacros suite with (a) a custom-init entity, (b) an entity property
  referencing another entity, (c) a union of entities.
* VLC's `AudioEntities.swift` compiles and `VLC-iOS-no-watch` links.

Artifacts: `campaign-09-vlc-ios-evidence` of the run — `logs/12d-xcodebuild-build.log` (full
expansion trees), `logs/12c6-appintents-interface.log` (the interface counts above),
`meta/12d-xcodebuild-build.json` (timings/RSS).
