# WireGuard for Apple Platforms — Phase A Source & Feature Inventory

Agent 11 · independent, read-only qualification.

| Field | Value |
|---|---|
| Upstream | `https://github.com/WireGuard/wireguard-apple` (public) |
| Default branch | `master` |
| **Pinned commit** | **`2fec12a6e1f6e3460b6ee483aa00ad29cddadab1`** |
| Commit date | 2023-02-15 14:20:52 +0100 (`App: version bump`) |
| Version | `VERSION_NAME = 1.0.16`, `VERSION_ID = 27` (nearest tag `1.0.16-27`) |
| License | MIT (`COPYING`), SPDX headers on every file |
| Size | 228 tracked files, 5.4 MB, 93 Swift files / 11 972 Swift LOC |
| Read-only status | Unmodified checkout; nothing in the app repo was patched |

Verification of pin and access:

```
$ git log -1 --format='%H %ci %s' origin/master
2fec12a6e1f6e3460b6ee483aa00ad29cddadab1 2023-02-15 14:20:52 +0100 App: version bump
$ gh api repos/WireGuard/wireguard-apple --jq '{default_branch,license:.license.spdx_id,archived}'
{"default_branch":"master","license":"MIT","archived":false}
```

---

## 1. Repository topology

```
Package.swift                     SwiftPM manifest (WireGuardKit library only)
WireGuard.xcodeproj               the real build system (7 native/legacy targets)
Sources/
  WireGuardApp/                   UIKit app (iOS) + AppKit app (macOS) + shared UI logic
  WireGuardKit/                   transport-agnostic Swift core (13 files)
  WireGuardKitC/                  x25519 / key codec in C (key.c, x25519.c)
  WireGuardKitGo/                 wireguard-go bridge (Go, c-archive), Makefile
  WireGuardNetworkExtension/      NEPacketTunnelProvider + entitlements
  Shared/                         ringlogger, Keychain, model (wg-quick parse)
```

`Sources/WireGuardApp` holds **two disjoint UI trees** — `UI/iOS/**` (UIKit, 24 files) and
`UI/macOS/**` (Cocoa/AppKit, 28 files) — plus platform-neutral logic in `Tunnel/`, `UI/`,
`ZipArchive/` and `WireGuard*Error/Result.swift`. The shared `Sources/Shared` and
`Sources/WireGuardKit` code is compiled into *both* the app target and the extension target.

Bus factor / health observations (context, not verdicts): no CI configuration in-tree, no test
targets, last upstream commit 2023-02-15, no `Package.resolved`, three vendored minizip C files.

## 2. Xcode project structure (authoritative build model)

Seven targets, extracted from `WireGuard.xcodeproj/project.pbxproj`:

| Target | productType | Sources | Frameworks | Notes |
|---|---|---|---|---|
| `WireGuardiOS` | `application` | **63** (Swift + C) | `NetworkExtension.framework` | `PRODUCT_NAME = WireGuard`, `PRODUCT_BUNDLE_IDENTIFIER = $(APP_ID_IOS)`, `TARGETED_DEVICE_FAMILY = 1,2`, `IPHONEOS_DEPLOYMENT_TARGET = 15.0`, `ENABLE_BITCODE = NO`, `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`, `SWIFT_VERSION = 5.0` |
| `WireGuardNetworkExtensioniOS` | `app-extension` | 23 | `NetworkExtension.framework`, `libwg-go.a` | `PRODUCT_BUNDLE_IDENTIFIER = $(APP_ID_IOS).network-extension`, `PRODUCT_NAME = WireGuardNetworkExtension` |
| `WireGuardNetworkExtensionmacOS` | `app-extension` | — | — | macOS analogue |
| `WireGuardmacOS` | `application` | — | — | macOS `PRODUCT_NAME = WireGuard` |
| `WireGuardmacOSLoginItemHelper` | `application` | — | — | `com.apple.product-type.application`, login-item helper bundle |
| `WireGuardGoBridgeiOS` | **`PBXLegacyTarget`** (External Build System) | — | — | `buildToolPath = /usr/bin/make`, `buildWorkingDirectory = $(PROJECT_DIR)/Sources/WireGuardKitGo`, `buildArgumentsString = $(ACTION)`, `passBuildSettingsInEnvironment = 1` |
| `WireGuardGoBridgemacOS` | `PBXLegacyTarget` | — | — | same, macOS |

**There is no XCTest / XCUITest target and no `.xctestplan`** — the repository ships zero
automated tests. The only test-shaped artifact is `Sources/Shared/Logging/test_ringlogger.c`
(a `main()`-driven manual harness for the ring buffer, hard-coded to `/tmp/test_log`).

Shell-script build phases (8 total, all non-hermetic):

| Phase | Script | Impact on Linux build |
|---|---|---|
| `Extract wireguard-go Version` ×2 (app + ext) | `exec make -C "$PROJECT_DIR/Sources/WireGuardKitGo" version-header` | Needs `make` + `sed`; generates `wireguard-go-version.h` into `CONFIGURATION_BUILD_DIR` |
| `Swiftlint` ×4 | `swiftlint` if present, else warning | Harmless (warns) |
| `Strip Trailing Whitespace` ×2 | `find . -name '*.swift' -exec sed -i '' …` | **Modifies source files** during build; macOS `sed -i ''` syntax (GNU sed would fail) |

`SWIFT_OBJC_BRIDGING_HEADER` is set per target:
- app: `Sources/WireGuardApp/WireGuard-Bridging-Header.h`
- extension: `Sources/WireGuardNetworkExtension/WireGuardNetworkExtension-Bridging-Header.h`

Both headers `#include` sibling-directory C headers (`../WireGuardKitC/WireGuardKitC.h`,
`../WireGuardKitGo/wireguard.h`, `ringlogger.h`, `unzip.h`, `zip.h`, `highlighter.h`) and the
**generated** `wireguard-go-version.h`. `highlighter.h` is a portable C header guarded by
`MOBILE_WGQUICK_SUBSET` (its `.c` is macOS-only), so it parses on iOS but its include directory
must be on the header search path.

### Build inputs that are not in the repository

1. `Sources/WireGuardApp/Config/Developer.xcconfig` — *absent by design* (`.gitignore`d);
   `Config.xcconfig` `#include`s it and the template only defines `DEVELOPMENT_TEAM`,
   `APP_ID_IOS`, `APP_ID_MACOS`. **Without this file the project does not configure**.
2. `libwg-go.a` — produced by the legacy Go-bridge target; the extension target links it
   directly and the app target reaches it through the shared WireGuardKit sources.
3. `wireguard-go-version.h` — generated by `make version-header` (sed over `go.mod`).
4. Xcode itself (`xcodebuild`, `xcrun --show-sdk-path`, `lipo`, `rsync`, `patch`, `go`).

## 3. The `wireguard-go` bridge (the interoperability core)

`Sources/WireGuardKitGo/Makefile` is the only place where the Go runtime meets Apple:

```
GOARCH_arm64 := arm64     GOARCH_x86_64 := amd64
GOOS_macosx := darwin     GOOS_iphoneos := ios
CFLAGS_PREFIX := $(if $(DEPLOYMENT_TARGET_CLANG_FLAG_NAME), \
    -$(DEPLOYMENT_TARGET_CLANG_FLAG_NAME)=$($(DEPLOYMENT_TARGET_CLANG_ENV_NAME)),) \
    -isysroot $(SDKROOT) -arch
...
$(GOROOT)/.prepared:            # copies the *host* GOROOT into $(BUILDDIR)/goroot (rsync)
    rsync -a --delete --exclude=pkg/obj/go-build "$(REAL_GOROOT)/" "$(GOROOT)"
    cat goruntime-*.diff | patch -p1 -f -N -r- -d "$(GOROOT)"
$(BUILDDIR)/libwg-go-$(1).a:    # CGO_ENABLED=1, GOOS/GOARCH from xcode
    go build -ldflags=-w -trimpath -v -o "…/libwg-go-$(1).a" -buildmode c-archive
$(DESTDIR)/libwg-go.a:          # multi-arch merge
    $(LIPO) -create -output "$@" $^
```

Notable properties, all relevant to a Linux host:

- The bridge is **cgo**: `api-apple.go` `import "C"` and `//export`s the C API
  (`wgSetLogger`, `wgTurnOn`, `wgTurnOff`, `wgSetConfig`, `wgGetConfig`, `wgBumpSockets`,
  `wgDisableSomeRoamingForBrokenMobileSemantics`, `wgVersion`) declared in `wireguard.h`.
- `CGO_CFLAGS`/`CGO_LDFLAGS` are `-isysroot $(SDKROOT) -arch <arch>` plus the Xcode-injected
  `-m<platform>-version-min=…`; `SDKROOT` defaults to `$(shell xcrun --sdk $(PLATFORM_NAME) --show-sdk-path)`.
  **`xcrun` does not exist on Linux**, so `SDKROOT` must be supplied by the harness.
- The build **patches the host Go installation's runtime** (`rsync` a private copy, then
  `patch` `src/runtime/sys_darwin*.{go,s}` to use `mach_continuous_time`). This requires a Go
  source tree whose `sys_darwin*.go` layout still matches the 2020-era diff and a `patch`
  binary. The Makefile's `GOROOT` is private to the build dir, so the system Go is not mutated.
- Dependency pins (`go.mod`): `golang.org/x/sys v0.5.0`,
  `golang.zx2c4.com/wireguard v0.0.0-20230209153558-1e2c3e5a3c14`,
  `golang.org/x/crypto v0.6.0`, `golang.org/x/net v0.6.0`, `golang.zx2c4.com/wintun` (indirect).
  Module downloads are required (no `vendor/`).
- `wireguard-go-version.h` is emitted by
  `sed -E -n 's/.*golang.zx2c4.com\/wireguard +v[0-9.]+-[0-9]+-([0-9a-f]{8})[0-9a-f]{4}.*/#define WIREGUARD_GO_VERSION "\1"/p' go.mod`,
  i.e. the first 8 hex chars of the wireguard-go commit (`1e2c3e5a`) — this value is surfaced in
  the app's Settings screen as "WireGuard Go Backend", so it is a visible end-to-end check of the
  bridge build.

### Swift ↔ Go call path

```
TunnelsManager (app)                   NetworkExtension (appex)
   └─ NETunnelProviderProtocol             └─ PacketTunnelProvider.startTunnel
        └─ WireGuardAdapter.start ───────────────┘  (same WireGuardKit sources)
             ├─ tunnelFileDescriptor: getpeername(fd) + ioctl(CTLIOCGINFO) over fd 0…1024
             │     and "com.apple.net.utun_control" ctliocginfo  → AF_SYSTEM / utun fd
             ├─ PacketTunnelSettingsGenerator.generateNetworkSettings → NEPacketTunnelNetworkSettings
             ├─ setTunnelNetworkSettings(...)  [NE framework, extended]
             └─ wgTurnOn(uapiConfig, tunFd) → Int32 handle      [Go c-archive]
                  wgGetConfig / wgSetConfig / wgBumpSockets / wgTurnOff
```

The utun-file-descriptor discovery and `setTunnelNetworkSettings` are Apple-kernel/NE services;
everything above them (wg-quick parsing, key handling, UAPI serialisation, network-settings
generation) is pure Swift/C and is exercised by a plain app launch.

## 4. Entitlements, Info.plist and protected resources

`Sources/WireGuardApp/UI/iOS/WireGuard.entitlements`
```xml
com.apple.developer.networking.networkextension = [ packet-tunnel-provider ]
com.apple.developer.networking.wifi-info        = true
com.apple.security.application-groups           = [ group.$(APP_ID_IOS) ]
```
`Sources/WireGuardNetworkExtension/WireGuardNetworkExtension_iOS.entitlements`
```xml
com.apple.developer.networking.networkextension = [ packet-tunnel-provider ]
com.apple.security.application-groups           = [ group.$(APP_ID_IOS) ]
```

Every one of these is an Apple-issued capability: `packet-tunnel-provider` requires a
provisioning profile issued for an App ID with the Network Extensions capability, and the
`$(APP_ID_IOS)` substitution comes from the untracked `Developer.xcconfig`.

Extension `Info.plist`:

| Key | Value |
|---|---|
| `NSExtension.NSExtensionPointIdentifier` | `com.apple.networkextension.packet-tunnel` |
| `NSExtension.NSExtensionPrincipalClass` | `$(PRODUCT_MODULE_NAME).PacketTunnelProvider` |
| `CFBundlePackageType` | `XPC!` |

App `Info.plist` declares: `.conf` document type (`com.wireguard.config.quick`), zip + text
viewers, `NSCameraUsageDescription`, `NSFaceIDUsageDescription`, `UILaunchStoryboardName =
LaunchScreen`, `com.wireguard.ios.app_group_id = group.$(APP_ID_IOS)`, orientations, and
`ITSAppUsesNonExemptEncryption = false`.

Protected resources actually touched by the iOS app:

| Resource | API | Where | Entitlement / permission |
|---|---|---|---|
| App-group container + `UserDefaults(suiteName:)` | `containerURL(forSecurityApplicationGroupIdentifier:)` | `FileManager+Extension.swift`, `RecentTunnelsTracker`, `Logger`, `ErrorNotifier` | `com.apple.security.application-groups` |
| Keychain item with `kSecAttrAccessGroup` | `SecItemAdd/Copy/Delete` | `Shared/Keychain.swift` | app group / keychain-access-groups |
| Camera (QR import) | `AVCaptureDevice.default(for: .video)` | `QRScanViewController.swift` | `NSCameraUsageDescription` + runtime TCC |
| Face ID / passcode (export private keys) | `LAContext.evaluatePolicy(.deviceOwnerAuthentication)` | `PrivateDataConfirmation.swift` | `NSFaceIDUsageDescription` + runtime |
| Wi-Fi SSID for on-demand rules | `CNCopyCurrentNetworkInfo` | `SSIDOptionEditTableViewController.swift` | `com.apple.developer.networking.wifi-info` + location permission |
| VPN configuration store | `NETunnelProviderManager.loadAllFromPreferences` / `saveToPreferences` | `TunnelsManager.swift` | `packet-tunnel-provider` entitlement |
| Push/notifications | `UserNotifications` (import) | app | none (local only) |

## 5. Simulator-aware behaviour in the source (decisive for Phases C–E)

The iOS code contains explicit `#if targetEnvironment(simulator)` branches, i.e. upstream
*intends* the app to run in the simulator with no NetworkExtension at all:

1. `TunnelsManager.create` → `#if targetEnvironment(simulator)` returns
   `TunnelsManager(tunnelProviders: MockTunnels.createMockTunnels())` instead of
   `NETunnelProviderManager.loadAllFromPreferences`. **The app therefore launches into a
   populated list of nine mock tunnels** (`demo, edgesecurity, home, office, infra-fr, infra-us,
   krantz, metheny, frisell`), each with a generated private key, endpoint
   `demo.wireguard.com:51820`, `0.0.0.0/0` allowed IPs and 8.8.8.8/8.8.4.4 DNS.
2. `TunnelsManager.startActivation(of:)` → `tunnel.status = .active` **without** creating an
   `NETunnelProviderSession`; `startDeactivation` → `.inactive`. So the Activate/Deactivate UI
   toggle is a pure state change in the simulator.
3. `SSIDOptionEditTableViewController` skips the real SSID fetch in the simulator.

Consequence for qualification: the app's whole UI surface (list, detail, edit, keygen,
import, export, log, settings) is reachable in the simulator **without** the VPN entitlement,
while the VPN data path (`NEPacketTunnelProvider`, utun fd, `wgTurnOn`) is **never executed** there.
That distinction must not be reported as an app or simulator defect.

## 6. Feature inventory (what a qualification must cover)

Legend for "Reachable in Linux sim": ✅ pure app code, ⚠️ partially (stub/absent hardware),
❌ requires Apple entitlement, signing, kernel service or physical hardware.

| # | Feature | Source | Reachable in Linux sim |
|---|---|---|---|
| F1 | App launch, UIWindow + UISplitViewController shell | `AppDelegate.swift`, `MainViewController.swift` | ✅ |
| F2 | Tunnel list with 9 mock tunnels, status captions, on-demand badge | `TunnelsListTableViewController.swift`, `TunnelListCell.swift`, `MockTunnels.swift` | ✅ (simulator branch) |
| F3 | Tunnel detail (status, interface, peer, keys, endpoints, allowed IPs, latest handshake) | `TunnelDetailTableViewController.swift`, `TunnelViewModel.swift` | ✅ |
| F4 | Create-from-scratch editor, validation, keypair generation (Curve25519 in C) | `TunnelEditTableViewController.swift`, `TunnelViewModel.swift`, `WireGuardKitC/x25519.c` | ✅ (keygen really executes) |
| F5 | Import `.conf` from file / share sheet, wg-quick parser, error alerts | `TunnelImporter.swift`, `Shared/Model/TunnelConfiguration+WgQuickConfig.swift` | ✅ |
| F6 | Import/export `.zip` (vendored minizip), private-data authentication | `ZipArchive/*`, `ZipImporter.swift`, `ZipExporter.swift`, `PrivateDataConfirmation.swift` | ✅ parser/zip; ⚠️ auth sheet depends on passcode/TCC |
| F7 | QR-code import | `QRScanViewController.swift` | ⚠️ no camera in simulator |
| F8 | Activate / deactivate tunnel, status transitions, waiting-on-other-tunnel logic | `TunnelsManager.swift` | ⚠️ stubbed in simulator (F8a); real path ❌ |
| F8a | Real tunnel: `NEPacketTunnelProvider.startTunnel` → utun fd → `wgTurnOn` → `setTunnelNetworkSettings` | `PacketTunnelProvider.swift`, `WireGuardAdapter.swift` | ❌ entitlement + kernel utun |
| F9 | On-demand rules (any/Wi-Fi/cellular/ethernet, SSID lists) | `ActivateOnDemandOption.swift`, `ActivateOnDemandViewModel.swift` | ✅ rule construction; ⚠️ SSID list empty |
| F10 | Log viewer (ring buffer, share/export) | `LogViewController.swift`, `LogViewHelper.swift`, `ringlogger.c` | ✅ |
| F11 | Settings: app version, **Go backend version** (`wgVersion`), export zip, view log | `SettingsTableViewController.swift` | ⚠️ `wgVersion` requires the Go bridge to have linked |
| F12 | Keychain-backed config storage + orphan cleanup | `Shared/Keychain.swift` | ⚠️ needs app-group/keychain access group |
| F13 | Localisation (20 `.lproj`) | `*.lproj/Localizable.strings` | ✅ |
| F14 | Quick Actions / app shortcuts, state restoration | `AppDelegate.swift`, `QuickActionItem.swift` | ⚠️ |
| F15 | macOS app + login helper | `UI/macOS/**` | ❌ out of scope (macOS host) |

## 7. Platform-boundary classification (fixed before any execution)

| Observation | Classification | Reason |
|---|---|---|
| No `xcodebuild`; `.xcodeproj` cannot be driven directly | **Toolchain limitation (`xtool`)** | Linux xtool builds SwiftPM/declarative manifests, not `.xcodeproj` build graphs |
| Go bridge needs `xcrun`, `lipo`, macOS `sed -i ''`, Xcode-injected `DEPLOYMENT_TARGET_CLANG_*` | **Toolchain limitation (build harness)** | External Makefile is macOS-shaped; requires an equivalent external cross-compile on Linux |
| `packet-tunnel-provider` entitlement / provisioning profile | **Apple signing requirement** | Not obtainable without an Apple Developer account; not a simulator bug |
| Real tunnel creation, utun fd, `setTunnelNetworkSettings` | **Apple kernel/NE service** | Requires the NE daemon; absent in any simulator |
| Camera QR scan, Face ID, Wi-Fi SSID | **Hardware / TCC** | No sensor, no biometrics, no Wi-Fi radio in a headless VM |
| App-group container & keychain access group | **Entitlement (ad-hoc on sim may work)** | Must be verified empirically, not assumed |
| App is *designed* to run in simulator with mocks | **App feature** | `#if targetEnvironment(simulator)` — must not be scored as a defect |

## 8. Phase A conclusions

1. Every feature that matters for **UI/lifecycle/parsing/keygen** is reachable in the Linux
   simulator with zero Apple entitlements, because the app ships a simulator path.
2. Every feature that matters for **the VPN data path** is unreachable without Apple-issued
   entitlements and the NE daemon — genuinely, not because of `x86sim`.
3. The only honest build route on Linux is an **external declarative `xtool.yml` (v2 original-host)**
   manifest that reproduces the `WireGuardiOS` target's 63 compile inputs, bridging header,
   resources, plist and entitlements, plus an **external cross-compile of the Go c-archive**
   to replace the `PBXLegacyTarget` Makefile. The `.xcodeproj` itself cannot be built.
4. The extension target (`WireGuardNetworkExtensioniOS`) cannot be expressed in xtool's v2
   original-host manifest (`extensions:` is only consumed by the SwiftPM planner, and v2 host
   mode builds a single app bundle) — this is recorded as a measured toolchain gap, not an app bug.

See `CHECKPOINT.md` for the checkpoint and `REPORT.md` for verdicts.
