## ✅ Verified fixed for VLC for iOS — asset catalogs compile, no crash, no diagnostics

Re-ran the build on the pin that carries this fix (`x86sim 92ccf0760 / 170f6313`,
`actool 70171ac75`, `xtool 9944ec859`):
[run 47927762301](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47927762301).

### Before (the reported defect)

```
Swift/ErrorType.swift:254: Fatal error: Error raised at top level:
PNG.PNG.LexingError.invalidSignature([56, 66, 80, 83, 0, 1, 0, 0])
```
`Resources/iOS/Images.xcassets/MovieController/MiniPlayer/playNextInQueue.imageset/playNextInQueue@2x.png`
is a Photoshop document (`8BPS`) with a `.png` name.

### After (this pin)

* No `PNG.LexingError`, no Swift fatal error, no crash.
* Both catalogue phases complete for the app target:

```
actool --print-asset-tag-combinations --output-format xml1 \
  …/Resources/iOS/VLC26-christmas.icon …/Resources/iOS/Images.xcassets \
  …/Resources/iOS/VLC26-dev-blue.icon …/Resources/iOS/VLC26.icon
/* com.apple.actool.compilation-results */      (both --compile invocations, thinned + normal)
```

* The share extension's catalog also compiles (`VLC-ShareExtension.appex`).
* No per-asset diagnostics were emitted for the PSD-named-PNG — i.e. the magic-byte sniffing /
  transcoding path handled it silently, exactly as intended. (For comparison, the SVG assets in
  the `.icon` bundles also rasterise without error now that `librsvg2-bin` is installed, so the
  sibling SVG issue does not surface here either.)
* The build advances past resources into **Swift compilation of the app target**, which is where
  it now stops — for a completely different reason, reported on #58
  (`@AppEntity`/`@UnionValue` expansion: `'init()' is unavailable`, missing `_IntentValue`
  conformances).

So `#74` is resolved from this application's point of view; the asset-catalog stage of
`VLC-iOS-no-watch` is green. Evidence: artifact `campaign-09-vlc-ios-evidence` of the run above,
`logs/12d-xcodebuild-build.log` (both `actool` invocations and the absence of any
`PNG.LexingError`), `meta/12d-xcodebuild-build.json` for timings.
