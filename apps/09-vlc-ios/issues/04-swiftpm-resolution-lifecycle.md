# [xtool] SwiftPM dependency resolution lifecycle: `show-dependencies` runs before any resolve, and the builder build disables resolution

**Component:** `xtool` (pinned `4af76c8807293861beb9fe948b781477ec3d35bf`)
**Discovered by:** Agent 09 — VLC for iOS, `videolan/vlc-ios@7d44018ecc91962a4a46e0cdc0703bfe518b7ce5`
**Priority:** P2 (first-run/CI friction for every SwiftPM app with dependencies)
**Blocking scope:** build
**Status:** CONFIRMED capability gap (source-verified; reproduced)

---

## Summary

`xtool` never runs `swift package resolve`. It plans from `swift package show-dependencies`
(which fails on an unresolved checkout) and then builds a generated builder package with
`--disable-automatic-resolution`. On a fresh clone — the normal CI case — the user gets a
SwiftPM error far from xtool's own diagnostics, and there is no supported xtool-side way to
fetch the dependency graph first.

## Evidence (pinned revision)

1. `Sources/PackLib/Planner.swift:221-237` — planning begins with the dependency dump:

   ```swift
   _ = try await _dumpAction(
       arguments: ["-q", "show-dependencies", "--format", "json", "-o", tempFileURL.path],
       path: buildSettings.packagePath
   )
   ```

   `show-dependencies` requires resolved dependencies; nothing resolves them first.

2. `Sources/PackLib/Packer.swift:64-77` — the builder package build explicitly disables it:

   ```swift
   "--scratch-path", ".build",
   "--disable-automatic-resolution",
   ```

   with a comment explaining that resolution could overwrite the root package's dependency set.

3. Repo-wide, `swift package resolve` / `resolve-dependencies` is never invoked
   (`grep -rn '"resolve"' --include=*.swift Sources/` → 0 hits).

4. `Sources/PackLib/Planner.swift:239-248` — every dependency is described via
   `swift package describe --type json` at its checkout path, so unresolved checkouts fail
   here too.

## Reproduction

```bash
cd <fresh clone of a package with a remote dependency>
xtool dev build --triple arm64-apple-ios-simulator -c debug
# => SwiftPM error: dependencies are not resolved / no such file in .build/checkouts
swift package resolve
xtool dev build --triple arm64-apple-ios-simulator -c debug   # proceeds
```

The Phase B run records both outcomes (`probe C`, steps `08-spm-noresolve` /
`08-spm-resolve` / `08-spm-build`).

## Proposed solution

1. Run `swift package resolve` (or `resolve-dependencies`) automatically when
   `Package.resolved` is missing/outdated relative to `Package.swift`, or when
   `show-dependencies` fails with an unresolved-dependencies error.
2. Surface the SwiftPM failure verbatim with a hint (`xtool dev build --resolve` to opt in,
   for air-gapped builds).
3. Prefer resolving into the project's own `.build` so the root package's dependency set is
   preserved (the reason `--disable-automatic-resolution` exists), instead of skipping
   resolution entirely.

## Acceptance criteria

* On a fresh clone with a remote dependency, a single `xtool dev build` succeeds without a
  manual `swift package resolve` (network available), and the log shows the resolution step.
* With `Package.resolved` present and complete, no network access is attempted (verifiable
  with a network namespace or `--offline` flag).
* An unresolvable dependency exits non-zero with the package identity and requirement echoed.
* The generated builder package still does not rewrite the root `Package.resolved`
  (regression guard for the documented reason above).

## Duplicate check

No existing issue at filing time. Distinct from the binary-target embedding issue: this is
about *when* resolution happens, that one about *what is embedded*.
