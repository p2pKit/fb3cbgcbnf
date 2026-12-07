# REPORT — WireGuard for Apple Platforms (`WireGuard/wireguard-apple`)

**Agent 11** · independent, strictly read-only qualification
**Application revision:** `2fec12a6e1f6e3460b6ee483aa00ad29cddadab1` (`master`, 2023-02-15, MIT)
**Campaign repo:** `p2pKit/fb3cbgcbnf`, branch `agent-11-wireguard-apple`
**Execution:** `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml`, free `ubuntu-24.04` runners only

---

## 1. Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build (xtool, Phase B)** | **PASS — with 4 documented fidelity deviations** | Debug + Release simulator `.app`, ARM64 iPhoneOS Release `.ipa` and `.dSYM` all produced from the pinned commit; static manifest audit 8/8; unit-test substitutes pass. |
| **Runtime (x86sim, Phases C–E)** | **FAIL — application-level, reproduced faithfully** | The app installs and is launched, then dies in **`UIKitCore` `_UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption` (`brk #0`, EXC_BREAKPOINT/SIGTRAP, 1.6–2.1 s)**. This is Apple's iOS 27 SDK rule (TN3187), not an `x86sim` failure: any iOS 27 device running an app built with the iOS 27 SDK behaves the same. |
| **Feature (dynamic)** | **BLOCKED by the launch trap** | No screen of the app is ever shown, so none of the 30 UI/lifecycle assertions can pass; they fail as *consequences* of the trap (`front = com.apple.springboard`). |
| **Feature (static)** | **PASS** | 63/63 compile inputs, entitlements/plists/strings verified, feature inventory complete. |
| **Overall** | **Builds and installs on Linux; does not run on iOS 27.2 when built with the 27.2 SDK** | One blocking incompatibility, fully diagnosed (see §5 F1), plus two non-blocking app defects (F2, F3). |

No defect was filed against the application (it is read-only) and no platform defect was invented
for the launch trap, which is an Apple SDK mandate rather than a toolchain fault.

---

## 2. Environment actually used (pin drift is material)

`BASELINE.md` pins `xtool 4af76c88` / `x86sim 0b82626e6`. During this session the campaign runner
was rebuilt **three times**; each run records the pin it used in the job step name:

| Run | xtool | x86sim | Outcome |
|---|---|---|---|
| [47726207103](https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726207103) (early, repo-local) | 4af76c88 | 0b82626e6 | blocked: no repository secrets (before the central runner existed) |
| [47731291796](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47731291796) | 4af76c88 | 0b82626e6 | build failed: C/ObjC pass could not build the SDK modules |
| [47734872446](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47734872446) | 4af76c88 | 0b82626e6 | **first full build PASS** (Debug/Release/.ipa/.dSYM) |
| [47746233939](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47746233939) | 9ce1fa468 | 69199475a | build PASS; runtime booted; app traps |
| [47759215140](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47759215140) | eeb1eba1b | 595fa3a5f | build PASS; runtime booted; app traps; legacy-SDK variant ineffective |

Everything below refers to the final run unless stated. The rebuilds are the reason the workaround
for the C-compile module failure moved from a PATH-level `clang` shim (needed on `4af76c88`, see
`ios-linux/xtool#26`) into declarative `xtool.yml` keys (`headerSearchPaths`, `extraObjCFlags`),
which `9ce1fa468` added.

Platform: Xcode 27.2 / 27B52 slim SDK, iOS 27.2 simulator runtime `24B8117`, Swift 6.4.3,
LLVM/Clang 20, Go 1.26.11 (hosted tool cache), no GPU (llvmpipe).

---

## 3. Build qualification (Phase B)

Everything is built from a pristine checkout; the only file added to the app tree is the external
`xtool.yml` (`git status` verified in-run).

### 3.1 Static manifest audit — 8/8

```
PASS manifest sources exist: 63 inputs, 0 missing
PASS manifest == WireGuardiOS Sources phase: pbxproj=63 manifest=63
PASS bridging header includes resolve: 6 -I dirs; repo headers unresolved=none
PASS plists parse: 4 files
PASS UI assertion strings exist upstream: 14 strings checked
PASS app entitlements declare packet-tunnel-provider
PASS app entitlements declare an app group
PASS extension Info.plist declares packet-tunnel point
```

### 3.2 wireguard-go c-archive cross-compile (Go/CGO on Linux)

The application's `PBXLegacyTarget` + macOS-shaped `Makefile` (needs `xcrun`, `lipo`, macOS
`sed -i ''`) is replaced by `scripts/build-go-bridge.sh`, which does exactly what the Makefile does:

| Item | Result |
|---|---|
| `GOOS=ios GOARCH=arm64`, simulator + device | ✅ **3 659 844 bytes** Mach-O arm64 archive, both triples |
| Go toolchain | go1.26.11 (runner), `GOTOOLCHAIN=local`, private `GOPATH`/`GOMODCACHE` |
| C compiler | clang 20, `-target arm64-apple-ios15.0[-simulator] -isysroot <SDK>` |
| App's runtime patch (`goruntime-boottime-over-monotonic.diff`, `mach_absolute_time` → `mach_continuous_time`) | ✅ applied to a private GOROOT copy: `Hunk #1 succeeded at 620 with fuzz 2`, `…arm64.s at 144`, `…amd64.s at 89` |
| `wireguard-go-version.h` | ✅ `#define WIREGUARD_GO_VERSION "1e2c3e5a"` (matches `go.mod`) |
| Time | 19–36 s (simulator), 1–3 s (device, module cache warm) |

**Architectural note that matters for the bundle:** at this commit the *application* target links
**no** Go code — `project.pbxproj` puts `WireGuardAdapter.swift` and `libwg-go.a` in
`WireGuardNetworkExtensioniOS` only. The app uses just the compile-time `WIREGUARD_GO_VERSION`
string for its Settings row. The manifest therefore declares no `-lwg-go`; the c-archive is built
because it is the extension's prerequisite and a platform capability in its own right.

### 3.3 Products

| Product | Size | Time | Notes |
|---|---|---|---|
| `WireGuard.app` (Debug, simulator arm64) | 2.9 MB | 57–91 s | ad-hoc signed, entitlements applied |
| `WireGuard.app` (Release, simulator arm64) | 2.4 MB | 17–32 s | `Assets.car`, `Base.lproj`, 15 app icons, `_CodeSignature` |
| `WireGuard.ipa` (Release, **arm64 iphoneos**) | 2.2 MB | 64–106 s | unsigned; `Payload/WireGuard.app/`, **no `PlugIns/`** (see §7) |
| `WireGuard.app.dSYM` | — | — | Release symbols, kept per target |

Bundle identity (`bundle-info.json`): `CFBundleIdentifier = com.wireguard.qualification.ios`,
`CFBundleExecutable = WireGuard`, `1.0.16 (27)`, `MinimumOSVersion = 15.0`, `UIDeviceFamily = [1,2]`,
`CFBundleSupportedPlatforms = [iPhoneSimulator]`, app group `group.com.wireguard.qualification.ios`.
IPA binary: `magic=0xfeedfacf cputype=0x100000c` → **arm64**.

### 3.4 SwiftPM evaluation (negative, app-side)

`swift package dump-package` fails on the application's own manifest:

```
Package.swift:9:17: error: 'v12' is unavailable   (requires PackageDescription 5.5)
Package.swift:10:15: error: 'v15' is unavailable  (requires PackageDescription 5.5)
```

`Package.swift` declares `swift-tools-version:5.3` but uses `.macOS(.v12)`/`.iOS(.v15)`. This is an
**application defect**, reproducible with any SwiftPM (macOS included); it is not a cross-compile
limitation. The `swift build --swift-sdk darwin --triple arm64-apple-ios-simulator` step therefore
cannot run (recorded FAIL, cause above).

### 3.5 Unit tests

The repository declares **no XCTest/XCUITest targets** (verified: 0 occurrences of
`com.apple.product-type.bundle.unit-test` and `.ui-testing` in `project.pbxproj`). Its only test
artifact, `Sources/Shared/Logging/test_ringlogger.c`, **does not compile** at the pinned commit
(calls `view_lines_from_cursor()` with 3 arguments; the header declares 4). A harness probe
(`scripts/ringlogger_probe.c`, written against the pinned header) builds and passes:

```
PASS: ring buffer readable across processes (2 lines)   # write → fork → read back
```

---

## 4. Runtime qualification (Phases C–E)

### 4.1 Device bring-up (x86sim)

| Step | Result |
|---|---|
| `x86sim check` | ✅ Apple's simulator parts present (CoreSimulator 1174.21 from Xcode.xip), Darling runs unprivileged, no GPU → llvmpipe |
| `x86sim runtime fetch 24B8117` | ✅ 8.3 GB, 264–747 s |
| `x86sim device create --model "iPhone 17 Pro"` | ✅ 0 s |
| `x86sim start --wait 180` + `wait home 840` | ✅ home screen in 168–294 s |
| `x86sim install WireGuard-release.app` | ✅ |
| `x86sim launch com.wireguard.qualification.ios` | ✅ starts, then **SIGTRAP after 1.59–2.13 s** |
| `app-state` | `running: false`, `last_exit: SIGTRAP` |

### 4.2 The launch trap, diagnosed

`x86sim launch --console` + `x86sim debug … --batch -o continue -o "thread backtrace all"` (with the
simulator Release dSYM):

```
Process stopped
* thread #1, stop reason = EXC_BREAKPOINT (code=1, subcode=0xd4200000)
    frame #0: 0x00000001c47c6c48 UIKitCore`___UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption_block_invoke + 712
UIKitCore`___UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption_block_invoke:
-> 0x1c47c6c48 <+712>: brk    #0
```

Apple's rule, quoted from *Transitioning to the UIKit scene-based life cycle*:

> "Adopting the scene-based life cycle is required. Beginning in iOS 27 … apps built with the latest
> SDK must adopt the scene-based life cycle or they fail to launch."

The app (2023) creates its window in `AppDelegate.willFinishLaunchingWithOptions` and has **no
`UIApplicationSceneManifest`** and no `application(_:configurationForConnecting:options:)`. Built
with the iOS 27.2 SDK, UIKit asserts at launch — on this simulator exactly as it would on a device.
**`x86sim` reproduced the on-device behaviour faithfully**, including the trap symbol.

### 4.3 Attempt to separate "app vs platform" (legacy SDK-version variant)

To exercise the app's own logic, the same sources were linked a second time with the recorded SDK
version lowered (what the app's original toolchain would have produced):

| Attempt | Flag set | Result |
|---|---|---|
| 1 | `-sdk_version 18.0` | link succeeded but ignored: `LC_BUILD_VERSION sdk` stayed `27.2.0` → same trap |
| 2 | `-platform_version ios-simulator 15.0 18.0` | ignored by the driver/linker: `sdk=27.2.0` → same trap |

Verified by parsing `LC_BUILD_VERSION` of both binaries in-run (`build/lc-build-version.txt`). No
supported way exists here to emit a pre-27 SDK stamp with the pinned SDK; rewriting the Mach-O's
load command by hand would be binary patching and was rejected as out of policy.

### 4.4 UI / lifecycle suite (30 steps) and performance

The suite runs (both fidelities) but every assertion fails for the same reason:

```
launch: app is the frontmost app (not SpringBoard)   FAIL  front='com.apple.springboard'
launch: app process still running                    FAIL  running=False
list: simulator mock tunnels present (>=5)           FAIL  labels = home-screen icons
toggle: status switch found on 'demo' row            FAIL  no switch element
```

The recorded `perf-{1x,2x}.json` numbers are therefore **device-harness timings, not app launch
times** (measured cold launch ≈ 2.6–2.9 s is SpringBoard time; snapshot 41–253 ms; a 17 s
`tap roundtrip` is the CLI's fixed settle on a screen that never changes). They are kept as
evidence of the harness, and are explicitly *not* reported as application performance.

---

## 5. Findings

### F1 — BLOCKING: no UIScene adoption ⇒ cannot launch when built with the iOS 27 SDK
*Evidence:* symbolicated LLDB frame (§4.2), Apple TN3187, SIGTRAP 1.6–2.1 s, `UIApplicationSceneManifest`
absent from `Info.plist`. *Category:* **application** incompatibility with iOS 27 (not a platform bug).
*Would also affect:* real devices; any 27-SDK build. *Fix (app-side only, not implemented):* adopt the
scene lifecycle (manifest + `SceneDelegate` or `configurationForConnecting`).

### F2 — `Package.swift` is invalid for its declared tools version
`swift-tools-version:5.3` + `.macOS(.v12)`/`.iOS(.v15)` (5.5 APIs) ⇒ SwiftPM refuses the manifest.
Application defect; independent of Linux.

### F3 — the repository's only test harness is stale
`test_ringlogger.c` calls `view_lines_from_cursor()` with 3 args (header: 4) ⇒ does not compile.
Application defect. The ring buffer itself works (harness probe).

### F4 — (informational) the app target contains no VPN backend
`WireGuardAdapter.swift` + `libwg-go.a` belong to `WireGuardNetworkExtensioniOS` only.
Consequences for qualification: the produced `.app` is *correctly* free of Go symbols, and the
actual tunnel data path cannot be exercised from this bundle even in principle.

---

## 6. Platform issues filed / confirmed (all reproducible, sanitized)

| Where | Issue | Status |
|---|---|---|
| `p2pKit/fb3cbgcbnf` | **#2** — `x86sim ibtool` rejects valid Xcode storyboards: landscape/`ipad9_7` `<device>`, `<tableView style="plain">`, `separatorStyle="none"` | open, with verbatim errors + workaround |
| `p2pKit/fb3cbgcbnf` | **#3** — `x86sim aot update` exits 1 with contradictory output ("0/0 chunks" vs "411/411 need rebuilding"), breaking `ci/x86sim-ci.sh prepare` | open, 4 runs / 3 pins, with workaround |
| `ios-linux/xtool` | **#26** — v2 host Obj-C pass could not build the SDK modules (`found_incompatible_headers__check_search_paths`) — **confirmed** with an independent WireGuard repro, root cause (missing `-resource-dir`) and the one-line fix; **fixed in the rebuilt pin** (`9ce1fa468` passes `-resource-dir`) | commented (no new duplicate) |

Not filed: the UIScene trap (Apple mandate, app-side), the SwiftPM manifest and the stale C test
(application defects, reported here only), and the inability to override the recorded SDK version
(a driver/linker behaviour with no clean API; documented in §4.3).

---

## 7. Fidelity ledger — what this external build does and does not reproduce

| Aspect | Real Xcode build | This qualification | Why |
|---|---|---|---|
| Sources compiled | 63 (app target) | **63/63 identical** (audit-enforced) | — |
| Bridging header | `Sources/WireGuardApp/WireGuard-Bridging-Header.h` | generated equivalent at `build/harness/bridging-header.h` with `<sys/types.h>` first and the C headers included **textually** | the app's C header is not self-contained; under clang modules the umbrella build fails (`ios-linux/xtool#26` family). No app file changed. |
| Launch screen | `LaunchScreen.storyboard` compiled by `ibtool` | **omitted**; `UILaunchScreen = {}` (iOS 14+) | pinned `ibtool` refuses the storyboard (`p2pKit/fb3cbgcbnf#2`). Cosmetic only: the app builds its window in code. |
| App extension (`WireGuardNetworkExtension.appex`) | built as a second target | **absent** from the bundle | `xtool.yml` v2 original-host mode assembles exactly one app bundle; `extensions:` is only read by the SwiftPM planner |
| Go backend linked into the app | no (extension only) | **no** (faithful) | `project.pbxproj` target membership |
| Entitlements | Apple-issued provisioning profile | same entitlement *keys*, ad-hoc signed | no Apple account; simulator does not enforce them |
| Signing | `iPhone Developer` / distribution | ad-hoc (simulator), unsigned `.ipa` | no signing assets |

Consequence: the `.ipa` is structurally correct but not installable on a device (unsigned), and the
VPN data path is untestable in every configuration available here.

---

## 8. Boundaries that remain (regardless of this app's trap)

| Feature | Why it cannot be observed on this platform | Category |
|---|---|---|
| `NEPacketTunnelProvider.startTunnel` → utun fd → `wgTurnOn` → `setTunnelNetworkSettings` | extension bundle absent (manifest limit) + NE daemon + `packet-tunnel-provider` entitlement | entitlement/kernel |
| Saving/loading real VPN configurations | same entitlement; the app's simulator branch bypasses it by design | entitlement |
| Camera QR import | no camera device (`AVCaptureDevice.default(for: .video)` → nil) | hardware |
| Face ID / passcode gate on key export | no biometric hardware; `LAContext.canEvaluatePolicy` fails and the app proceeds by design | hardware/TCC |
| Wi-Fi SSID on-demand rules | no Wi-Fi radio; needs `wifi-info` entitlement + location permission | hardware + entitlement |
| Keychain access-group items | app-group/keychain group under ad-hoc signing | entitlement (empirical) |

These are *not* reported as defects: the app ships `#if targetEnvironment(simulator)` branches
(9 mock tunnels, stubbed activation), which is the app's own design.

---

## 9. Reproduction

```bash
# Phase A artefacts (this branch)
apps/11-wireguard-apple/{xtool.yml,scripts/*,INVENTORY.md}

# Phase B–E via the central runner (secrets live there; the script never sees one)
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-11-wireguard-apple \
  -f app_slug=11-wireguard-apple \
  -f script_relpath=apps/11-wireguard-apple/run-qualification.sh \
  -f phase=all -f mode=both -f provision_x86sim=true -f fetch_ios_runtime=true \
  -f extract_macos_sdk=false
```

Artifacts: `campaign-11-wireguard-apple-evidence` — `summary.{md,json}`, `logs/*`, `build/*`
(receipts, `libwg-go-{sim,device}.a`, both `.app`s, `lc-build-version.txt`, IPA listing),
`runtime/{x86sim-check,console-launch,lldb-trap,app-state,snapshot}.txt|json`, `ui/{1x,2x}`,
`perf/perf-{1x,2x}.json`, `unit/*`, `static-audit.json`, `WireGuard-unsigned.ipa`, `*.dSYM`.

---

## 10. Bottom line

The *platform* did its job end to end: a 2023 UIKit app was configured from an external declarative
manifest, compiled (Swift + C + assets + strings), linked against a Linux-built `wireguard-go`
c-archive, packaged as `.app`/`.ipa`/`.dSYM`, installed into a booted iOS 27.2 simulator and launched
— and when it died, it died at exactly the instruction a real iOS 27 device would trap on, for a
reason that is fully documented by Apple.

The *application* cannot be qualified further at this revision: WireGuard 1.0.16 predates the
mandatory UIScene lifecycle, so any build with the iOS 27 SDK — ours or Xcode's — fails to launch.
Re-running this suite against an app revision that adopts UIScene (upstream's iOS 27 work) would
exercise the 30-step UI suite and the 1x/2x measurements unchanged.
