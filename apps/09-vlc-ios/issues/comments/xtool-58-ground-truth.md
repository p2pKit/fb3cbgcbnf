## Ground truth for `v1.5.0-x86sim.4`: the exact expansion, the exact protocol relationships, and a 3-shape repro matrix

### 1. The exact expansion the compiler reports (from the failing VLC build, run 47971854299)

```
macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'AlbumEntity' conform to '_IntentValue'
Sources/App/iOS/AudioEntities.swift:94:5: note: expanded code originates here
 76 | @AppEntity(schema: .audio.song)
    | `- note: in expansion of macro 'AppEntity' on property 'album' here
 77 | struct SongEntity: IndexedEntity {
 93 |     var artists: [ArtistEntity]
 94 |     var album: AlbumEntity?
    +--- macro expansion @AppEntity ------------------------------------
    |1 | @AppIntents.EntityProperty
    |  |  `- error: generic class 'EntityProperty' requires that 'AlbumEntity' conform to '_IntentValue'
```

and for the array case the compiler attributes the requirement itself:

```
AppIntents.Array:2:11: note: requirement from conditional conformance of '[ArtistEntity]' to '_IntentValue'
 2 | extension Array : _IntentValue, _SequenceIntentValue where Element : _IntentValue {
```

So the generated code is **only** `@AppIntents.EntityProperty` on the stored properties; no conformance is generated for the entity types.

### 2. The SDK declarations that matter (full, untruncated)

```swift
// AppIntents.swiftinterface:7883
public protocol AppValue : AppIntents::PersistentlyIdentifiable,
                           AppIntents::TypeDisplayRepresentable,
                           AppIntents::_IntentValue,
                           Swift::Sendable {}

// :6255
public protocol AppEntity : AppIntents::AppValue, AppIntents::DisplayRepresentable,
                            Swift::Identifiable
  where Self == Self.ValueType,
        Self.ID : AppIntents::EntityIdentifierConvertible,
        Self.ID : Swift::Sendable { … }

// :9271
nonisolated public protocol _IntentValueRepresentable : AppIntents::_IntentValue {
  static var allIntentValueTypes: [any AppIntents::_IntentValue.Type] { get }
  nonisolated var asIntentValue: any AppIntents::_IntentValue { get }
}

// EntityProperty constraint (two overloads, identical requirement)
extension AppIntents::EntityProperty where Value.ValueType : AppIntents::_IntentValueRepresentable { … }
```

`@AppEntity(schema:)` expansion in the VLC build emits **only**:

```swift
@available(iOS 27, *)
extension SongEntity: AppIntents.AppEntity {}

@available(iOS 27, *)
extension SongEntity: AppIntents.AssistantSchemaEntity {
    static let __appSchemaEntity = AppIntents.AppSchema(.audio.song)
}
```

i.e. `AppEntity` (→ `AppValue` → `_IntentValue`) but **never `_IntentValueRepresentable`**, which is the protocol `EntityProperty` actually constrains on. Since `_IntentValueRepresentable` *inherits* `_IntentValue` (not the other way round), an entity being `_IntentValue` does not satisfy `Value.ValueType : _IntentValueRepresentable`.

### 3. Repro matrix (why my earlier repros passed)

| Repro shape | Result |
|---|---|
| A. plain structs, implicit memberwise `init` | only availability errors, no `_IntentValue` failure |
| B. + `static var defaultQuery = …Query()` | same (macros expand, no `_IntentValue` failure) |
| C. + custom `init(title:)` / `init(name:)` (suppresses memberwise init, VLC shape) | **rc=0** — still no failure |

So the trigger is **not** the basic entity shape nor the missing memberwise init. Remaining differences in the real target versus all my repros: `SongEntity: IndexedEntity` with `@Property(indexingKey:)` on three stored properties, and the module context (`-import-objc-header` bridging PCH, `-enable-cross-import-overlays`, explicit modules, 485 sources).

### 4. Recommendation (safe, superset-compatible)

For every `@AppEntity` type, emit the conformance the wrapper requires instead of relying on
`AppValue` alone:

```swift
extension AlbumEntity: AppIntents._IntentValueRepresentable {
    public static var allIntentValueTypes: [any AppIntents._IntentValue.Type] { [AlbumEntity.self] }
    public var asIntentValue: any AppIntents._IntentValue { self }
}
```

This is additive (an entity is already `_IntentValue` via `AppValue`, so no conflict), and it makes
`EntityProperty<AlbumEntity>`, `EntityProperty<ArtistEntity>`, `Optional<AlbumEntity>` and
`Array<ArtistEntity>` all satisfy their conditional conformance requirements.

If it is cheap, also add `IndexedEntity` + `@Property(indexingKey:)` to the macro test fixture, since
that is the one structural difference between VLC (fails) and my repros (pass).

### 5. Verification

One VLC run (~17 min on the pinned runner, `-jobs 2`) settles it: I will report immediately with
either the linked `VLC for iOS.app` + stage-13 runtime evidence, or the next exact diagnostic.

Evidence: `campaign-09-vlc-ios-evidence` of runs 47971854299 (failing build, expansion trees),
47975477400 / 47976290210 / 47977048638 (interface dumps + the three repro variants,
`diag/01-interface-decls.txt`, `diag/03-repro-typecheck.log`).
