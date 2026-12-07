## Progress on the current pin: macros load and assets compile — remaining failure is `@AppEntity` / `@UnionValue` codegen fidelity

Verified on `xtool 9944ec859` / `x86sim 92ccf0760 (170f6313)` / `actool 70171ac75`
(run [47927762301](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47927762301)).

### Previously blocked steps now pass

* Asset catalogs compile with **no crash and no PDI diagnostics**: `actool --print-asset-tag-combinations`
  and both `--compile` invocations for `Images.xcassets` + the three `.icon` bundles complete
  (i.e. `#74` and `#61` are effective here).
* `AppEntityMacro` / `AppIntentMacro` / `AppEnumMacro` / `_UnionValueMacro` are all found and
  expand (no "plugin not found").
* `@AppEnum` keyword escaping is fixed (the previous `repeat` error is gone).

### Remaining errors — all inside macro expansions

```
macro expansion @AppEntity:1:13: error: 'init()' is unavailable

macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'ArtistEntity' conform to '_IntentValue'
macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'AlbumEntity' conform to '_IntentValue'

macro expansion @UnionValue:1:1: error: type 'AudioItem' does not conform to protocol
  '_IntentValueRepresentable' / '_IntentValue'
macro expansion @UnionValue:1:1: error: type 'PlaylistOwner' does not conform to protocol
  '_IntentValueRepresentable' / '_IntentValue'
```

### Triggering declarations (application, unmodified)

`Sources/App/iOS/AudioEntities.swift`:

```swift
@available(iOS 27, *)
@AppEntity(schema: .audio.album)
struct AlbumEntity {
    static let defaultQuery = AlbumEntityQuery()
    let id: Int
    var title: String
    var artistName: String
    var artists: [ArtistEntity]
    var universalProductCode: String?
    var displayRepresentation: DisplayRepresentation { … }

    init(album: VLCMLAlbum) { … }        // ← only initialiser; no init()
}

@available(iOS 27, *)
@AppEntity(schema: .audio.artist)
struct ArtistEntity {
    static let defaultQuery = ArtistEntityQuery()
    let id: Int
    var name: String
    var displayRepresentation: DisplayRepresentation { … }

    init(artist: VLCMLArtist) { … }      // ← only initialiser; no init()
}
```

`AudioItem` (line 22) and `PlaylistOwner` (line 240) are `@UnionValue`-annotated enums whose
cases carry these entity types.

### What appears to differ from Apple's expansion

1. The generated code calls `init()` on the entity (or synthesises a memberwise init that needs
   one) although the type deliberately provides only `init(album:)` / `init(artist:)`.
   Apple's `@AppEntity(schema:)` accepts such entities (this code ships in VLC).
2. The generated `EntityProperty` wrappers require `_IntentValue` conformance that the macro is
   itself supposed to synthesise for these entity types; it is missing.
3. `_UnionValue` expansion does not synthesise `_IntentValueRepresentable` / `_IntentValue` for
   the union enums (`AudioItem`, `PlaylistOwner`).

### Proposed fix

* Synthesise the `_IntentValue` / `_IntentValueRepresentable` conformances for `@AppEntity`
  types **before** generating `EntityProperty` members (mirroring the SDK's expansion order).
* Do not require a default `init()`: build members from the declared properties instead of
  calling `init()`, or accept types whose only initialisers take domain objects.
* For `_UnionValue`, emit the same conformances Apple's macro emits for a union of entity cases.

### Acceptance criteria

* `AlbumEntity` / `ArtistEntity` (with only `init(album:)` / `init(artist:)`) compile under
  `@AppEntity(schema:)`, and `EntityProperty<AlbumEntity>` is legal.
* `@UnionValue` enums carrying those entities compile.
* A fixture reproducing both shapes (custom-init entity, union of entities) is added to the
  macro test suite.
* VLC's `AudioEntities.swift` compiles and the target links.

This is the last category of error in the run: IB, SwiftPM products, asset catalogs, keyword
escaping and plugin loading are all clean on this pin.
