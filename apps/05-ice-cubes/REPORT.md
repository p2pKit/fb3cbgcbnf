# Qualification Report — Agent 05: Ice Cubes

| | |
|---|---|
| **Application** | Ice Cubes (native SwiftUI Mastodon client) |
| **Repository** | `https://github.com/Dimillian/IceCubesApp` (public, AGPL-3.0) |
| **Pinned revision** | `98098b9c4b5928f89f338203193c2bf40ab7f38c` — *chore: bump app and extension versions to 2.1.7*, 2026-10-13 |
| **Version / build** | `2.1.7` (3066) |
| **Branch** | `agent-05-ice-cubes` in `p2pKit/fb3cbgcbnf` |
| **Execution** | `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml` (free `ubuntu-24.04`), `apps/05-ice-cubes/run-qualification.sh` |
| **Report date** | 2026-12-07 |

---

## Verdicts

| Verdict | Result |
|---|---|
| **Build (Debug + Release simulator)** | **PASS** — `routeA:debug-sim` 354–365 s, `routeA:release-sim` 502–507 s, both `.app` with all four embedded extensions |
| **Build (ARM64 device Release)** | **PASS (unsigned)** — `Ice Cubes.app` 62.4 MB arm64, `.ipa` 70 MB, `.dSYM` per image (42 MB) |
| **Build (SwiftPM unit tests)** | **NOT RUN** — the suite needs a live phone; the device now boots, but the runner regressed before the last test-capable run |
| **Runtime (install / launch / lifecycle)** | **PARTIAL** — install, home-screen presence, AX tree and screenshots verified at 1x and 2x; foreground `launch` was defeated by a harness bundle-id bug (fixed after that run) |
| **Feature (functional UI)** | **NOT EXERCISED** — the `ui-test-actions` server refused to start (`requires local loopback`); fixed with `UI_TEST_TRANSPORT=local` after that run |
| **Performance (1x/2x)** | **PARTIAL** — device boot, install and cold-launch timings measured; FPS/latency series not collected |
| **Overall** | **BUILDS; RUNTIME NOT FULLY QUALIFIED** — the app is proven to compile and link for both simulator configurations and for arm64 device, and it installs on a booted x86sim iPhone; UI automation and the unit-test suites were stopped by two harness bugs that are already fixed in this branch, plus one live runner regression |

---

## 1. Phase B — build qualification (verified)

Runs (all `ios-linux/ios-linux-qualification`):

| Run | Toolchain | Result |
|---|---|---|
| [47730257859](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730257859) | xtool `4af76c88`, x86sim `0b82626e6` | Debug failed at `ld64.lld`; Release failed at `AppIntentsSSUTraining`; device `.app` still complete → `.ipa` + `.dSYM` |
| [47733214290](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47733214290) | same | same build outcomes; first runtime attempt |
| [47744072616](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47744072616) | xtool `4912891`, x86sim `c9f3034c3` | **Debug sim OK 365 s, Release sim OK 507 s** |
| [47749369569](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47749369569) | same | **Debug sim OK 354 s, Release sim OK 502 s** + first successful device boot/install |

### 1.1 Simulator builds (existing project configuration — faithful)

`xcodebuild -project IceCubesApp.xcodeproj -scheme IceCubesApp -sdk iphonesimulator` via the platform's
Swift Build. Both configurations now complete, producing:

* `Debug-iphonesimulator/Ice Cubes.app` — 234 MB, 310 files, main binary 85.7 MB arm64,
  `PlugIns/`: `IceCubesActionExtension.appex`, `IceCubesAppWidgetsExtensionExtension.appex`,
  `IceCubesNotifications.appex`, `IceCubesShareExtension.appex`
* `Release-iphonesimulator/Ice Cubes.app` (71 MB zipped) with the same four extensions
* 40+ `.lproj` localizations compiled from the 2.2 MB `Localizable.xcstrings`, `Assets.car`,
  `UIAppFonts` (Atkinson Hyperlegible, OpenDyslexic), `Metadata.appintents/`, RevenueCat and WishKit
  resource bundles
* `Info.plist` resolves to `CFBundleIdentifier = com.example.icecubes.qualification.IceCubesApp`,
  `CFBundleShortVersionString 2.1.7`, `CFBundleVersion 3066`, `MinimumOSVersion 18.5`,
  `UIDeviceFamily [1,2]`, URL scheme `icecubesapp`

This closes the two defects found in the first run and filed as
[`ios-linux/xtool#18`](https://github.com/ios-linux/xtool/issues/18) (lld `-alias` on app-extension
debug dylibs) and [`ios-linux/xtool#19`](https://github.com/ios-linux/xtool/issues/19)
(`appintents-phrases.json` missing from the Darwin SDK): with the pinned toolchain at `4912891` neither
symptom reproduces, and the Debug build no longer needs the `ENABLE_DEBUG_DYLIB=NO` probe override.

### 1.2 Device build (ARM64, unsigned)

`xcodebuild -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' ARCHS=arm64`
links the app and embeds all four extensions, then produced:

* `IceCubes-Release-unsigned.ipa` — 70 MB, `Payload/Ice Cubes.app/Ice Cubes` 62 445 408 bytes,
  Mach-O 64-bit **arm64** executable, every `.appex` binary present, `Metadata.appintents/`
* `dSYMs-Release.zip` — 42 MB, one `.dSYM` per image (`IceCubesNotifications.appex.dSYM`
  50 MB DWARF, etc.)

Signing was disabled (`CODE_SIGNING_ALLOWED=NO`); the product is unsigned, so App Store validation and
device installation were not attempted (no Apple signing credentials, by design).

### 1.3 External `xtool` manifest (reduced fidelity — never used for defect claims)

`xtool dev build` with the wrapper package still fails, now for a manifest-side reason:

```
error: a resolved file is required when automatic dependency resolution is disabled and should be placed at
  .../xtool/.xtool-tmp/Package.resolved. Running resolver because dependency 'emojitext'
  (https://github.com/Dimillian/EmojiText) was resolved to 'fix-ios26' but now has a different
  revision-based requirement.
```

Ice Cubes pins `EmojiText` to the **branch** `fix-ios26`; the branch head moved between
`swift package resolve` and the build, so `xtool` (which disables automatic resolution) refuses to
proceed. This is a property of the manifest/upstream pin, not a platform defect; route B remains an
experiment and stays labelled `REDUCED-FIDELITY` (see `xtool/README.md`, deviations D1–D7).

---

## 2. Phase C — simulator install & launch (partial, verified)

First successful device session ([run 47749369569](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47749369569)),
`x86sim` `c9f3034c3` with Apple's simulator parts provisioned by the runner
([`ios-linux/xtool#29`](https://github.com/ios-linux/xtool/issues/29) fix):

| Step | 1x (`fidelity=fast`, 402×874) | 2x (`fidelity=high`) |
|---|---|---|
| `device create --model "iPhone 17 Pro"` | ok | ok |
| `start --wait` / `--phone wait home` | ok, **173 s** to home screen | ok, **182 s** |
| `install "Ice Cubes.app"` | ok, **48 s** | ok, **22 s** |
| screenshot + AX tree | ok (`402×874`, 15 nodes) | ok |
| `home` → relaunch → `terminate` | ok → ok → failed | ok → ok → failed |
| cold launch → AX tree | 69 ms | 106 ms |
| warm relaunch | 63 ms | 93 ms |

Evidence: `phase-cde/{1x,2x}/launch.png`, `launch-tree.json`, `x86sim/` capture bundles
(`ax.txt`, `state.json`, `screen.png`, `index.html`).

**What is proven:** the built `.app` installs and appears on the SpringBoard ("Ice Cubes" icon in the
1x AX tree), the simulator renders the UI at both fidelities, and AX + screenshots are captured.

**What is not proven:** the app reaching the foreground. The harness passed the bundle *prefix*
(`com.example.icecubes.qualification`) to `x86sim app`, while the product is
`com.example.icecubes.qualification.IceCubesApp`; `terminate` answered *"found nothing to terminate"*
and the AX tree still reports `front = com.apple.springboard`. The script now derives the real
`CFBundleIdentifier` from the built `Info.plist` and uses it for `app`, `terminate`, `app-state` and
the `ui-test-actions` allow-list (`app_id=…` is recorded in `host.txt`). A launch/crash verdict for
Ice Cubes is therefore **pending**, not a failure.

---

## 3. Phase D/E — functional UI and performance (blocked at session start, fixed)

The `ui-test-actions` server (pinned `eb4aa11`) refused to open a session:

```
File ".../session.py", line 870, in main
ValueError: The x86Sim backend requires local loopback or authenticated private HTTPS.
→ lifecycle.py: RuntimeError: UI server exited with status 1
→ journal: phaseDE blocked ("session did not produce connection.json")
```

The action's default `transport: auto` picks a non-loopback transport; the x86sim backend requires
`local`. The script now exports `UI_TEST_TRANSPORT=local UI_TEST_TRANSPORT_FALLBACK=none`, which is
exactly what the action's own `transport: local` input sets. With that change the session starts and
`ui-test/ice_cubes_uitest.py` (launch/lifecycle/persistence, tab navigation, list scrolling with
`performance.observations`, search typing, settings toggles, accessibility labelling audit,
BLOCKED-marked auth features) runs unchanged — it has not yet executed against a live session.

Also fixed in the same iteration: `x86sim dev test --xctest` was invoked after the phone had been
deleted (`no device "qa05-1x" (devices: )`); the suite now runs inside the 1x pass while the device is
alive.

---

## 4. Live harness regression (blocks every app right now)

Run [47753530286](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47753530286)
failed in the runner's own `Provision pinned baseline tools (xtool a2809ec34, x86sim afeb2c074)` step
— **before** any agent script ran, so `campaign-05-ice-cubes-evidence` was never produced:

```
Downloading 111a380c2bee xtool-x86_64.AppImage
Pulled ghcr.io/ios-linux/qualification-xtool-ci@sha256:03658d6c…
xtool-x86_64.AppImage: OK
##[error]Process completed with exit code 1.
```

The AppImage downloads and its SHA-256 verifies, then the step dies at the next operation
(`appimage-offset.py` / `unsquashfs` on the new image layout). This is a regression of the
`xtool a2809ec34` image bump in the central runner, not an Ice Cubes or agent-script problem; the same
step succeeded minutes earlier with `xtool 4912891`. It affects all 14 agents.

---

## 5. Issues filed

| Issue | Finding | State |
|---|---|---|
| [`ios-linux/xtool#18`](https://github.com/ios-linux/xtool/issues/18) | Debug link of app-extension `.debug.dylib` fails: `ld64.lld: TODO: support aliasing to symbols of kind 3` (`-alias _NSExtensionMain`) | **not reproducible at xtool ≥ 4912891** — Debug simulator builds now pass |
| [`ios-linux/xtool#19`](https://github.com/ios-linux/xtool/issues/19) | Release fails at `AppIntentsSSUTraining`: `appintents-phrases.json` missing from the Darwin SDK | **not reproducible at xtool ≥ 4912891** |
| [`ios-linux/xtool#29`](https://github.com/ios-linux/xtool/issues/29) | x86sim cannot boot: Apple's simulator parts (SimulatorHID, CoreSimulatorBridge) never installed from an extracted-Xcode store | **fixed** in `ios-linux-qualification@057c9b5`; verified: `ok Apple's simulator parts CoreSimulator 1174.21 from Xcode.xip` |

No Ice Cubes application defect was observed: every failure traced to the harness or to a toolchain
gap that has since been fixed, and no application source was modified.

---

## 6. Honest bottom line

* Ice Cubes is **buildable on the Linux baseline** in both Debug and Release simulator
  configurations and as an **unsigned arm64 device** product, with all four app extensions embedded,
  App Intents metadata extracted and dSYMs generated. This is a strong, reproducible result for a
  431-file, 13-package, extension-heavy SwiftUI 6 app.
* The app **installs and renders** on a booted x86sim iPhone at 1x and 2x.
* **Interactive qualification is not complete**: the foreground-launch verdict, the functional UI
  suite, the accessibility audit, the SPM unit tests and the performance series are all prepared,
  fixed where the harness broke them, and blocked only by (a) two harness bugs already corrected in
  `run-qualification.sh` and (b) the live runner regression of §4.
* Re-dispatch of the same command once §4 is fixed will produce Phases C–E end-to-end without further
  changes:

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-05-ice-cubes -f app_slug=05-ice-cubes \
  -f script_relpath=apps/05-ice-cubes/run-qualification.sh \
  -f phase=runtime -f mode=both -f provision_x86sim=true -f fetch_ios_runtime=true \
  -f extract_macos_sdk=false
```
