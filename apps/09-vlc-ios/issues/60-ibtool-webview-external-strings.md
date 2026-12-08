# `ibtool` (CocoaPods resource phase): `<webView>` unsupported and `--reference-external-strings-file` rejected — blocks the ALAD/ADAL pod’s storyboards

**Component:** pinned Linux `ibtool` (SweetPad fallback) via Swift Build, `x86sim 1cb644c6`-era pin + `xtool 280c93a8c`
**Priority:** P2 — blocks the last step of an otherwise fully compiling app
**Status:** reproduced; two distinct gaps in the same build phase
**Found by:** Agent 09 — VLC for iOS (`videolan/vlc-ios@7d44018e`), ADAL pod

## Summary

After `OpenAppleMacros v1.5.0-x86sim.4` cleared the last Swift macro error, the VLC workspace
compiles **984 translation units, 21 XIBs and 8 link steps**, and then fails in the CocoaPods
resource phase with two `ibtool` gaps:

```
Pods/ADAL/ADALiOS/ADALiOS/ADAL_iPad_Storyboard.storyboard:
  error: <webView> isn't a view SweetPad's ibtool compiles yet

error: ibtool: unknown argument '--reference-external-strings-file'
```

Failing task:

```
PhaseScriptExecution [CP] Copy Pods Resources
  (in target 'VLC-iOS-no-watch' from project 'VLC')
```

## Reproduction

```bash
x86sim dev setup swiftbuild && x86sim dev setup cocoapods
cd vlc-ios && pod install
x86sim tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
  -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  -jobs 2 SWIFT_ENABLE_EXPLICIT_MODULES=YES ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO build
```

Run [47986148089](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47986148089),
artifact `campaign-09-vlc-ios-evidence` → `logs/12d-xcodebuild-build.log`.

### Gap 1 — `<webView>` in a pod storyboard

`Pods/ADAL/ADALiOS/ADALiOS/ADAL_iPad_Storyboard.storyboard` (Microsoft ADAL login UI) contains a
legacy `UIWebView` element. Apple's ibtool compiles it; SweetPad's does not. The pod is not used on
the simulator path (it is a cloud-login SDK) but its resources are still copied by
`[CP] Copy Pods Resources`.

### Gap 2 — `--reference-external-strings-file`

The CocoaPods-generated `Pods-…-resources.sh` invokes:

```
ibtool … Pods/ADAL/ADALiOS/ADALiOS/ADAL_iPad_Storyboard.storyboard \
  --sdk …/iPhoneSimulator27.2.sdk --target-device ipad --target-device iphone
```

and Apple's ibtool accepts `--reference-external-strings-file`; the pinned one rejects it outright
(`unknown argument`), which aborts the script phase before any output is produced.

## Why it blocks

`[CP] Copy Pods Resources` is a mandatory build phase of the app target; a non-zero exit prevents
the target's final bundle assembly, so no installable `.app` is produced even though every source
file and the app's own resources compiled.

## Suggested fixes

1. **Accept and implement/ignore `--reference-external-strings-file`** (Apple: pass a `.strings`
   table used for external string references; ignoring it with a warning is acceptable for
   compilation purposes — the nib still loads).
2. **Map `<webView>`** to an archived view object (a `UIWebView` subclass instance) or, if the
   archive format cannot express it, emit the storyboard with the element replaced by a plain
   `UIView` **and a warning naming the object id** — never fail the phase for an element the app
   does not execute in the qualified scenario.
3. Treat unknown *arguments* as a hard error (as now) but list the accepted set, so callers can
   adapt; treat unknown *elements* as warnings by default with `--strict` to restore failure.

## Acceptance criteria

* The `ADAL_iPad_Storyboard.storyboard` compile step returns 0 and produces a `.storyboardc`.
* `--reference-external-strings-file <path>` is accepted (documented as ignored if not
  implemented) and does not abort the phase.
* `[CP] Copy Pods Resources` completes for a pod set containing ADAL/OneDrive/Dropbox bundles.
* VLC for iOS then links `VLC for iOS.app` (the last known build blocker disappears).

## Duplicate check

`gh issue list -R ios-linux/xtool --state all` before filing: #30/#42/#48/#51/#54/#56 cover other
unimplemented storyboard/XIB constructs; none covers `<webView>` or
`--reference-external-strings-file`, and none is about the CocoaPods resource phase.
