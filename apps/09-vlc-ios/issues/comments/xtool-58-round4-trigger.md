## ROUND 4 RESULT: the single trigger is `@UnionValue` in the same file — everything else is innocent

Run [47977981042](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47977981042)
(diag-only, no runtime, no xcodebuild; artifact `campaign-09-vlc-ios-evidence`, `diag/round4/`).

### Matrix (identical flags: `-typecheck -target arm64-apple-ios15.0-simulator -swift-version 5 -enable-cross-import-overlays -dump-macro-expansions`, plugin `OpenAppleMacrosServer#AppIntentsMacros`)

| Variant | Content | rc | errors |
|---|---|---|---|
| **v1_full** | `import MediaIntents`, `@UnionValue AudioItem` above the entities, order Song(IndexedEntity) → Album → Artist, `defaultQuery` + custom inits | **1** | **2** |
| v1_emit_module | same, `-emit-module -experimental-skip-non-inlinable-function-bodies-without-types` | 1 | 2 |
| v2_no_mediaimport | `import MediaIntents` removed | 1 | 2 |
| **v3_no_unionvalue** | `@UnionValue enum AudioItem` removed | **0** | **0** |
| v4_artist_first | reversed declaration order (Artist → Album → Song) | 1 | 2 |

**`@UnionValue` is the switch.** `import MediaIntents`, `IndexedEntity`, `@Property(indexingKey:)`,
custom initialisers, `-emit-module`, and declaration order are all irrelevant.

### The 2 errors (v1_full)

```
macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'ArtistEntity' conform to '_IntentValue'
  note: expanded code originates here → Repro4.swift:35:5 (property 'artists')

macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'AlbumEntity' conform to '_IntentValue'
  note: expanded code originates here → Repro4.swift:19:5 (property 'album')
```

### The `@UnionValue` expansion that makes them fail

```swift
@available(iOS 27, *)
extension AudioItem: AppIntents._IntentValueRepresentable, AppIntents.AppUnionValue {
    typealias ValueType = Self
    typealias UnwrappedType = Self
    typealias Specification = AppIntents.EmptyResolverSpecification<Self>

    nonisolated static var defaultResolverSpecification: AppIntents.EmptyResolverSpecification<Self> {
        AppIntents.EmptyResolverSpecification()
    }

    nonisolated static var allIntentValueTypes: [any AppIntents._IntentValue.Type] {
        [ (SongEntity).self, (AlbumEntity).self, (ArtistEntity).self ]
    }

    nonisolated var asIntentValue: any AppIntents._IntentValue {
        switch self {
        case .song(let value):  return value      // ← requires SongEntity: _IntentValue
        case .album(let value): return value      // ← requires AlbumEntity: _IntentValue
        case .artist(let value): return value     // ← requires ArtistEntity: _IntentValue
        }
    }
    …
}
```

The union’s `_IntentValueRepresentable` conformance **requires the entity types to be
`_IntentValue` at that point**, while each entity only gets `_IntentValue` **through
`AppEntity` → `AppValue`** (`public protocol AppValue : … _IntentValue …`, declared in the SDK).
With the union present, that chain resolves as “not conforming” inside the `@AppEntity`
`EntityProperty` peer of the same file — i.e. a circularity between the two macros’ generated
conformances. Remove the union and the same entities, wrappers and properties compile (v3: rc=0).

### Fix that breaks the cycle (additive, cannot regress v3)

Give each `@AppEntity` type a **direct** `_IntentValueRepresentable` witness, so nothing has to
derive `_IntentValue` through `AppValue` while the union is being checked:

```swift
extension AlbumEntity: AppIntents._IntentValueRepresentable {
    public static var allIntentValueTypes: [any AppIntents._IntentValue.Type] { [AlbumEntity.self] }
    public var asIntentValue: any AppIntents._IntentValue { self }
}
```

(and the same for `ArtistEntity`, `SongEntity`). Then both the union’s `asIntentValue` and the
`EntityProperty` wrappers (`Value.ValueType : _IntentValueRepresentable`) have a concrete witness,
independent of macro ordering.

### Acceptance criteria

* `Repro4.swift` (this exact file, kept in the campaign artifact `diag/round4/Repro4.swift`)
  typechecks with rc=0 **with** the `@UnionValue` enum present.
* VLC’s `AudioEntities.swift` compiles and `VLC-iOS-no-watch` links.
* Add this file to the OpenAppleMacros regression suite — it is a 90-second check.

### Bonus: `MediaIntents` interface (point 1 of the request)

`MediaIntents.framework` and `_MediaIntents_AppIntents.framework` exist in the simulator SDK, but
their `.swiftinterface` files declare **0** `macro AppEntity`, **0** `EntityProperty`, **0**
`_IntentValue`, and **0** `audio` schema symbols — the schema types come from `AppIntents`
itself. Full listing: `diag/round4/00-mediaintents.txt`.
