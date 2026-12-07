# SwiftPM unit tests cannot run: the Darwin SDK store has no XCTest frameworks for iPhoneSimulator

**Component:** x86sim `c9f3034c3` / `afeb2c074` + the encrypted Xcode 27.2 (27B52) SDK store (`xtool sdk install --slim`)
**Runner:** `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml`
**App:** Ice Cubes (`Dimillian/IceCubesApp@98098b9c…`), as a representative of any SwiftPM package with tests
**Run:** 47755051096

## Expected
`x86sim dev test --xctest Packages/Models` builds and runs the package's XCTest / Swift Testing suite on the booted phone.

## Actual
Every suite fails immediately with:

```
x86sim test: no XCTest frameworks for iPhoneSimulator: set up the Darwin SDK from an Xcode .xip on this
machine (x86sim dev setup sdk --xip Xcode.xip: Xcode from developer.apple.com, free Apple ID), or point
--platform / X86SIM_XCTEST_PLATFORMS at a copy of Xcode's Contents/Developer/Platforms
```

(`tests:Models` … `tests:Timeline`, 0–1 s each, exit=2.)

## Root cause
The campaign store is produced from an extracted, *slim* Xcode.app, so it contains
`Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/…` but **not**
`Developer/Platforms/iPhoneSimulator.platform/Developer/Library/Frameworks/XCTest.framework`
(or the other runner frameworks x86sim's test harness links against). The same store gap produced
`appintents-phrases.json` (#19) and the missing Apple simulator parts (#29), both since addressed —
this is the remaining piece.

## Reproduction
```bash
# inside campaign-14app-runner, phone already booted
x86sim dev test --xctest <package-dir>
# -> x86sim test: no XCTest frameworks for iPhoneSimulator
```

## Suggested fix
1. Keep `Developer/Platforms/*/Developer/Library/Frameworks` (and `usr/lib/swift/iphonesimulator`
   XCTest dylibs) when `xtool sdk install --slim` extracts the store, **or**
2. export `X86SIM_XCTEST_PLATFORMS` in `campaign-14app-runner.yml` pointing at a directory that does
   contain them, **or**
3. ship the XCTest frameworks as a small companion OCI artifact next to the SDK store (same pattern
   as the applesim fix in 057c9b5).

## Impact
No SwiftPM/XCTest/Swift-Testing suite can run for any app on the central runner, so `tests:*` is
always blocked. Build, install, launch and `ui-test-actions` are unaffected.
