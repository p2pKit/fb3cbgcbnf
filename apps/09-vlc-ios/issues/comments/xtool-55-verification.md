## Verification on the native fix (`x86sim 506cdeb8a`): the build still fails, and it is not using the patched `actool`

Re-ran the VLC build on the pin that contains this fix
(`xtool 138ac0b76` / `x86sim 506cdeb8a`, run
[47832372503](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47832372503)).

### Result: identical error

```
error: …/Resources/iOS/VLC26.icon/icon.json: unsupported Icon Composer fill "automatic"
```

The default build fails at the same `CompileAssetCatalogVariant` task; the icon-off fallback
then proceeds to Swift compilation (see #58).

### Why: `xcodebuild` does not invoke the provisioned `actool`

The tool path recorded in the build log is **SweetPad's extracted copy**, not the campaign's
`$ACTOOL_BIN` and not the SDK shim:

```
…/DerivedData/Build/Intermediates.noindex/SweetPad/Tools/3431e045868cd24b/actool
```

```
$ echo "$ACTOOL_BIN"      # provisioned from x86sim/tools/dev/actool (patched by this PR)
…/baseline-tools/bin/actool
```

So the `CatalogMerge.swift` normalization never runs for this build: SweetPad materialises its
own tool directory (`SweetPad/Tools/<hash>/`) inside DerivedData and calls that binary for
`CompileAssetCatalogVariant`. This is the same class of mismatch as the earlier `ibtool`
findings — the fix has to be in whichever binary the build actually executes.

### Suggested fixes (in order of preference)

1. Make SweetPad use the toolchain's tools rather than extracting its own: honour
   `$ACTOOL_BIN`/`TOOLCHAIN_DIR`/`ACToolPath`, or copy the **patched** `tools/dev/actool` into
   `SweetPad/Tools/<hash>/`.
2. Invalidate the `SweetPad/Tools/<hash>` cache when the toolchain changes (the hash appears to
   be content-addressed, so a patched tool should change it — but the directory name was stable
   across two runs with different x86sim builds, suggesting it hashes something else, e.g. the
   invocation or the SDK path).
3. Add a CI assertion that the `actool` executed by a trivial build is the patched one
   (compare `sha256sum` with `$ACTOOL_BIN`), so this cannot silently regress again.

### Verification requested from this side

* A build log line (or receipt field) showing the actool path **and** its digest.
* The three VLC icon bundles compiling with `rc=0` **without** any `ICON`-related build-setting
  override.

Until then my qualified build keeps using the documented fallback
(`ASSETCATALOG_COMPILER_APPICON_NAME=` + `EXCLUDED_SOURCE_FILE_NAMES=…icon`), recorded as
`build_variant=icon-off`, purely so the rest of the pipeline can be exercised.
