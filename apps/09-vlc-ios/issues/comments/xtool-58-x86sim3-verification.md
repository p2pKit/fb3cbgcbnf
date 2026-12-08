## `v1.5.0-x86sim.3` verification: `@UnionValue` fixed ✅ — exactly 2 `EntityProperty` errors remain

Run [47971854299](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47971854299)
(pin `xtool 488bc795` / OAM `v1.5.0-x86sim.3`, `x86sim 1cb644c6`, runner `main@3462441`;
~17 min, no OOM, artifacts uploaded).

### What is fixed

* `macro expansion @UnionValue` errors: **0** (was 4) — `AudioItem` and `PlaylistOwner` now get
  their `_IntentValue`/`_IntentValueRepresentable` witnesses.
* Everything earlier in the pipeline stays green: IB (21 XIBs, no leaked errors), asset catalogs,
  CocoaPods targets, SwiftPM products, framework embedding, keyword escaping, macro loading.

### The two surviving errors (exactly as predicted)

```
macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'AlbumEntity' conform to '_IntentValue'
  note: expanded code originates here → Sources/App/iOS/AudioEntities.swift:94:5
  note: in expansion of macro 'AppEntity' on property 'album'

macro expansion @AppEntity:1:2: error: generic class 'EntityProperty' requires that
  'ArtistEntity' conform to '_IntentValue'
  note: in expansion of macro 'AppEntity' on property 'artists'
```

Two properties trigger it, on two structs:

| Struct | Property | Type |
|---|---|---|
| `SongEntity` (`AudioEntities.swift:94`) | `album` | `AlbumEntity?` |
| `SongEntity` / `AlbumEntity` (`:93`, `:152`) | `artists` | `[ArtistEntity]` |

The compiler explains the chain itself:

```
AppIntents.Optional:2:11: note: requirement from conditional conformance of 'AlbumEntity?' to '_IntentValue'
AppIntents.Array:2:11:    note: requirement from conditional conformance of '[ArtistEntity]' to '_IntentValue'
```

### `AppIntents.swiftinterface` check (unchanged, still rules out the SDK)

| Declaration | Count |
|---|---|
| `protocol _IntentValue` | 2 |
| `protocol _IntentValueRepresentable` (inherits `_IntentValue`) | 1 |
| `macro AppEntity` | 1 |
| `class EntityProperty` | 1 |

### Diagnosis

`@AppEntity` still does not synthesise `_IntentValue` (or the inheriting
`_IntentValueRepresentable`) for the **entity type itself**, while `@UnionValue` now does for its
enums. Wrapping an entity in `EntityProperty` — or in `Array`/`Optional` of an entity — then fails
the conditional-conformance requirement.

Concretely, the `@AppEntity` expansion should emit, for each annotated entity:

```swift
extension AlbumEntity: AppIntents._IntentValueRepresentable {   // inherits _IntentValue
    public typealias ValueType = AlbumEntity
    public typealias UnwrappedType = AlbumEntity
}
```

before (or together with) the `@AppIntents.EntityProperty` members that constrain on it — the
same treatment `_UnionValueMacro` just received in this release.

### Acceptance criteria

* `SongEntity` with `album: AlbumEntity?` and `artists: [ArtistEntity]` compiles;
  `EntityProperty<AlbumEntity>` / `EntityProperty<ArtistEntity>` and their `Array`/`Optional`
  wrappers are legal.
* Fixture: an `@AppEntity` with (a) an optional entity property, (b) an array-of-entity
  property, (c) an entity property on a *second* entity (cross-reference).
* VLC's `AudioEntities.swift` compiles and `VLC-iOS-no-watch` links.

Artifacts: `campaign-09-vlc-ios-evidence` → `logs/12d-xcodebuild-build.log` (both expansions with
their origin notes), `logs/12c6-appintents-interface.log`.

This is now the **only** remaining build error for VLC for iOS.
