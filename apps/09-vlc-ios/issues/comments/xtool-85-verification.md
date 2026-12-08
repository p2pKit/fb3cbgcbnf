## Verification on `x86sim a426d4fe99`: both original errors are gone, but the normalizer's re-invocation drops `--compile OUT.nib IN.xib`

Run [47991352499](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47991352499)
(pin `main@8c49bcf`, `x86sim a426d4fe99`, `xtool 280c93a8c`).

### Good news — the app itself builds

The **application executable links** and the app's own Interface Builder output lands in the bundle:

```
Ld …/VLC-iOS-no-watch.app/VLC-iOS-no-watch normal (in target 'VLC-iOS-no-watch' from project 'VLC')

…/VLC-iOS-no-watch.app/VLCFirstStepsBaseViewController.nib
…/VLC-iOS-no-watch.app/VLCNetworkLoginViewController.nib
…/VLC-iOS-no-watch.app/VLCEmptyLibraryView.nib
…/VLC-iOS-no-watch.app/MovieCollectionViewCell.nib
```

(The only linker note is a benign `ld64.lld: warning: directory not found for option
-L/usr/share/swift/usr/lib/swift/iphonesimulator`.)

### `#85` item 1 — fixed ✅

`error: ibtool: unknown argument '--reference-external-strings-file'` is **gone**; CocoaPods'
`[CP] Copy Pods Resources` now gets past argument parsing.

### `#85` item 2 — no longer "unsupported", but the rewrite loses the compile pair

`error: <webView> isn't a view SweetPad's ibtool compiles yet` is also gone, replaced by:

```
PhaseScriptExecution [CP] Copy Pods Resources (in target 'VLC-iOS-no-watch' from project 'VLC')
  …/Script-7DA5159F2EF82B63000C9995.sh
  Pods/ADAL/ADALiOS/ADALiOS/ADAL_iPad_Storyboard.storyboard
    --sdk …/iPhoneSimulator27.2.sdk --target-device ipad --target-device iphone
error: ibtool: --compile needs OUT.nib and IN.xib
```

So after the normalizer rewrites the document (or strips the unknown flag), the invocation it
issues no longer contains the `--compile <output.nib> <input.xib>` pair that the original
CocoaPods command had — `ibtool` therefore rejects it. The failing phase is the **last** step of
the target; every source, XIB, asset and link step before it succeeds.

### Suggested fix

When the wrapper rewrites arguments/document for a recovered invocation, **preserve the positional
compile pair verbatim**:

* keep `--compile <OUT.nib>` and the trailing `<IN.xib>` (or `--compile <OUT.nib> <IN.xib>` in one
  argument group) exactly as received;
* when substituting a normalized temp document, replace only the *input path*, never drop the
  output path;
* add a unit test that runs the recovered path with
  `--reference-external-strings-file <strings> --compile out.nib in.xib --sdk … --target-device ipad`
  and asserts the child invocation contains both `--compile` operands.

### Acceptance criteria

* The exact failing command above returns 0 and produces `ADAL_iPad_Storyboard.storyboardc`.
* `[CP] Copy Pods Resources` completes for VLC's pod set (ADAL, OneDrive, Dropbox, Box, Google).
* VLC then links `VLC for iOS.app` **and** the pipeline proceeds to install/launch (stage 13 is
  armed and runs automatically on the same job).

Everything else is green on this pin: 984+ object compilations, 21 XIBs, asset catalogs, all 86
pods, SwiftPM products, `AppIntentsMacros`, and the app link. This is the final build step.
