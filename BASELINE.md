# Independent 14-App Compatibility Qualification Baseline

All 14 independent qualification agents MUST use this exact pinned baseline, directory layout, execution policy, and issue rubric.

## 1. Pinned Platform Baseline (Immutable Across All 14 Agents)

| Component | Repository / Artifact | Exact Pinned Revision / Digest |
|---|---|---|
| **xtool** | `ios-linux/xtool` / `ghcr.io/ios-linux/qualification-xtool-ci` | `4af76c8807293861beb9fe948b781477ec3d35bf` (`ghcr.io/ios-linux/qualification-xtool-ci@sha256:e9eaeab04f49fa45c46b7910070188e0c0c53434b5cf6ceed425fdd1ceef4986`) |
| **x86sim** | `ios-linux/x86sim` / `ghcr.io/ios-linux/qualification-x86sim-ci` | `0b82626e615b3f3547b6d52e8d2c9a41e78e8391` (`ghcr.io/ios-linux/qualification-x86sim-ci@sha256:2cd682e3532d7c21f5faffdb31a145eac6675aa6723c2478936f03e57c27cd0f`) |
| **metal2vulkan** | `ios-linux/metal2vulkan` (embedded in pinned `x86sim`) | `e6a538c6b` |
| **ui-test-actions** | `ui-test-actions/ui-test-actions` | `eb4aa1116513de6228b23a599782a7a2c2e16f41` |
| **Encrypted Apple Xcode SDK Store** | `vars.QUALIFICATION_COMPONENT_REGISTRY_REF` | `ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642caeb1be13b762374ab3b22caf4a01fc36baa21480a323e694ac162b74c` (`Xcode 27.2 / 27B52`) |
| **iOS Simulator Runtime** | Apple CDN via `x86sim runtime fetch 24B8117` | `iOS 27.2` build `24B8117` |
| **Linux Host Toolchains** | `ubuntu-24.04` free GitHub-hosted runner (4 vCPU, 16 GB RAM) | Swift `6.4.3`, LLVM/Clang/lld `20` (`shared/setup/darwin-llvm.sh`, `shared/setup/swift-linux.sh`), ORAS `1.4.0` |

## 2. Simulator Fidelity Modes

- **1x Fast CI Mode (`fidelity=1x`, `402x874`, `scale=1`, `LP_NUM_THREADS=2`, `X86SIM_OS_LOG=none`):** Fast headless CI qualification mode.
- **2x Quality Mode (`fidelity=2x`, `804x1748`, `scale=2`, `LP_NUM_THREADS=2`, `X86SIM_OS_LOG=none`):** Native Retina quality mode.
- Boot command reference: `x86sim create` / `x86sim boot` (see `shared/setup/x86sim-userns.sh`, `shared/setup/x86sim-libimobiledevice.sh`, `shared/setup/x86sim-fetch-runtime.sh`).

## 3. Authorized GitHub Actions Execution Runner (Centralized Secrets in `ios-linux/ios-linux-qualification`)

**RESOLVED SHARED BLOCKER:** `p2pKit/fb3cbgcbnf` intentionally does NOT store `QUALIFICATION_COMPONENT_AGE_IDENTITY` or `IOS_LINUX_GHCR_TOKEN` (secrets are never duplicated or transferred across repositories). Instead, all public-app agents MUST execute their Phase B–E Ubuntu 24.04 GitHub Actions builds, tests, and simulator runs using the authorized central runner workflow in **`ios-linux/ios-linux-qualification`**, where `QUALIFICATION_COMPONENT_AGE_IDENTITY`, `QUALIFICATION_COMPONENT_REGISTRY_REF`, and same-org `github.token` (`packages: read` on `ghcr.io/ios-linux/*`) are already configured:

```bash
gh workflow run campaign-14app-runner.yml \
  -R ios-linux/ios-linux-qualification \
  --ref main \
  -f agent_branch=agent-XX-<slug> \
  -f app_slug=XX-<slug> \
  -f script_relpath=apps/XX-<slug>/run-qualification.sh \
  -f phase=all \
  -f mode=both \
  -f provision_x86sim=true \
  -f fetch_ios_runtime=false \
  -f extract_macos_sdk=false
```

### Contract Inside `apps/XX-<slug>/run-qualification.sh`
Before invoking your script, `campaign-14app-runner.yml` has ALREADY:
1. Checked out `p2pKit/fb3cbgcbnf` at `agent_branch` into `$CAMPAIGN_DIR` (your folder is `$APP_DIR`).
2. Prepared Ubuntu 24.04 + LLVM/Clang 20 + Swift 6.4.3 + `x86sim-userns.sh` + `x86sim-libimobiledevice.sh`.
3. Provisioned pinned **`xtool` (`4af76c88`)**, pinned **`x86sim` (`0b82626e6`)**, and **`actool`** on `$PATH` (also exported as `$XTOOL_BIN`, `$X86SIM_BIN`, `$ACTOOL_BIN`), plus `$UITA_DIR` (`ui-test-actions@eb4aa111`).
4. Decrypted the pinned Xcode 27.2 (`27B52`) store into disposable `$XCODE_APP_DIR`, installed `xtool sdk install --slim` into `$SWIFT_SDK_BUNDLE` (`$XDG_CONFIG_HOME/swiftpm/swift-sdks/darwin.artifactbundle`), exported `$SDKROOT_SIM`, `$SDKROOT_IOS`, `$LLVM_HOME`, `$KOTLIN_LINUX_APPLE`, `$WORK_DIR`, and `$EVIDENCE_DIR`, AND **`unset PACKAGE_AGE_IDENTITY GH_TOKEN`** so zero secrets are ever exposed to your script or logs!
5. If `fetch_ios_runtime=true`, pre-fetched iOS `27.2` (`24B8117`) via `x86sim runtime fetch 24B8117`.
6. If `extract_macos_sdk=true` (Agent 02 only), kept `MacOSX.platform`/`MacOSX*.sdk` when extracting the Xcode archive so Agent 02 can empirically verify macOS SDK presence and build support on Ubuntu.
7. After your script exits (even on failure), `if: always()` wipes all private SDK/tool directories and uploads sanitized `$EVIDENCE_DIR` as artifact `campaign-XX-<slug>-evidence`!

- **Write all reports, logs, metrics, and screenshots you want preserved into `$EVIDENCE_DIR`** (never copy Apple `.sdk`/`Xcode.app` files into `$EVIDENCE_DIR`!).
- **Keep ALL final reports (`apps/XX-<slug>/REPORT.md`), manifests, scripts, sanitized evidence, and confirmed platform issues (`p2pKit/fb3cbgcbnf/issues`) exclusively in `https://github.com/p2pKit/fb3cbgcbnf`!**

### In-Repo Execution Policy for Private Repos / Apps Requiring App-Own Secrets
- For **private repositories** (`Apdelrahman1911/twafiq`, `Apdelrahman1911/sleet`), NEVER execute them inside public `ios-linux/ios-linux-qualification` (public Actions logs would leak private code/symbols!).
- For public **`kira-manga/kira-app`**, you may run non-secret Phase B–E verification on `ios-linux/ios-linux-qualification` via `campaign-14app-runner.yml` (up to any dependency strictly gated by `KIRA_PACKAGES_READ_TOKEN`), NEVER transferring or exposing `KIRA_PACKAGES_READ_TOKEN`.

**Security & Confidentiality:**
- `p2pKit/fb3cbgcbnf` is currently **public**. NEVER commit, print, upload in artifacts, or include in GitHub issues any private source code, proprietary Apple SDK/Xcode binaries, signing assets, tokens, or unredacted logs/symbols from private repos (`Apdelrahman1911/twafiq`, `Apdelrahman1911/sleet`).
- Always clean up decrypted SDK/temp directories with `trap 'rm -rf ...' EXIT` and `if: always()` workflow cleanup steps.

## 4. Known Platform Capabilities & Documented Limitations (Reference Context)

Do NOT assume something is broken or working without testing — verify empirically. Known baseline characteristics as of `xtool 4af76c88` + `x86sim 0b82626e6`:

### Build System (`xtool` on Ubuntu 24.04)
- **Supported natively:** SwiftPM packages (`Package.swift`) with an external or in-repo `xtool.yml`, Swift 6.4.3 cross-compilation to `arm64-apple-ios-simulator` and `arm64-apple-ios` via `darwin.artifactbundle` (`xtool sdk install --slim <Xcode.app>`), Clang/LLVM 20 + `ld64.lld` for C/ObjC/C++ targets, `actool` (compiled from `x86sim/tools/dev/actool`) for `.xcassets`, `x86sim tool ibtool` (`X86SIM_IBTOOL_STRICT=1`) for `.storyboard`/`.xib`, `.xcframework` consumption, and Kotlin Multiplatform / Compose Multiplatform via Linux-hosted Konan/Gradle toolchains.
- **Known constraints to inspect honestly:**
  - `xcodebuild` does **not** exist on Linux — `.xcodeproj`/`.xcworkspace` projects require either an existing SwiftPM layout or an external declarative `xtool.yml` + SwiftPM wrapper manifest (if feasible without modifying app source) OR must be honestly documented as blocked by an unsupported build system if Xcode-specific build phases/scripts/CocoaPods/Carthage/custom native build pipelines cannot be expressed cleanly externally.
  - Check whether `MacOSX.platform` / `MacOSX*.sdk` is present or excluded in the encrypted Xcode 27.2 store (`xtool sdk install --slim` targets `arm64-apple-ios`, `arm64-apple-ios-simulator`, `x86_64-apple-ios-simulator` by default — Agent 02 MUST verify empirically what `xtool` and the SDK store support for macOS on Ubuntu!).
  - Device Release IPA signing requires valid Apple signing credentials (unsigned/ad-hoc `.ipa` & `.dSYM` generation can still be evaluated independently of App Store signing).
  - Swift Macro host plugins (`CompilerPluginSupport`), CocoaPods, Tuist, Bazel, custom Xcode Build Phase shell scripts, CMake/Autotools iOS cross-builds, and Go `gomobile`/`wireguard-go` bridges require careful empirical evaluation.

### Runtime (`x86sim` + `metal2vulkan` + `ui-test-actions`)
- **Supported & verified:** ARM64 iOS 27.2 Simulator execution via dynamic ARM64->x86_64 JIT (`arm64jit`), Metal-over-Vulkan (`metal2vulkan` on Mesa Lavapipe), UIKit, SwiftUI, Skia/Compose Multiplatform, CoreAnimation, CoreGraphics, Foundation, URLSession, WebKit (`WKWebView`), Keychain, SQLite/CoreData/SwiftData (verify empirically), local networking (`lo` / sandboxed HTTP), `ui-test-actions` accessibility tree + touch/swipe/text/lifecycle control, 1x and 2x fidelity modes.
- **Known simulator/platform boundaries (distinguish from platform bugs!):**
  - Headless Linux VM/container simulator has no physical Apple hardware (camera sensor, Bluetooth/BLE radio, NFC, Secure Enclave, TrueDepth/FaceID hardware, Push Notification APNs entitlement server, App Store/StoreKit production).
  - `NetworkExtension` / `NEPacketTunnelProvider` VPN tunnels, File Provider system extensions, Home Screen Widgets, Live Activities, and App Intents require explicit empirical verification to separate genuine `x86sim` gaps from unavailable Apple entitlements/signing/hardware.
  - `199/285` Apple Simulator frameworks are present/wired in `x86sim` (check `otool`/`llvm-objdump` / dyld crash logs for any missing framework or unimplemented symbol).

## 5. Strict Read-Only Policy & Repository Isolation

- **NEVER modify** any target application repo, source code, app-owned build config, dependencies, `xtool`, `x86sim`, `metal2vulkan`, `ui-test-actions`, or Apple SDK/runtime.
- **ONLY write** inside `p2pKit/fb3cbgcbnf`, strictly scoped to your assigned paths:
  - Directory: `apps/<XX-slug>/` (manifests, test scripts, fixtures, checkpoint, `REPORT.md`)
  - Workflow: `.github/workflows/qualify-<XX-slug>.yml`
- **Git Branch Discipline (Prevents 14-Way Race Conditions):**
  - Each agent works in its own isolated local clone directory (`/root/.t3/scratch/2026-12-04-make-a-new-folder-in-4d03bfca/campaign/agent-<XX>/fb3cbgcbnf`) and pushes ONLY to its dedicated branch `agent-<XX>-<slug>` (NEVER force-push `main` or modify another agent's files!).
  - To trigger GitHub Actions workflows via `workflow_dispatch`: GitHub Actions requires workflow YAML files on `main` to dispatch via `workflow_dispatch` (or `push` trigger on `agent-<XX>-<slug>`!). Therefore, workflows SHOULD include `on: { workflow_dispatch: {}, push: { branches: ['agent-<XX>-<slug>'], paths: ['apps/<XX-slug>/**', '.github/workflows/qualify-<XX-slug>.yml'] } }` so each agent can trigger and iterate its own GitHub Actions runs directly on its isolated branch `agent-<XX>-<slug>` without touching `main` or colliding with any other agent!

## 6. Confirmed Platform Issue Filing Rubric (`https://github.com/p2pKit/fb3cbgcbnf/issues`)

Before opening ANY issue, verify ALL 6 criteria:
1. Reliably reproduced.
2. Relevant logs, crash reports, screenshots, and source paths inspected.
3. Application-side and test-harness errors ruled out.
4. Compared against platform baseline or minimal independent repro where feasible.
5. Responsible component (`xtool`, `x86sim`, `metal2vulkan`, `ui-test-actions`, etc.) identified with sufficient confidence.
6. Checked `gh issue list -R p2pKit/fb3cbgcbnf` — NO duplicate exists.

Every issue MUST include: Application name & exact revision, affected component & version, reproduction steps, expected vs actual behavior, GitHub Actions run links, sanitized evidence, root-cause findings, confidence level & severity, affected functionality, and blocking scope (build / launch / feature). NEVER implement fixes.
