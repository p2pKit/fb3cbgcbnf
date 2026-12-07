# x86sim cannot boot any device with the campaign's SDK store: Apple's simulator parts (SimulatorHID, CoreSimulatorBridge) are never installed

**Component:** `x86sim` (`0b82626e615b3f3547b6d52e8d2c9a41e78e8391`) + the encrypted Xcode 27.2 (27B52) store
**Runner:** `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml` (ubuntu-24.04, free runner)
**Application:** Ice Cubes (`Dimillian/IceCubesApp@98098b9c4b5928f89f338203193c2bf40ab7f38c`) — Phase C–E blocked
**Runs:** [47733214290](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47733214290) (and 47730257859)

## Expected
`x86sim-ci.sh prepare` → `boot 1` gives a booted iPhone; the app installs and launches.

## Actual
`prepare` aborts after downloading and unpacking iOS 27.2 (24B8117) 8.3 GB correctly:

```
::group::setup check
ok    Processor / kernel / Memory / Disk space / Darling
warn  Graphics (Vulkan)   no Vulkan driver        (CPU drawing, expected on this runner)
fail  Apple's simulator parts  Apple's simulator parts (SimulatorHID, CoreSimulatorBridge)
      are not set up: x86sim dev setup sdk --xip <Xcode.xip> (or x86sim account download-xcode)
setup needed: true
::endgroup::
::group::runtime 24B8117 from Apple (about 8 GB)
  ... 100% 7936M ...
  • Extracted AEA to .../runtimes/ios-27.2-24B8117-arm64/decrypted/runtime
::group::pre-translated image
x86sim-aot: nothing to pre-translate yet
        <-- prepare exits non-zero here, no base device is saved
```

Consequently every later step has no device (`x86sim ... devices:` is empty):
- `x86sim <dev> install` → fails
- `x86sim dev test --xctest Packages/Models` → `say which device (--phone NAME; devices: )`

## Root cause
`tools/launcher/core/src/dev/setup/mod.rs` installs the simulator parts **only** when a `.xip` is passed:

```rust
//    (run_installer)
if let Some(x) = xip.filter(|_| rc == 0) {
    say("== xcode: Apple's simulator parts, xcresulttool for the phones");
    crate::xctest::xcrt::setup(x, say)   // SimulatorHID.framework, CoreSimulatorBridge, xcresulttool
}
```

`tools/launcher/core/src/dev/setup/sdk.rs::source_app()` does support an **extracted** `Xcode.app`
(`~/xcode-apple-sdk-src/Xcode.app`) for building the Darwin SDK, but the xcrt/simulator-parts step
has no equivalent app-based path. The campaign store is an extracted, *slim* `Xcode.app`
(`Developer/Platforms/.../SDKs` only) delivered by `shared/setup/receive-xcode-registry.sh`, so no
`.xip` exists and the parts are never installed. `campaign-14app-runner.yml` therefore cannot boot
a simulator for **any** of the 14 apps.

## Reproduction
```bash
# inside campaign-14app-runner (xtool 4af76c88 + Xcode 27.2 store + x86sim 0b82626e6)
export X86SIM_DATA=$WORK_DIR/x86sim/data X86SIM_CACHE=$WORK_DIR/x86sim/cache
bash .deps/x86sim/ci/x86sim-ci.sh prepare     # -> "fail Apple's simulator parts ... not set up"
bash .deps/x86sim/ci/x86sim-ci.sh boot 1      # -> no device
```

## Suggested fix (pick one)
1. **Preferred:** have the campaign runner fetch a full `Xcode.xip` and run
   `x86sim dev setup sdk --xip <Xcode.xip>` (this also brings `SiriSSUKitModel` /
   `appintents-phrases.json`, which fixes #19 at the same time), **or**
2. add an app-based path: `xcrt::setup_from_app(&Path)` used when the store is an extracted
   `Xcode.app` (the needed pieces live under
   `Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/Library/…`), **or**
3. ship `SimulatorHID.framework` + `CoreSimulatorBridge` + `xcresulttool` as a small companion
   OCI artifact next to the SDK store and have the runner install them into the x86sim dev dir.

## Impact
Phase C (install/launch), Phase D (`ui-test-actions` suite) and Phase E (1x/2x performance) cannot
run for any app; `x86sim dev test --xctest` (SwiftPM unit tests) cannot run either. Build phases are
unaffected.
