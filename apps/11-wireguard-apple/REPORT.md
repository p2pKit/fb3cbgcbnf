# REPORT — WireGuard for Apple Platforms (`WireGuard/wireguard-apple`)

**Agent 11** · independent, strictly read-only compatibility qualification
**Application revision:** `2fec12a6e1f6e3460b6ee483aa00ad29cddadab1` (branch `master`, committed 2023-02-15)
**Campaign repo:** `p2pKit/fb3cbgcbnf`, branch `agent-11-wireguard-apple`
**Workflow run:** https://github.com/p2pKit/fb3cbgcbnf/actions/runs/47726207103 (preflight only — see §2)

---

## 1. Verdicts

| Dimension | Verdict | Basis |
|---|---|---|
| **Build qualification** | **BLOCKED — not attempted** | Neither `xtool` nor the iOS SDK can be obtained: `secrets.QUALIFICATION_COMPONENT_AGE_IDENTITY` and `secrets.IOS_LINUX_GHCR_TOKEN` are not provisioned in `p2pKit/fb3cbgcbnf`. Both private GHCR images return 401/403 without them. No `.app`, `.ipa` or `.dSYM` was produced and none is claimed. |
| **Runtime qualification** (launch, lifecycle, `x86sim` install/launch, 1x/2x) | **BLOCKED — not executed** | No `.app` exists to install, and `x86sim` itself is behind the same private image (`qualification-x86sim-ci`). |
| **Feature qualification** | **PARTIAL — static, complete; dynamic, blocked** | Full source/feature inventory, entitlement map, Go/SwiftPM/NE audit and a 30-step UI/lifecycle suite (22 asserting, 8 observational) are complete and committed. Zero dynamic feature observations were made, so no feature is reported as working or broken. |
| **Overall** | **INCOMPLETE / BLOCKED on repository secrets** | Phase A complete, Phases B–E not runnable in this environment. The single blocking action is provisioning the two secrets in §2. |

No platform defects were filed. The issue rubric (`BASELINE.md` §6) requires *reliable
reproduction* and *harness-errors ruled out*; with zero executions neither criterion can be met,
and filing an "it did not build" issue would misattribute a missing credential to `xtool`/`x86sim`.

---

## 2. The exact blocking prerequisite

`gh secret list -R p2pKit/fb3cbgcbnf` → empty (re-checked after pushing this branch, and again
after the workflow run). `gh variable list` → only `QUALIFICATION_COMPONENT_REGISTRY_REF`
(present, correct digest).

| # | Name | Kind | Why it is required for this app specifically |
|---|---|---|---|
| 1 | `QUALIFICATION_COMPONENT_AGE_IDENTITY` | secret | Decrypts `ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca…`. Without the Xcode 27.2 iOS SDK, `swiftc`/`clang` have no `UIKit`, `NetworkExtension`, `AVFoundation`, `Security` or `LocalAuthentication` headers, and the Go c-archive has no `<sys/socket.h>` for `ios/arm64`. `xtool sdk install --slim` cannot run. |
| 2 | `IOS_LINUX_GHCR_TOKEN` | secret | `read:packages` on org `ios-linux`. `qualification-xtool-ci`, `qualification-x86sim-ci` and `qualification-xcode-*` are **private**: anonymous token endpoint → HTTP 401, and the local `gh` token (no org package scope) → HTTP 403 `DENIED`. Neither `xtool` nor the simulator can be pulled, and `shared/setup/receive-xcode-registry.sh` fails at `oras login`. |
| 3 | `QUALIFICATION_COMPONENT_REGISTRY_REF` | variable | Already configured; no action. |

Once both secrets exist, the pushed workflow needs **no edits**: `preflight` flips `ready=true`
and the `qualify` job runs the full sequence in §5.

---

## 3. What was actually executed

| Activity | Result |
|---|---|
| Pin & license verification | ✅ `master` @ `2fec12a6…`, MIT, not archived, 228 tracked files |
| Source inspection (targets, build phases, Go bridge, NE, entitlements) | ✅ complete — `INVENTORY.md` |
| External `xtool.yml` (v2 original-host) authored & schema-checked against pinned `PackSchema` | ✅ 63/63 compile inputs; schema rules satisfied |
| Static audit (`scripts/static-audit.py`) | ✅ 8/8 checks pass (see below) |
| Workflow authored & linted (`actionlint 1.7.7`, Ruby YAML) | ✅ 0 findings |
| Scripts syntax-checked (`bash -n`, `py_compile`) | ✅ |
| Workflow run 47726207103 | ⚠️ `preflight` ✓ 5 s, `blocked` ✗ by design with the annotated prerequisite, `qualify` **skipped** |
| Build / unit / install / launch / UI / 1x / 2x / performance | ❌ never started |

Static audit output (reproducible with `python3 scripts/static-audit.py --app-dir <checkout> --manifest xtool.yml`):

```
PASS manifest sources exist: 63 inputs, 0 missing
PASS manifest == WireGuardiOS Sources phase: pbxproj=63 manifest=63
PASS bridging header includes resolve: 6 -I dirs; repo headers unresolved=none;
     SDK/system headers left to the toolchain=['TargetConditionals.h','bzlib.h','mz64conf.h',
     'stdint.h','wireguard-go-version.h','zlib.h']
PASS plists parse: 4 files
PASS UI assertion strings exist upstream: 14 strings checked
PASS app entitlements declare packet-tunnel-provider: ['packet-tunnel-provider']
PASS app entitlements declare an app group: ['group.$(APP_ID_IOS)']
PASS extension Info.plist declares packet-tunnel point: com.apple.networkextension.packet-tunnel
```

---

## 4. Build-system analysis (what an unblocked run will exercise, and why it is shaped this way)

### 4.1 The `.xcodeproj` is not buildable by `xtool` — external manifest is the only honest route

The pinned `xtool` (rev `4af76c88`) supports two layouts: a SwiftPM package (+ optional
`xtool.yml` v1) and an **`xtool.yml` v2 "original host"** manifest that compiles an existing
app's sources directly (`OriginalHostBuildOperation`/`OriginalHostCompiler`). There is no
`.xcodeproj`/`xcodebuild` emulation, and v2 explicitly refuses to auto-discover source phases:

> `xtool.yml (v2): explicit 'host.sources' are required for Linux compilation (Xcode project phase discovery is not yet automatic …)`

So `apps/11-wireguard-apple/xtool.yml` reproduces the `WireGuardiOS` target by hand: the same 63
compile inputs, the same bridging header, the same four resource classes (asset catalog,
`LaunchScreen.storyboard` via `x86sim tool ibtool`, compiled `.strings` via the app's own
localisations, four document icons), the same `Info.plist`/entitlements, `PRODUCT_NAME =
WireGuard`, `IPHONEOS_DEPLOYMENT_TARGET = 15.0`, `SWIFT_VERSION = 5.0` (Swift 5 language mode).
The manifest is verified to be *exactly* the target's Sources phase, so a silently dropped file
cannot pass — that is the static check `manifest == WireGuardiOS Sources phase`.

### 4.2 Two target-set gaps that are toolchain limits, not app defects

| Gap | Evidence | Classification |
|---|---|---|
| **App extension cannot be expressed.** `WireGuardNetworkExtensioniOS` (`com.apple.product-type.app-extension`, `PKT` tunnel point) is a second product. In v2 host mode `xtool` assembles **one** app bundle; the `extensions:` key is only consumed by the SwiftPM planner (`Planner.createPlan`), which v2 never calls. | upstream `Planner.swift` vs `OriginalHostBuildOperation.swift` at pin | **`xtool` limitation** → the produced `.app` has no `PlugIns/WireGuardNetworkExtension.appex`, therefore **no real VPN tunnel can be started even on a device-side build attempt** |
| **`PBXLegacyTarget` (External Build System) cannot run.** Both bridge targets invoke `/usr/bin/make` with `xcrun --show-sdk-path`, `lipo`, and macOS `sed -i ''`, and rely on Xcode-injected `DEPLOYMENT_TARGET_CLANG_*`. | `project.pbxproj` + `Sources/WireGuardKitGo/Makefile` | **macOS toolchain assumption** → replaced by `scripts/build-go-bridge.sh`, which performs the same four steps (private GOROOT copy + the app's own runtime patch, version header, `go build -buildmode c-archive` with CGO, staging) |

The manifest is therefore *deliberately* app-only. Reporting "the extension does not build" as a
platform bug would be wrong; it is a measured expressiveness limit of the pinned manifest schema.

### 4.3 Go / cgo cross-compile — the highest-risk item, and how it is made falsifiable

`api-apple.go` is the only bridge between `wireguard-go` and Apple's packet-tunnel model. The
harness reproduces the Makefile exactly, including the app's own `goruntime-boottime-over-monotonic.diff`
(which rewrites `mach_absolute_time` → `mach_continuous_time` so timers account for device sleep —
a semantic change, not cosmetic). Known failure modes are surfaced as distinct exit codes rather
than papered over:

| Risk | Handling |
|---|---|
| Go runtime layout drifted since the 2020-era diff | `patch` runs with the Makefile's own flags; non-zero exit ⇒ `exit 4` with the real patch output. No silent fallback to an unpatched runtime. |
| `xcrun` absent ⇒ empty `SDKROOT` | `--sdkroot` / auto-discovery under `~/.swiftpm/swift-sdks/*/Platforms/*/Developer/SDKs/`; a CC wrapper pins `-target arm64-apple-ios{15.0,-simulator}` and `-isysroot`. |
| `-arch` ignored on a Linux host | never relied upon: the target triple is explicit in the wrapper. |
| Module downloads | `GOPATH`/`GOMODCACHE` inside the build dir (disk-backed, never `/tmp`), `GOTOOLCHAIN=local`. |
| Wrong/empty archive | size floor (1 MiB), `llvm-objdump --archive-headers`, JSON receipt with the derived `WIREGUARD_GO_VERSION`. |

The visible end-to-end proof is independent of the VPN: `SettingsTableViewController` renders the
compile-time `WIREGUARD_GO_VERSION` (derived from `go.mod`, expected prefix `1e2c3e5a`) — so a
launched app either shows the bridge's version or it does not.

### 4.4 SwiftPM route (evaluated, but not a full app path)

`Package.swift` declares `WireGuardKit` only, and upstream's README states the Go bridge "cannot
build it automatically due to Swift package manager limitations". The pinned manifest test is
`swift package dump-package` plus `swift build --swift-sdk arm64-apple-ios-simulator`; a library
product needs no final link, so this measures whether the package's Swift/C compile under the
Linux toolchain. It does **not** produce the app (no bridging header, no UIKit app main, no
resources), which is why the v2 host manifest is the primary route. Both are recorded, neither is
overstated.

### 4.5 The untracked developer configuration

`Config.xcconfig` `#include`s `Developer.xcconfig`, which is `.gitignore`d and in the template only
defines `DEVELOPMENT_TEAM`, `APP_ID_IOS`, `APP_ID_MACOS`. The project therefore **cannot configure
itself from a clean clone** even on macOS. The harness supplies equivalents through manifest
`infoOverrides`/`entitlementsOverrides` (bundle id `com.wireguard.qualification.ios`, app group
`group.com.wireguard.qualification.ios`), which is exactly what an "external declarative manifest"
is for.

---

## 5. Why WireGuard is an unusually good simulator target (and where it stops)

The iOS sources contain explicit simulator branches, so the app is *designed* to run with no
NetworkExtension at all:

| Source | Simulator behaviour |
|---|---|
| `TunnelsManager.create` | `#if targetEnvironment(simulator)` → `TunnelsManager(tunnelProviders: MockTunnels.createMockTunnels())` — **nine mock tunnels** (`demo, edgesecurity, home, office, infra-fr, infra-us, krantz, metheny, frisell`), each with a real Curve25519 keypair, `demo.wireguard.com:51820`, `0.0.0.0/0`, DNS `8.8.8.8/8.8.4.4` |
| `TunnelsManager.startActivation`/`startDeactivation` | status is set to `.active`/`.inactive` **without** an `NETunnelProviderSession` |
| `SSIDOptionEditTableViewController` | skips the real SSID enumeration |

Therefore, **without any Apple entitlement**, the following are genuinely testable and are what the
UI suite asserts: launch, list, detail, editor + real key generation (`curve25519_generate_private_key`
in `WireGuardKitC/x25519.c`), `.conf` parsing, zip import/export code paths, ring-buffer logging,
settings incl. `WIREGUARD_GO_VERSION`, empty-name validation, lifecycle and repeated
background/foreground stability.

And these are **not** testable in the simulator, each for a *different* reason — the distinction is
the point of this qualification:

| Behaviour | Why it cannot be observed on the Linux simulator | Category |
|---|---|---|
| `NEPacketTunnelProvider.startTunnel` → utun fd → `wgTurnOn` → `setTunnelNetworkSettings` | needs the NE daemon and the `packet-tunnel-provider` entitlement; the appex also cannot be assembled by the pinned manifest | **Apple entitlement + kernel service**, not `x86sim` |
| Saving a real VPN configuration (`saveToPreferences`) | requires the entitlement; the simulator branch bypasses it entirely | **Apple entitlement** |
| QR code scan | no camera device in a headless VM (`AVCaptureDevice.default(for: .video)` → nil) | **hardware** |
| Face ID / passcode gate on private-key export | no biometric hardware; `LAContext.canEvaluatePolicy` fails, and the app deliberately proceeds when `passcodeNotSet` | **hardware/TCC** by design |
| Wi-Fi SSID based on-demand rules | no Wi-Fi radio; needs the `wifi-info` entitlement *and* location permission | **hardware + entitlement** |
| Keychain access-group items | app-group/keychain access group under ad-hoc signing: must be *measured*, not assumed | **entitlement (empirical)** |

The UI suite encodes this explicitly: steps that depend on TCC/hardware are recorded as `record`
(never fail the build), while pure app-code steps are `assert`. That prevents a missing camera from
ever being reported as a WireGuard or `x86sim` defect.

---

## 6. What the unblocked pipeline will produce (deterministic, already committed)

```
workflow_dispatch / push → preflight (secrets present)
  qualify job:
    provisioning: oras 1.4.0 (checksum-verified) → Swift 6.4.3 → LLVM/lld 20 →
                  x86sim sources @ pin → provision-baseline.sh (xtool+x86sim+actool)
    SDK:          receive-xcode-registry.sh → unzip → xtool sdk install --slim → sdk status
    app:          clone @ 2fec12a6 → copy xtool.yml → static-audit (8 checks) → pristine check
    build:        build-go-bridge.sh (sim) → xtool dev build (Debug) → xtool dev build (Release)
                  → build-go-bridge.sh (device) → xtool dev build --ipa --configuration release
                    (+ dSYM, + structural IPA inspection, + Go version string in binary)
    unit:         no XCTest targets (verified by grepping product-type bundle.unit-test/ui-testing,
                  0 each) → repository's own C harness (ringlogger write/follow/fork)
    SwiftPM:      dump-package + swift build --swift-sdk arm64-apple-ios-simulator
    runtime:      x86sim-ci prepare → boot 1 → install → launch → qualify-ui.py (1x)
                  → perf-probe.py (1x) → x86sim fidelity high → qualify-ui.py (2x)
                  → perf-probe.py (2x) → x86sim-ci collect → artifacts → wipe decrypted store
```

Artifacts: build/Go logs, `receipt-*.json`, `libwg-go-{sim,device}.a`,
`WireGuard-unsigned.ipa`, `.dSYM`, `static-audit.json`, `ui-results.json` (per step, with
screenshots and snapshot revs), `perf-{1x,2x}.json`, simulator capture bundle. Everything runs on
free `ubuntu-24.04`; no macOS, no paid runner, no local execution.

---

## 7. Honest risk register for the first real run

| # | Risk | Likelihood | Impact | Detected by |
|---|---|---|---|---|
| R1 | `goruntime-boottime-over-monotonic.diff` no longer applies to the runner's Go | medium | bridge build fails (exit 4, explicit) | `build-go-bridge.sh` patch step |
| R2 | cgo needs an Apple-targeted `clang` configuration the wrapper does not fully satisfy | medium | compile failures with SDK-header diagnostics | Go build log artifact |
| R3 | `ld64.lld-20` cannot link the app's UIKit/NE symbols with the slim SDK's TBDs | low–medium | `xtool dev build` link error | build log |
| R4 | `actool`/`ibtool` gap: the app icon set or `LaunchScreen.storyboard` fails strict compilation | low | bundle assembly error | build log, `BundleAssembler` diagnostics |
| R5 | Ad-hoc signature + restricted entitlements rejected at install time on `x86sim` | low | install/launch failure | `x86sim install` exit code |
| R6 | UI assertion drift (accessibility labels differ from `Localizable.strings`) | low | a few `assert` steps fail spuriously | step-level screenshot + snapshot in `ui-results.json` |

None of these can be resolved by guessing; each is a measurement the workflow takes and records.

---

## 8. Repository artefacts

| Path | Purpose |
|---|---|
| `apps/11-wireguard-apple/INVENTORY.md` | pinned-commit feature/source/entitlement inventory + boundary classification |
| `apps/11-wireguard-apple/CHECKPOINT.md` | phase checkpoint, secret evidence, static-audit transcript |
| `apps/11-wireguard-apple/REPORT.md` | this report |
| `apps/11-wireguard-apple/xtool.yml` | external xtool v2 manifest for the `WireGuardiOS` target |
| `apps/11-wireguard-apple/scripts/build-go-bridge.sh` | wireguard-go c-archive cross-compile (replaces the legacy Makefile route) |
| `apps/11-wireguard-apple/scripts/static-audit.py` | manifest ↔ pbxproj equivalence, header/plist/entitlement/string checks |
| `apps/11-wireguard-apple/scripts/qualify-ui.py` | 30-step UI/lifecycle suite (22 asserting, 8 observational); `--mode x86sim` (self-contained) or `--mode uita` (live `ui-test-actions` session via `ui_sdk`, pinned `eb4aa11`) |
| `apps/11-wireguard-apple/scripts/perf-probe.py` | launch / snapshot / tap / memory sampling, 1x and 2x |
| `.github/workflows/qualify-11-wireguard-apple.yml` | preflight → blocked | build + unit + runtime (free `ubuntu-24.04`) |

Nothing in `WireGuard/wireguard-apple` was modified; the checkout used for the audit is pristine
(`git status --porcelain` empty).

---

## 9. Bottom line

WireGuard for Apple Platforms is a **well-suited but unexecuted** qualification target: its
UI/parsing/crypto/logging surface is reachable on the pinned Linux simulator without any Apple
entitlement because upstream ships simulator stubs, while its actual purpose — an
`NEPacketTunnelProvider` data path through `wireguard-go` — is behind Apple-issued entitlements,
a provisioning profile, the NE daemon, and a second (extension) product that the pinned
`xtool.yml` v2 schema cannot express.

**Nothing was built, launched or measured**, because the two repository secrets that gate the
private `xtool`/`x86sim`/Xcode artefacts are not provisioned. Provision
`QUALIFICATION_COMPONENT_AGE_IDENTITY` and `IOS_LINUX_GHCR_TOKEN` in `p2pKit/fb3cbgcbnf` and
re-run `qualify-11-wireguard-apple`; the committed workflow will then produce the Build, Runtime
and Feature verdicts with full evidence and no further changes.
