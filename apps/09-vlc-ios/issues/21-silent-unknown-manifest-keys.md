# `xtool.yml` v2 accepts unsupported keys silently (`prefixHeader`, `scriptPhases`): the build proceeds without the declared setting

**Component:** `xtool` (`4af76c8807293861beb9fe948b781477ec3d35bf`)
**Priority:** P2 — silent divergence between manifest and binary
**Status:** reproduced empirically (see run link) + source-verified
**Found by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`

## Summary

`PackSchema` v2 has no `prefixHeader` and no `scriptPhases` field, but a manifest that declares
them is decoded without complaint, the keys are dropped, and the build proceeds. The only way
to discover the setting was ignored is that the compilation behaves as if it were absent —
which for a prefix header means different macros/imports per translation unit, i.e. a build
that does not correspond to its declaration.

## Reproduction (real run)

Manifest committed to the campaign repo as
`apps/09-vlc-ios/probe` (probe B), run inside
[47732429486](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47732429486):

```yaml
version: 2
orgID: com.example
bundleID: com.example.vlckitprobeb
product: VLCKitProbeB
infoPath: Probe/Info.plist
host:
  moduleName: VLCKitProbeB
  executableName: VLCKitProbeB
  sources:
    - Probe/hello.m
  assetCatalogs:
    - Probe/Assets.xcassets
  deploymentTarget: "15.0"
  # Not part of the v2 schema:
  prefixHeader: Probe/Support/Probe-Prefix-Header.pch
  scriptPhases:
    - name: probe-marker
      script: "touch $SCRIPT_OUTPUT_FILE_0"
  linkedFrameworks: [UIKit, Foundation]
extensions:
  - product: ProbeShareExtension
    bundleID: com.example.vlckitprobeb.shareextension
    infoPath: Probe/Info.plist
```

`Probe/Support/Probe-Prefix-Header.pch` defines `PROBE_PREFIX_HEADER_APPLIED`, and
`Probe/hello.m` starts with:

```objc
#ifndef PROBE_PREFIX_HEADER_APPLIED
#error "prefix header was not applied to this translation unit"
#endif
```

Observed (`logs/07-probe-b.log` in artifact `campaign-09-vlc-ios-evidence`):

```
Compiling original host 'VLCKitProbeB' for arm64-apple-ios15.0-simulator...
Probe/hello.m:6:2: error: "prefix header was not applied to this translation unit"
```

No diagnostic about `prefixHeader` or `scriptPhases` appears anywhere in the log; the build
reached compilation as if the keys did not exist. (The compile only got this far after the
separate `-resource-dir` problem was worked around, so the `#error` is unambiguous evidence
about the prefix header, not about module maps.)

## Why it matters

VLC for iOS relies on `GCC_PREFIX_HEADER = Sources/Headers/VLC-iOS-Prefix-Header.pch` for
essentially every translation unit. A manifest author following the Xcode project would write
`prefixHeader: …`, get a green-ish build attempt, and only discover at link/run time (or never)
that the PCH was never applied. Silent acceptance of unknown keys turns a missing feature into
a miscompilation hazard.

## Proposed fix

1. Decode `PackSchema` strictly: an unknown key at any level is an error naming the key path
   (e.g. `host.prefixHeader: not a v2 key; did you mean host.bridgingHeader?`).
2. If strictness would break existing manifests, emit a prominent warning per ignored key and
   list them in the build receipt (`ignored_manifest_keys: [...]`).
3. Track real support separately: `host.prefixHeader` (pass `-include`/`-include-pch` to clang
   and swiftc) and ordered `host.scriptPhases`.

## Acceptance criteria

* A manifest with `host.prefixHeader` fails with a message that names the key (until support
  lands) — or applies the PCH; in neither case may the build silently ignore it.
* A manifest with `host.scriptPhases` behaves the same way (error naming the key, or executes).
* The build receipt lists every manifest key that was not honoured.
* The probe above, with strict decoding, fails fast with `host.prefixHeader` in the message
  rather than compiling and failing inside user code.

## Duplicate check

`gh issue list -R ios-linux/xtool --state all` immediately before filing: #15 Metal toolchain,
#16 workspace/xcodeproj builds, #17 KMP Swift Export, #18 extension debug dylib aliasing,
#19 AppIntents phrases, #20 ObjC pass header search. None covers manifest key validation; this
does not duplicate #20, which is about flags on a supported construct.

