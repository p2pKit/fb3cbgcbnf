# [xtool] Build-setting macro expansion is incomplete: entitlements are not expanded at all, and Info.plist expansion ignores custom settings

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P3 (affects app groups, keychain sharing and app-visible settings; simulator signing tolerates part of it)
**Blocking scope:** build/signing fidelity for apps with app groups, keychain sharing or custom Info.plist settings
**Status:** CONFIRMED capability gap (source-verified)

---

## Summary

`xtool` expands `$(…)` in `Info.plist` against a **hardcoded set of seven variables** and does
not expand `$(…)` in entitlements **at all**. Any project that defines its own build settings
(`GROUP_IDENTIFIER`, `BUNDLE_IDENTIFIER_PREFIX`, `KEYCHAIN_ACCESS_GROUP`) or uses Apple's
`$(AppIdentifierPrefix)`/`$(TeamIdentifierPrefix)` in entitlements ends up with the literal
`$()` text in the shipped `Info.plist`/entitlements. There is no manifest field to declare
custom build settings, only per-key literal overrides.

## Evidence (pinned revision)

1. `Sources/PackLib/BundleAssembler.swift:663-672` — the expansion scope is fixed:

   ```swift
   let vars: [String: String] = [
       "PRODUCT_NAME": request.product,
       "EXECUTABLE_NAME": request.executableName,
       "PRODUCT_BUNDLE_IDENTIFIER": request.bundleID,
       "DEVELOPMENT_LANGUAGE": "en",
       "MARKETING_VERSION": request.marketingVersion,
       "CURRENT_PROJECT_VERSION": request.buildVersion,
       "PRODUCT_BUNDLE_PACKAGE_TYPE": "APPL",
   ]
   ```

   `expandXcodeVariables` (`:723-740`) only substitutes keys present in this dictionary.

2. `Sources/PackLib/BundleAssembler.swift:746-773` — entitlements are parsed and merged with
   no expansion step whatsoever:

   ```swift
   var merged: [String: Any] = [:]
   if let entitlementsURL {
       let data = try Data(contentsOf: entitlementsURL)
       guard let parsed = PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { … }
       merged = parsed                        // literal $(…) survives
   }
   for (key, value) in effectiveGeneral { merged[key] = value.toPropertyListObject() }
   for (key, value) in effectiveSim     { merged[key] = value.toPropertyListObject() }
   ```

   `effectiveGeneral`/`effectiveSim` come from `entitlementsOverrides` /
   `simulatorEntitlementsOverrides` — per-key replacement, not expansion
   (`Sources/PackLib/PackSchema.swift:119-121`; applied at
   `Sources/XToolSupport/OriginalHostBuildOperation.swift:178-185,266-280`).

3. There is no `buildSettings` map in `PackSchema.OriginalHost`
   (`Sources/PackLib/PackSchema.swift:102-133`), so custom settings cannot be introduced at all.

What VLC for iOS declares:

```
Resources/iOS/Info.plist:        $(CURRENT_PROJECT_VERSION)  $(MARKETING_VERSION)
                                 $(PRODUCT_BUNDLE_IDENTIFIER) ×3
                                 $(GROUP_IDENTIFIER)        <- custom, not in the fixed set
                                 key MLKitGroupIdentifier
VLC-iOSDebug.entitlements:       $(AppIdentifierPrefix) ×2  $(CFBundleIdentifier) ×3
                                 $(GROUP_IDENTIFIER)  $(KEYCHAIN_ACCESS_GROUP)  $(TeamIdentifierPrefix)
Buildsystem/SharedConfig.xcconfig:
                                 BUNDLE_IDENTIFIER_PREFIX=com.example
                                 GROUP_IDENTIFIER=group.$(BUNDLE_IDENTIFIER_PREFIX).vlc-ios
                                 KEYCHAIN_ACCESS_GROUP=$(AppIdentifierPrefix)$(BUNDLE_IDENTIFIER_PREFIX).vlc-ios
```

Note the nesting: `GROUP_IDENTIFIER` itself expands `BUNDLE_IDENTIFIER_PREFIX`, so a
single-pass literal map is insufficient.

## Reproduction

```bash
# Any v2 manifest whose infoPath/entitlementsPath contain a custom macro:
grep -o '\$([A-Za-z_]*)' Resources/iOS/Info.plist | sort -u      # includes $(GROUP_IDENTIFIER)
# Build, then read the produced Info.plist and entitlements:
plutil -p <App>.app/Info.plist | grep MLKitGroupIdentifier       # literal "$(GROUP_IDENTIFIER)"
ldid/plutil -p <extracted entitlements>                          # literal "$(AppIdentifierPrefix)…"
```

## Proposed solution

1. Add `host.buildSettings: { KEY: value }` and expand it (with recursive expansion and cycle
   detection) into both `Info.plist` and entitlements.
2. Extend the built-in variable set with Apple's standard names where meaningful:
   `AppIdentifierPrefix`/`TeamIdentifierPrefix` (empty for simulator ad-hoc signing, or a
   manifest-configurable value), `CFBundleIdentifier`, `DEVELOPMENT_TEAM`, `PLATFORM_NAME`,
   `CONFIGURATION`, `SDK_NAME`.
3. Fail the build when a `$(` reference remains unresolved in a signed product, naming the
   variable and the plist key.
4. Record the final expanded `Info.plist` and entitlements in the build receipt.

## Acceptance criteria

* With
  `host.buildSettings: { BUNDLE_IDENTIFIER_PREFIX: com.example, GROUP_IDENTIFIER: "group.$(BUNDLE_IDENTIFIER_PREFIX).vlc-ios", KEYCHAIN_ACCESS_GROUP: "$(AppIdentifierPrefix)com.example.vlc-ios" }`,
  the built `Info.plist` contains `MLKitGroupIdentifier = group.com.example.vlc-ios` and the
  entitlements contain `group.com.example.vlc-ios` plus a keychain group with the configured
  prefix; no `$(` remains in either file.
* Simulator builds with `AppIdentifierPrefix` empty still sign ad-hoc successfully.
* An unresolved reference fails the build with the variable name and the offending key.
* The receipt embeds both expanded plists for audit.

## Duplicate check

No existing issue at filing time.
