## Verification on the pinned fix (`x86sim c598f9007`): partly effective — two constructs still hard-fail, one looks like a message-matcher mismatch

Re-ran the full VLC workspace build on the current pin
(`xtool d3a10c399`, `x86sim c598f9007`, run
[47785909863](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47785909863)).

### What the fix did (good news)

The SweetPad fallback is clearly active and normalizing most files. In this build:

| Metric | Value |
|---|---|
| `CompileXIB` invocations | 13 |
| compiled via SweetPad fallback **with warning** | **9** |
| hard errors | **2** |

Examples of the fallback working:

```
warning: ibtool: unsupported element <collectionViewCell> (VLCLabelCell.xib object #2);
         compiled with sweetpad's ibtool instead (loads in UIKit, not byte-identical to Apple's ibtool)
warning: ibtool: <placeholder> has unsupported subelement(s) ['connections']
         (VLCPlaybackInfoSubtitlesFetcherViewController.xib object #0); compiled with sweetpad's ibtool instead
```

### What still fails

```
Sources/Onboarding/VLCFirstStepsBaseViewController.xib: error:
  the color space displayP3 isn't one SweetPad's ibtool compiles yet

Sources/Network/Login/VLCNetworkLoginViewController.xib: error:
  <userGuides> in <view> 1 isn't something SweetPad's ibtool compiles yet
```

Both are `error:` (not warning), so `xcodebuild` fails the target and no `.app` is produced.

### Likely cause of the P3 case: the wrapper matches different wording

The fix description says the retry wrapper normalizes
`the color space <CS> isn't one SweetPad's ibtool encodes yet`. The binary in this pinned build
emits **`compiles yet`**, not `encodes yet`:

```
error: the color space displayP3 isn't one SweetPad's ibtool compiles yet
                      ^^^^^^^                                       ^^^^^^^^
```

A literal-string match on "encodes yet" would therefore never trigger for this SDK's SweetPad
build, while the warning-path matching (used by the 9 successful files) obviously does work.

### Second construct: `<userGuides>`

`VLCNetworkLoginViewController.xib` carries a `<userGuides>` element inside `<view>`, which
SweetPad's ibtool does not model at all. This is not a color space and needs its own handling
(strip/ignore the element with a warning, as Xcode does for unknown future elements).

### Reproduction

```bash
x86sim dev setup swiftbuild && x86sim dev setup cocoapods
cd vlc-ios && pod install
x86sim tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
  -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO build
```

Evidence: artifact `campaign-09-vlc-ios-evidence` of the run above →
`logs/12d-xcodebuild-build.log` (13 `CompileXIB`, 9 SweetPad warnings, 2 errors),
`logs/01-toolchain.log` (x86sim identity), `meta/12d-xcodebuild-build.json`
(wall 198 s / CPU 433 s / 1 926 MB RSS for this stage).

### Acceptance criteria

* `VLCFirstStepsBaseViewController.xib` compiles — verify the retry matches the **actual**
  messages (`compiles yet` *and* `encodes yet`) or, better, keys on the error class rather than
  prose.
* `VLCNetworkLoginViewController.xib` compiles with at most a warning that `<userGuides>` was
  ignored.
* All 13 XIBs of this scheme compile with `rc=0`, producing `.nib` files, and the app links.
* A regression fixture covering both cases (P3 color + `<userGuides>`) is added to the
  `x86sim` ibtool test set.
