## ROUND 6 RESULT: skipping `@EntityProperty` on entity-typed properties makes it compile — `rc=0`, zero warnings

Run [47981358649](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47981358649)
(diag-only; `diag/round6/`). All variants keep **both macros live** (`@UnionValue` + `@AppEntity`),
compiled with the Round-4 flags.

### Matrix

| Variant | rc | errors | `EntityProperty … _IntentValue` |
|---|---|---|---|
| **R6a_at_property** — `@Property` on all 5 stored vars | **0** | **0** | **0** |
| R6b_explicit_ep — `@AppIntents.EntityProperty` on the same 5 | 1 | 2 | 4 |
| **R6c_no_ep_on_entity_refs** — `{ didSet {} }` on the 3 entity-typed vars only | **0** | **0** | **0** |
| **R6d_no_ep_anywhere** — `{ didSet {} }` on all 5 | **0** | **0** | **0** |
| R6e_sendable_only — `@UnionValue` → `extension AudioItem: Sendable {}` | 1 | 3 | 4 |
| R6f_property_only_on_refs — `@Property` on the 3 entity-typed vars only | 1 | 1 | 2 |

### What each result means

* **R6c is the fix**: with `@AppEntity` and `@UnionValue` both live, simply **not injecting
  `@AppIntents.EntityProperty` on the three entity-typed stored properties**
  (`SongEntity.artists: [ArtistEntity]`, `SongEntity.album: AlbumEntity?`,
  `AlbumEntity.artists: [ArtistEntity]`) gives `rc=0` with **0 errors and 0 warnings**.
  The `@AppEntity` expansion itself is unchanged
  (`extension SongEntity: AppEntity {}` + `AssistantSchemaEntity`), so nothing else moves.
* **R6d** (skip everywhere) is equally `rc=0` — but R6c is the minimal, behaviour-preserving form.
* **R6e proves the coordinator’s `Sendable` hypothesis is not sufficient**: replacing
  `@UnionValue` with a plain `extension AudioItem: Sendable {}` still produces the two
  `EntityProperty … _IntentValue` errors. The union’s *conformance extension* is required for the
  cycle; `Sendable` alone is not enough.
* **R6b** (source-written `@AppIntents.EntityProperty`) still fails → the issue is not
  “macro-injected vs source-written”, it is specifically the **`EntityProperty` wrapper on a
  property whose type is another `@AppEntity`**.
* **R6a** also passes because `@Property` is in `kEntityExcludedAttrs`, so the macro injects
  nothing there either (same effect as R6c, larger surface).
* **R6f** (partial `@Property`) leaves one error — a reminder that the skip must be type-driven,
  not attribute-spot-driven (mixing source `@Property` on some refs and letting the macro inject on
  others is inconsistent).

### Exact fix for `OpenAppleMacros v1.5.0-x86sim.4`

In `AppEntityMacro.providingAttributesFor`, return `[]` (no `@EntityProperty`) when the property’s
type **is, or is a generic composition of, another `@AppEntity`/`AppEntity` type** — e.g. detect
`[T]`, `T?`, `T` where `T` is annotated with `@AppEntity`. Equivalent to R6c: skip wrappers on
entity-typed references, keep them on primitives (`String`, `Int`, `URL`, …).

That is precisely what VLC needs, and it is behaviour-preserving here: the application never reads
the projected values.

### VLC source scan (round 6b) — the wrapper is unused by the app

```
entity references: SongEntity (2 files), AlbumEntity (1), ArtistEntity (1), AudioItem (2), PlaylistOwner (1)
$artists / $album / $title / $name: none
@Property uses: AudioEntities.swift:82,85,90 (@Property(indexingKey: \.title/.artist/.album))
                RadioStationEntity.swift:24 (@Property(title:))
                VideoEntities.swift:27 (@Property(indexingKey: \.title))
```

So no VLC code touches `$artists`/`$album`; all its own `@Property` annotations are on **primitive**
properties. Skipping `EntityProperty` injection on entity-typed references cannot change VLC
behaviour.

### Verification plan

Ship the R6c-shaped change, then one VLC run (~17 min, `-jobs 2`) should link
`VLC for iOS.app` and execute stage 13 (install → launch → `Video`/media cell → playback controls →
RSS/CPU → 10 s recording → 2× fidelity). I’ll report the run ID and either the runtime evidence or
the next exact diagnostic.
