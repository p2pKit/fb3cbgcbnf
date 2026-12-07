# Evidence — Agent 13 · Home Assistant for Apple Platforms

Every command below was run read-only on 2026-12-07 against the pinned checkout.
No build, test, simulator, or workflow was executed locally (policy: ZERO local
builds/tests/simulators). Items that could not be executed are marked **not run**
with the exact prerequisite, never with a guessed result.

---

## 1. Pinned inputs verified

```console
$ gh api repos/home-assistant/iOS --jq '{default_branch,license:.license.spdx_id,pushed_at,size,archived,private}'
{"archived":false,"default_branch":"main","license":"Apache-2.0","pushed_at":"2026-12-06T06:07:58Z","size":614416,"private":false}

$ gh api repos/home-assistant/iOS/commits/main --jq '{sha:.sha,date:.commit.committer.date}'
{"date":"2026-12-04T15:33:10Z","sha":"84edcaad60d8507ff41fc28b2f40649eeccb5d72"}

$ gh api repos/ios-linux/xtool/commits/4af76c8807293861beb9fe948b781477ec3d35bf --jq '.sha,.commit.committer.date'
4af76c8807293861beb9fe948b781477ec3d35bf
2026-12-06T10:40:19Z

$ gh api repos/ios-linux/x86sim/commits/0b82626e615b3f3547b6d52e8d2c9a41e78e8391 --jq '.sha,.commit.committer.date'
0b82626e615b3f3547b6d52e8d2c9a41e78e8391
2026-12-06T23:28:51Z
```

`ui-test-actions/ui-test-actions` and both image repositories are public; the
`qualification-*` packages are private (anonymous API access returns HTTP 403 for
package metadata, and the workflow uses `IOS_LINUX_GHCR_TOKEN`).

## 2. Checkout

```console
$ git clone --depth 1 --branch main https://github.com/home-assistant/iOS.git ha-ios
$ git -C ha-ios rev-parse HEAD
84edcaad60d8507ff41fc28b2f40649eeccb5d72
$ git -C ha-ios status --porcelain      # empty: unmodified
$ du -sh ha-ios
492M	ha-ios
```

No submodules, no `.gitmodules`, no LFS pointers in the compiled inputs.

## 3. Static build audit

```console
$ python3 apps/13-home-assistant-ios/scripts/build-audit.py \
    --repo ha-ios --expected-sha 84edcaad60d8507ff41fc28b2f40649eeccb5d72 \
    --out /tmp/opencode/agent13-audit
{
  "revision": "84edcaad60d8507ff41fc28b2f40649eeccb5d72",
  "revision_matches_expected": true,
  "target_count": 19,
  "swift_file_total": 2049,
  "swift_package_pin_count": 35,
  "test_swift_files": 1015
}
```

Full JSON/Markdown are produced by the `source-audit` job and attached to every
workflow run (`home-assistant-ios-source-audit`). Key facts:

| Fact | Value | Source of fact |
|---|---|---|
| Native targets | 19: 3 application, 8 app-extension, 3 framework, 3 unit-test, 1 UI-test, 1 bundle | `project.pbxproj` `PBXNativeTarget` |
| Schemes | 20 shared | `HomeAssistant.xcodeproj/xcshareddata/xcschemes/` |
| Remote package refs | 110, 95 product dependencies, 35 resolved pins | `project.pbxproj`, `Package.resolved` |
| Swift sources | 2 049 files / 264 359 lines (`Sources/`) | `build-audit.py` module scan |
| Test sources | 1 015 files / 154 455 lines (`Tests/`) | same |
| ObjC/C compiled inputs | 0 (three bridging headers only) | same |
| Script phases | 8, 5 with `alwaysOutOfDate = 1` | `PBXShellScriptBuildPhase` |
| Entitlement files | 7 | `Configuration/Entitlements/` |
| Asset catalogs | 7 | `*.xcassets` |
| Storyboards/xibs | 2 | `*.storyboard` |
| SwiftGen outputs | committed (`Sources/Shared/Resources/Swiftgen/`, `Sources/Shared/Assets/Assets.swift`) | `git ls-files` |

Line-level citations used in the report:

- `HomeAssistant.xcodeproj/project.pbxproj:4404` — `Run SwiftGen` phase.
- `HomeAssistant.xcodeproj/project.pbxproj:4422` — `env -u SDKROOT Tools/build_tool swiftgen`.
- `HomeAssistant.xcodeproj/project.pbxproj:4441` — `Enable Special Entitlements` (`alwaysOutOfDate`).
- `Configuration/Entitlements/activate_special_entitlements.sh:8` — `/usr/libexec/PlistBuddy` (macOS-only).
- `BuildTools/Package.swift:7` — `platforms: [.macOS(.v12)]`.
- `BuildTools/Package.swift:19` — `SwiftLintBinary-macos.artifactbundle.zip` binary target.
- `Sources/App/Frontend/WebView/WebViewController/WebViewController+WebViewSetup.swift:11-17` — the seven WKScriptMessage channels.
- `Sources/App/Resources/Info.plist:216-222` — `UIBackgroundModes` fetch/location/remote-notification/audio.
- `Sources/App/Accessibility/AccessibilityIdentifier.swift:9-40` — stable identifiers used by the UITA journey.
- `Tests/UI/E2EFlow.swift:186-330` — upstream onboarding/settings flow mirrored by the external journey.

## 4. External-manifest feasibility (exact toolchain statement)

```console
$ sed -n '199,226p' Sources/XToolSupport/OriginalHostBuildOperation.swift   # xtool@4af76c88 checkout
    private func resolveHostSources(
        host: PackSchema.OriginalHost,
        workingDir: URL
    ) throws -> (swift: [URL], objc: [URL]) {
        guard let explicit = host.sources, !explicit.isEmpty else {
            throw Console.Error(
                "xtool.yml (v2): explicit 'host.sources' are required for Linux compilation " +
                "(Xcode project phase discovery is not yet automatic for '\(host.project ?? "unknown")')."
            )
        }
```

`xtool.yml` v2 `host` models one executable (one `moduleName`, one `executableName`,
one `infoPath`, one entitlements file) with an explicit flat source list. It cannot
express 19 targets, per-target entitlements, extension embedding, a watchOS app, a
macOS Catalyst bridge, or 110 Swift package references. The external-manifest
verdict is therefore **not expressible**; see `manifest/README.md`.

## 5. Campaign credentials

At the start of Phase A, `p2pKit/fb3cbgcbnf` had no secrets; Phase B was therefore
executed on the authorized central runner, which held them. At 01:38Z the two
secrets were also provisioned in `p2pKit/fb3cbgcbnf`, together with a second
store digest in its registry variable:

```console
$ gh secret list -R p2pKit/fb3cbgcbnf
IOS_LINUX_GHCR_TOKEN                 2026-12-07T01:38:43Z
QUALIFICATION_COMPONENT_AGE_IDENTITY 2026-12-07T01:38:05Z

$ gh variable list -R p2pKit/fb3cbgcbnf
QUALIFICATION_COMPONENT_REGISTRY_REF  ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:c60cb98b…  2026-12-07T01:39:37Z
```

The authorized runner (`ios-linux/ios-linux-qualification`) still pins the
campaign baseline `…@sha256:af4642ca…`, which is what all Phase B runs used. The
second digest was not exercised; blocker 2 is independent of it.

## 6. Workflow validation performed locally

YAML syntax and job graph only (no execution):

```console
$ python3 -c "import yaml;d=yaml.safe_load(open('.github/workflows/qualify-13-home-assistant-ios.yml'));print(list(d['jobs']))"
['prerequisites', 'source-audit', 'build', 'unit-tests', 'runtime']
```

Also validated: `python3 -m py_compile` on the audit script and the UITA journey,
`bash -n` on `ha-isolated-instance.sh`, and `--dry-run` on the journey (prints the
step plan without a session).

## 7. Phase B — executed on the central runner

The campaign blocker was resolved by `ios-linux/ios-linux-qualification`
(`campaign-14app-runner.yml`), which provisions the pinned toolchain with its own
credentials and unsets them before running `run-qualification.sh`.

| Item | Status | Measured result |
|---|---|---|
| Toolchain provisioning, SDK install | ✅ executed | xcodebuild front end works; 19 targets / 20 schemes listed |
| Debug simulator, as configured | 🔴 failed (65) | current toolchain: `actool` asset-tag failure (run 47887505955); earlier: missing watchOS |
| Debug simulator, signing override | 🔴 failed (65) | same |
| Debug simulator, full SDK (no `--slim`) | 🔴 not possible | store has no `WatchOS.platform` (platform listings in `evidence/`) |
| `Shared-iOS` scheme (watch-free) | 🔴 failed (65) | 61-target graph + SPM compile OK, then `Run SwiftGen` → `no such module 'AppKit'` |
| `Extensions-Widgets` scheme | 🔴 failed (65) | watchOS graph error (pre-pruning toolchain) |
| watchOS pruning (`ab4f73675`) | ✅ verified | companion targets pruned, build advances past graph construction |
| `actool` asset tags | ✅ fixed | run 47904423614: two invocations, no `--compile is required`; issue #4 closed |
| `Run SwiftGen` (Codegen) | 🔴 failed | `no such module 'AppKit'` while building SwiftGen for the Linux host |
| Release simulator / device `.ipa`+`.dSYM` | ⚪ not reached | downstream of the same schemes |
| `Tests-Unit` | ⚪ not reached | builds `App`; same blocker |
| x86sim install/launch/lifecycle | ⚪ not run | no `.app` |
| Isolated Home Assistant + UITA journey | ⚪ not run | no `.app`; harness committed |
| 1x/2x performance | ⚪ not measured | no launchable process |

Run links and sanitized log excerpts: `evidence/2026-12-07/`. No substitute
artifact, stub app, or mocked result was produced for the unexecuted phases.
