# [xtool] App Intents / App Shortcuts metadata is never generated (`Metadata.appintents` / `appintentsmetadataprocessor`)

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P3 (app still launches; Siri/Shortcuts/Spotlight actions silently unavailable)
**Blocking scope:** feature (App Intents, App Shortcuts, App Intents-based widgets)
**Status:** CONFIRMED capability gap (source-verified)

---

## Summary

Xcode runs `appintentsmetadataprocessor` over the target's Swift sources and emits
`Metadata.appintents` into the app bundle; iOS uses it to register App Intents and App
Shortcuts with the system. `xtool` has no such step: `AppShortcuts`/`AppIntent` types compile
into the binary, but the metadata directory is never produced, so the shortcuts never register.

## Evidence (pinned revision, 193 Swift files)

```text
$ grep -rniE "appintents|intentdefinition|metadata.appintents|shortcut" --include=*.swift Sources/ | wc -l
0
```

* No metadata processor invocation in the fixed v2 pipeline
  (`Sources/XToolSupport/OriginalHostBuildOperation.swift:60-130`: frameworks → compile →
  native resources → assemble → sign; no intents step).
* No `.intentdefinition` compiler (Xcode's `intentbuilderc`), no `AppShortcuts` handling.
* `Sources/PackLib/BundleAssembler.swift:645-720` builds the `Info.plist` from a fixed
  dictionary plus the host plist; no intent metadata keys or payload are written.

What VLC for iOS ships: 12 Swift files importing `AppIntents`
(`Sources/App/iOS/AppShortcuts.swift`, `PlayPauseIntent.swift`, `VideoIntents.swift`,
`PlayRadioStationIntent.swift`, `PlayMediaIntent.swift`, `VideoEntities.swift`,
`RadioStationEntity.swift`, `IntentContext.swift`, …), plus `AppIntentVocabulary.plist` in 51
localizations (`Resources/<lang>.lproj/AppIntentVocabulary.plist`).

## Reproduction

```bash
# After any successful xtool build of an AppIntents-using target:
find <App>.app -name "Metadata.appintents"            # => nothing
plutil -p <App>.app/Info.plist | grep -i NSUserActivityTypes   # => absent
# On device/simulator: the app's App Shortcuts never appear in Shortcuts.app / Siri
```

## Proposed solution

1. Add an intents metadata step after Swift compilation: invoke Apple's
   `appintentsmetadataprocessor` from the installed SDK/toolchain if present; otherwise
   implement the extraction (parse `@AppIntent`/`AppShortcutsProvider` declarations and emit
   the `Metadata.appintents/extract.actionsdata` + `Metadata.appintents/bundle.json` format).
2. Support `.intentdefinition` files via `intentbuilderc` for legacy SiriKit intents
   (VLC does not use them, but the gap is the same class).
3. Fail with an explicit "App Intents metadata unsupported" diagnostic when the target
   contains `AppShortcutsProvider` but no metadata can be produced — silent absence is the
   worst outcome.
4. Record in the receipt whether metadata was emitted.

## Acceptance criteria

* Building a probe target with `@AppIntent` + `AppShortcutsProvider` produces
  `Metadata.appintents/` in the `.app`, with `bundle.json` naming the app's bundle ID.
* On a booted `x86sim` device, the app's shortcut appears in the system Shortcuts listing (or
  the closest available observable: `Metadata.appintents` present and parseable).
* A target with App Intents but no producible metadata fails or warns explicitly, never silently.
* The build receipt states `appintents_metadata: emitted|unsupported`.

## Duplicate check

No existing issue at filing time.
