## Second unsupported construct: `displayP3` color space (VLC for iOS)

Same component (Swift Build stages the SDK's `ibtool`, which falls back to SweetPad's
implementation), different construct. VLC for iOS uses `displayP3` in Interface Builder files, and
the build stops there after the compile stage is complete.

### Exact invocation and error

```
.../iPhoneSimulator.platform/Developer/usr/bin/ibtool --errors --warnings --notices --module VLC \
  --output-partial-info-plist .../VLCFirstStepsBaseViewController-PartialInfo.plist \
  --auto-activate-custom-fonts --target-device iphone --target-device ipad \
  --minimum-deployment-target 15.0 --output-format human-readable-text \
  --compile .../VLC-iOS-no-watch.app/VLCFirstStepsBaseViewController.nib \
  .../Sources/Onboarding/VLCFirstStepsBaseViewController.xib

warning: ibtool: <placeholder> has unsupported subelement(s) ['connections'] (... object #0);
         compiled with sweetpad's ibtool instead (loads in UIKit, not byte-identical to Apple's ibtool)
error: the color space displayP3 isn't one SweetPad's ibtool compiles yet
```

Run: [47742725195](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47742725195),
artifact `campaign-09-vlc-ios-evidence` → `logs/12d-xcodebuild-build.log`.

Command that reproduces it (after `pod install`):

```bash
x86sim tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
  -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO build
```

### Scope in this application

`displayP3` appears in 6 Interface Builder files (33 XIBs total in the project):

```
Sources/Onboarding/VLCFirstStepsBaseViewController.xib      <- fails first
Sources/Donation/VLCDonationNagScreenViewController.xib
Sources/Media Library/VLCEmptyLibraryView.xib
Sources/Media Library/MediaCategoryCells/MovieCollectionViewCell.xib
Resources/iOS/Launch Screen.storyboard
Resources/tvOS/Launch Screen.storyboard
```

Example attribute that triggers it (XIB):

```xml
<color key="backgroundColor" red="..." green="..." blue="..." alpha="1"
       colorSpace="displayP3" customColorSpace="displayP3"/>
```

### Why it blocks rather than degrades

`ibtool --compile` exits non-zero, so `xcodebuild` marks the target failed and no `.app` is
produced — the app cannot be installed for Phases C–E. This is not cosmetic: P3 colors are
common in modern designs, and the same failure will hit any app whose XIB/storyboard declares a
P3 color space.

### Suggested implementation

Extend SweetPad ibtool's color parsing to accept the color spaces Apple's ibtool accepts:

* `colorSpace="displayP3"` / `customColorSpace="displayP3"` → emit a
  `UIDisplayP3ColorSpaceName`-equivalent archive value (or convert to sRGB with a warning if the
  archive format cannot express P3 yet — compile-with-warning beats hard failure),
* `sRGB`, `calibratedWhite`, `genericGamma22GrayColorSpace`, `extendedSRGB` for completeness,
* keep the hard error only for genuinely unknown spaces, and include the file + key path.

### Acceptance criteria

* The `.xib` above compiles (`rc=0`) and produces `VLCFirstStepsBaseViewController.nib`.
* All 33 VLC XIBs and both launch storyboards compile in one `xcodebuild … build`.
* A P3 color set in a test XIB round-trips: the compiled nib loads in the simulator and
  `UIColor`'s `getRed:green:blue:alpha:` returns the authored components within tolerance (or the
  documented sRGB conversion, if P3 cannot be represented).
* Unknown color spaces still fail, naming file and attribute.
