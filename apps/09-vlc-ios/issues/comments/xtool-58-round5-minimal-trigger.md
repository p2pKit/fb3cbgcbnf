## Round 5 micro-bisect: the trigger is the *mere presence* of a `_IntentValueRepresentable` extension for the union in the same file — empty body included

Run [47979191166](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47979191166)
(diag-only; `diag/round5/`).

### Matrix (rc/errors — read the caveat below)

| Variant | rc | errors | `EntityProperty`/`_IntentValue` present? |
|---|---|---|---|
| T1 inline union extension (exact macro output) | 1 | 15 | **yes (6)** |
| T2a only `_IntentValueRepresentable` | 1 | 9 | **yes (6)** |
| T2b only `AppUnionValue` | 1 | 7 | **yes (6)** |
| **T2c both protocols, EMPTY body** | 1 | 7 | **yes (6)** |
| T2d both, no `Cases` | 1 | 13 | **yes (6)** |
| T4 two separate extensions | 1 | 12 | **yes (6)** |
| T3 manual combined `@AppEntity` extensions | 1 | 12 | **no (0)** |
| T3b T3 + manual `@AppIntents.EntityProperty` | 1 | 12 | **no (0)** |
| T5 manual entity extension without `@available` | 1 | 12 | **no (0)** |

**Caveat:** T1–T2d/T4 carry extra errors of their own (`AudioItem does not conform to AppUnionValue` /
`_IntentValueRepresentable` / missing `typeDisplayRepresentation`), because a hand-written
conformance cannot reproduce the protocol witnesses the macro also generates. T3/T3b/T5 carry
`'X' is only available in iOS 27 or newer` / `AppSchema is only available in iOS 18` because a
manual extension cannot attach `@available` the way the macro does. So the counts are not
comparable — **but the presence/absence of the two original errors is**:

* **The two `EntityProperty requires … _IntentValue` errors appear in every variant that keeps
  `@AppEntity` live *and* declares any conformance extension for `AudioItem`** — including T2c,
  whose extension body is literally empty:
  ```
  extension AudioItem: AppIntents._IntentValueRepresentable, AppIntents.AppUnionValue {}
  ```
* They **disappear** in every variant where `@AppEntity` is replaced by a manual extension
  (T3/T3b/T5), regardless of the union.

### Conclusion

The trigger is not the union’s *body* (`allIntentValueTypes`, `asIntentValue`, `Cases`, splitting
the extension, or ordering) — it is the **existence of a `_IntentValueRepresentable`
(equivalently `AppUnionValue`) conformance for the enum, in the same file, while `@AppEntity`
extensions are generated there**. That is a Swift conformance-lookup cycle between two
macro-generated extensions, and it is consistent with round 4's `v3_no_unionvalue` passing.

### What this rules out for x86sim.4

* Reordering/merging/splitting the union extension — no effect.
* Removing `Cases` / emptying the body — no effect.
* Marking the entity extension `nonisolated` / dropping `@available` — no effect (T5).
* Explicit `@AppIntents.EntityProperty` on properties — no effect (T3b).

### What remains worth trying (all testable in one more 90-second run, no rebuild)

1. **Union conformance emitted without `_IntentValueRepresentable`**, i.e. only
   `extension AudioItem: AppIntents.AppUnionValue { … }` plus an explicit
   `_IntentValue` conformance written *by hand* (T2b’s own conformance errors suggest the SDK may
   accept `AppUnionValue` alone when the enum also provides `typeDisplayRepresentation`).
2. **Union conformance in a separate `@attached(extension)` expansion that the compiler sees
   *after* the `AppEntity` extensions** (macro order within one `@attached(extension)` list).
3. **Have `_UnionValueMacro` reference the entities through `any AppIntents.AppValue`** in
   `asIntentValue` (`AppValue: _IntentValue`, so no direct `_IntentValue` lookup on a
   same-file extension is needed), e.g.
   `nonisolated var asIntentValue: any AppIntents._IntentValue { … return (v as any AppIntents.AppValue) }`.
   This is the most promising: it removes the conformance requirement that currently resolves
   before the entities’ generated extensions are considered.
4. If none work: gate the union’s `_IntentValueRepresentable` behind an explicit conformance the
   *application* writes, and have the macro emit only `AppUnionValue`.

Say the word and I will run 1–3 as a Round 6 matrix (same 4-minute diag job) rather than burning a
17-minute build cycle.
