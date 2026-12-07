# [xtool] Nested bundle embedding: app extensions unsupported in the external-manifest path; WatchKit and ExtensionKit embedding absent everywhere

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P2 (share/widget extensions are extremely common; VLC ships three)
**Blocking scope:** build + launch (missing nested bundles break install/launch validation)
**Status:** CONFIRMED capability gap (source-verified; falsifiable probe in the Phase B run)

---

## Summary

`schema.extensions` exists, but it is consumed **only** by the SwiftPM planning path, where an
extension must be a *product of the SwiftPM graph*. The `xtool.yml` v2 (original-host) builder
never reads it, so declaring an extension there does nothing. WatchKit app embedding and
ExtensionKit embedding are not implemented anywhere in the tree.

## Evidence (pinned revision)

1. `Sources/PackLib/Planner.swift:92-114` — extensions are resolved as SwiftPM products:

   ```swift
   if let extensions = schema.extensions, !extensions.isEmpty {
       extensionProducts = try await withThrowingTaskGroup(...) { ... 
           try await product(from: graph, matching: ext.product, type: .appExtension, ...
   ```

   i.e. `ext.product` must name a product in the package graph; a bare `xtool.yml` extension
   entry has no graph to resolve against.

2. `Sources/PackLib/Planner.swift:330-340` — the only `.appex` destination in the tree is the
   SwiftPM plan's `PlugIns/<Product>.appex`.

3. `Sources/XToolSupport/OriginalHostBuildOperation.swift` and `Sources/PackLib/BundleAssembler.swift`
   contain **zero** references to `extensions`, `appex` or `PlugIns` — the v2 path assembles
   the app bundle, its frameworks, resources and entitlements, and stops there.

4. Repo-wide, WatchKit/ExtensionKit embedding does not exist
   (`grep -rniE "extensionkit|watchkit|Embed Watch" --include=*.swift Sources/` → 0 hits).

5. `Sources/PackLib/PackSchema.swift:294-302` — the `Extension` struct has only `product`,
   `bundleID`, `infoPath`, `resources`, `entitlementsPath`: no sources, no nested-extension
   list, no `NSExtensionPointIdentifier` handling.

What VLC for iOS ships: `VLC-ShareExtension`, `MediaLibraryWidgetExtension` (WidgetKit),
`TopShelf` (tvOS), plus the `VLC-watchOS` app embedded by `Embed Watch Content`, and
`Embed ExtensionKit Extensions` on the visionOS target.

## Reproduction / falsifiable probe

`probe B` in the Phase B run declares one extension in an `xtool.yml` v2 manifest and asserts
on the artifact: `find <app> -name '*.appex' | wc -l` and the presence of `PlugIns/`. Expected:
0 and absent, while the build still succeeds — silent ignore.

## Proposed solution

1. Model extensions properly for the v2 path:
   `extensions: [{ name, product, bundleID, infoPath, entitlementsPath, sources[], resources[], frameworks[] }]`,
   compiled as their own host build and written to `PlugIns/<Name>.appex`.
2. Enforce nested-bundle rules that Xcode enforces: `.appex` bundle ID prefixed by the app's,
   `CFBundleVersion`/`CFBundleShortVersionString` matching the app, `NSExtension`
   dictionary present, ad-hoc signing of each nested bundle, `PlugIns` vs `Watch` layout.
3. WatchKit: support `Watch/<App>.app` embedding (or reject with an explicit unsupported error).
4. ExtensionKit: support `Extensions/<Name>.appex` (visionOS/macOS-Catalyst style) or reject
   explicitly.
5. Never silently ignore a declared extension: error if it cannot be produced.

## Acceptance criteria

* A v2 manifest with one extension yields `<App>.app/PlugIns/<Ext>.appex`, whose `Info.plist`
  bundle ID is `<app bundle id>.shareextension` and whose binary is a valid arm64 simulator
  Mach-O, signed with the same ad-hoc identity as the app.
* `x86sim install` of the app succeeds and the share sheet lists the extension (or, at minimum,
  the bundle passes `nested bundle ID` validation).
* WatchKit and ExtensionKit embedding either work or fail with an error naming the unsupported
  nested-bundle kind; no silent drop in either case.
* The build receipt lists every nested bundle with its bundle ID and signing state.

## Duplicate check

No existing issue at filing time.
