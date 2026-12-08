## ✅ Verified fixed — `[CP] Copy Pods Resources` completes and the workspace builds

Run [47997516890](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47997516890)
(pin `main@78ee3b8`, `x86sim 0c490fe537` incl. PR #112/#113, `xtool 280c93a8c`).

### Result

```
** BUILD SUCCEEDED **
```

`xcodebuild_build_rc = 0` for the real project
`-workspace VLC.xcworkspace -scheme VLC-iOS-no-watch -configuration Debug -sdk iphonesimulator`.

Specifically:

* The exact failing invocation from the previous report now returns 0:

```
ibtool --reference-external-strings-file … --compile OUT.storyboardc IN.storyboard \
  --sdk …/iPhoneSimulator27.2.sdk --target-device ipad --target-device iphone
```

* `[CP] Copy Pods Resources` completes; the `--reference-external-strings-file` flag is accepted
  and the legacy `<webView>` in `Pods/ADAL/ADALiOS/ADALiOS/ADAL_iPad_Storyboard.storyboard` is
  normalised rather than rejected.
* No `ibtool: --compile needs OUT.nib and IN.xib`, no `unknown argument`, no `<webView>` error.
* Everything before it remained green: 984+ object compilations, 21 XIBs, all 86 pod targets,
  SwiftPM products, `AppIntentsMacros`, and the app link
  (`Ld …/VLC-iOS-no-watch.app/VLC-iOS-no-watch`).

The product is `VLC-iOS-no-watch.app` (the scheme's `PRODUCT_NAME`), which my build-side lookup
did not match on this run — a harness detail, fixed immediately and re-dispatched so that stage 13
(install → launch → playback → 2×) executes against the built bundle.

**#85 is resolved from this application’s side; closing.**
