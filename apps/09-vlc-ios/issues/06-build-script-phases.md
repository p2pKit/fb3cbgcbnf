# [xtool] Build script phases (`PBXShellScriptBuildPhase`) are not modelled, so generated sources and resources cannot be produced

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P3 (usually a small number of phases are functionally required; the rest are lint/verification)
**Blocking scope:** build (when a phase generates inputs) / feature (when it rewrites resources)
**Status:** CONFIRMED capability gap (source-verified; falsifiable probe in the Phase B run)

---

## Summary

There is no way to declare an Xcode script phase: no ordered pre/post-compile hooks with
inputs/outputs and environment, and no failure propagation. The only script-like surface is
`FrameworkConfig.preLinkTasks`, which runs inside the Gradle framework producer and cannot
emulate an app target's phases.

## Evidence (pinned revision)

1. `Sources/PackLib/PackSchema.swift:228,247,265` — `preLinkTasks` exists only on
   `FrameworkConfig` (the KMP/Gradle producer), consumed at
   `Sources/KMPBuildSupport/GradleFrameworkProducer.swift:203-217`.
2. Repo-wide there is no `PBXShellScriptBuildPhase` equivalent: no phase model, no `script`
   input/output list, no ordering relative to compile/link/copy phases
   (`grep -rniE "shellscript|scriptphase|buildphase" --include=*.swift Sources/` → no phase type).
3. `Sources/PackLib/OriginalHostBuildOperation.swift:60-130` — the v2 build order is fixed:
   produce frameworks → compile ObjC/Swift → compile native resources → assemble bundle →
   sign. There is no insertion point for a project-defined script.

What VLC for iOS declares (13 `PBXShellScriptBuildPhase` objects):

| Phase | Function | Needed for a faithful build? |
|---|---|---|
| `Generate Localized Strings` ×3 (`python3 Buildsystem/tools/update_strings.py Resources/en.lproj/Localizable.strings`) | regenerates base strings before resource copy | yes, otherwise localized strings may be stale |
| `Run SwiftLint Script` ×3 | lint gate | no (skippable) |
| `[CP] Check Pods Manifest.lock` ×3 | fails when `Podfile.lock` ≠ `Manifest.lock` | yes with CocoaPods |
| `[CP] Copy Pods Resources` ×2 | copies pod resource bundles | yes with CocoaPods |
| `Embed Watch Content`, `Embed Foundation Extensions`, `Embed ExtensionKit Extensions` | nested bundle embedding | yes (see the embedding issue) |

## Reproduction / falsifiable probe

`probe B` in the Phase B run declares:

```yaml
host:
  scriptPhases:
    - name: probe-marker
      script: "touch $SCRIPT_OUTPUT_FILE_0"
```

and checks for any trace of the phase (marker file / log line). Expected result: the key is
ignored (build proceeds, no marker), because no phase model exists.

## Proposed solution

1. Add `host.scriptPhases: [{ name, script, inputs[], outputs[], env{}, runBefore: [compile|link|resources|assemble], shell? }]`
   executed in declaration order within the fixed pipeline, with `SCRIPT_INPUT_FILE_n`,
   `SCRIPT_OUTPUT_FILE_n`, `SRCROOT`, `BUILT_PRODUCTS_DIR`, `TARGET_BUILD_DIR`,
   `UNLOCALIZED_RESOURCES_FOLDER_PATH`, `CONFIGURATION`, `PLATFORM_NAME` and `ARCHS` exported,
   matching Xcode's contract.
2. Honour **input/output dependency tracking** (skip when outputs are newer than inputs) so
   incremental builds behave like Xcode's.
3. Propagate non-zero exit codes as build failures, with stdout/stderr captured into the
   receipt.
4. Provide `scriptPhases[].optional: true` for lint-only phases.

## Acceptance criteria

* `probe B`'s marker phase runs exactly once per build, its output file is listed in the
  receipt, and a second build with unchanged inputs skips it (dependency tracking).
* A phase exiting 1 fails the build with that exit code and its stderr in the log.
* `$SRCROOT`, `$BUILT_PRODUCTS_DIR`, `$CONFIGURATION`, `$PLATFORM_NAME`, `$ARCHS` are set to
  Xcode-equivalent values (verified by echoing them into an evidence file).
* VLC for iOS's `Generate Localized Strings` runs before the strings/resource copy and its
  `update_strings.py` output is what lands in the bundle.

## Duplicate check

No existing issue at filing time.
