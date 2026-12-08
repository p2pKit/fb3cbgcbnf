# CHECKPOINT — Agent 02: Mobile Release Kit (macOS on Ubuntu)

Last updated: 2026-12-08 (round 18) · branch `agent-02-mobile-release-kit` ·
overall verdict **PARTIAL**.

## 1. Pin and harness

| Item | Value |
| --- | --- |
| Application | `Apdelrahman1911/mobile-release-kit@d0e72a06e565d689967f8839e026d40764ea881b` (MIT, public) |
| Runner | `campaign-14app-runner.yml` @ `ios-linux/ios-linux-qualification` `main` (`1b55527` at round 15) |
| xtool | `4ce75f63` (PR #78, `xtool tauri bundle`) — earlier rounds used `4af76c88`, `8687ca425`, `eeb1eba1`, `d3a10c399`, `01c30fb46`, `f2b975aa7388`, `9944ec859ee5` |
| Store | encrypted Xcode 27.2 (27B52), `extract_macos_sdk=true`; `MacOSX.sdk` `macosx27.2` |
| Script | `apps/02-mobile-release-kit/run-qualification.sh` |
| Helpers | `verify-dmg.py` (UDIF/koly/CRC-32/blkx), `verify-codesign.py` (SuperBlob/CodeDirectory) |

## 2. Current capability matrix (all measured on `ubuntu-24.04`)

| Capability | State | Evidence |
| --- | --- | --- |
| Store contains macOS SDK | ✅ `MacOSX.platform`, `MacOSX.sdk`, 888 MB | §3.1, round 1 |
| `xtool sdk install --slim` exports macOS triples | ✅ `arm64-apple-macosx`, `x86_64-apple-macosx` | §3.1 |
| Rust `cargo check` for `aarch64-apple-darwin` | ✅ 0 errors | §3.2 |
| Objective-C compile against `MacOSX.sdk` | ✅ ARM64 Mach-O objects | §3.2 |
| Swift cross-compile to macOS | ✅ via bundle `swiftResourcesPath` | §3.2 |
| Rust **link** (Debug + Release) | ✅ with darwin-tools LLD 21 | §3.3, §3.3a |
| Rust macOS test binary | ✅ builds, cannot run on Linux | §3.3 |
| `xtool dev build --triple arm64-apple-macosx26.0` | ✅ `.app` with `Contents/MacOS` | §3.3b (#44) |
| `xtool sign` Mach-O / `.app` / `.dmg` | ✅ ad-hoc, PEM identity, hardened runtime, TSA | §3.6 |
| `xtool sign --verify` — certificate-backed `.app` | ✅ `no problems detected!` | §3.6 (PR #67) |
| `xtool sign --verify` — ad-hoc `.app` / Mach-O / iOS `.app` | ✅ exit 0 (structural) | §3.6 (PR #71) |
| `xtool sign --verify` — `.dmg` | ✅ exit 0 (UDIF-aware) | §3.6 (PR #71) |
| `xtool dmg` zero-root UDIF | ✅ koly + CRC-32 + blkx + `/Applications` symlink | §3.7 |
| **Real `Mobile Release Kit.app`** | ✅ assembled from the cross-compiled binary (`xtool tauri bundle`) | §3.8 |
| **Real `Mobile Release Kit.dmg`** | ✅ 239.5 MB, valid UDIF, app + `/Applications`, signs + verifies | §3.8 |
| App `.app` executable naming | ⚠️ wrong name without an override (`mrk-macos-xcode-setup`) | #80; workaround `--config mainBinaryName` |
| `.pkg` / notarization / stapling | ❌ macOS-only tools / Apple assets | §3.4 |
| Application's Tauri `.app` | ✅ on Ubuntu with the `#80` name override | §3.8 |
| Node desktop suite on Ubuntu | ✅ 2,633 pass / 0 fail / 1 skip | §5 |
| Python unit suite on Ubuntu | ⚠️ runs; not adjudicable outside the project harness | §5 |
| XCUITest / installed-app / Vault journeys | ❌ macOS-only | §5 |

## 3. Verdicts

| Dimension | Verdict |
| --- | --- |
| Build — compile | **PASS** |
| Build — link | **PASS** (Debug + Release, with darwin-tools LLD 21) |
| Build — package/sign (platform) | **PASS** — `.app`, signing (adhoc/PEM/hardened/TSA) and `.dmg` work and verify |
| Build — package/sign (this app) | **PARTIAL** — `.app` + `.dmg` assemble/sign/verify on Ubuntu (name override needed, #80); `.pkg`/notarization need macOS |
| Runtime | **N/A** (macOS-only assignment; binary not executable on Linux) |
| Automated tests | **PARTIAL** |
| **Overall** | **PARTIAL** |

## 4. Open items

1. **#80** — `xtool tauri bundle` takes the executable name from the first `[[bin]]` for multi-bin
   crates; auto-discovery fails. Workaround: external `--config` `{"mainBinaryName": "..."}`.
2. **#32** residual — clang `-fuse-ld=lld` resolves its own LLD 20; consumers still need
   `--ld-path`/`-B` (the wrapper itself is fixed and verified).
3. `.pkg` + notarization + Developer ID assets, and the app's Ruby/CPython store-runtime build,
   remain macOS/Apple-side.
4. Observations only: the Tauri bundler omits `CFBundleSupportedPlatforms`; `--p12` rejects an
   OpenSSL 3 default-encoded PKCS#12 ("incorrect password") while the PEM path works.

## 5. Closed items (verified fixed)

| Issue | Fix | Verified |
| --- | --- | --- |
| #32 host LLD 20 vs Xcode 27 stubs | runner wrapper + LLD 21 | round 8 |
| #33 `/usr/bin/derq` | xtool `8687ca425` | round 8 |
| #39 `Debug-iphoneos` product path | xtool `eeb1eba1` | round 10 |
| #44 iOS-shaped macOS bundle | xtool `d3a10c399` | round 11 |
| #70 ad-hoc / DMG `--verify` | xtool `9944ec859ee5` (PR #71) | round 16 |
| #78 general Tauri `.app`/`.dmg` bundler | xtool `4ce75f63` | rounds 17–18 (one naming defect: #80) |

## 6. Reproduction

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-02-mobile-release-kit \
  -f app_slug=02-mobile-release-kit \
  -f script_relpath=apps/02-mobile-release-kit/run-qualification.sh \
  -f phase=build -f mode=1x -f provision_x86sim=false \
  -f fetch_ios_runtime=false -f extract_macos_sdk=true
```

Evidence artifact: `campaign-02-mobile-release-kit-evidence` (7-day retention).
