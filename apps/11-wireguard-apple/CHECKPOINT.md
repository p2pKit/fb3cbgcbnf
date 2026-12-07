# Checkpoint — WireGuard for Apple Platforms (Agent 11)

State at the end of Phase A / start of Phase B. Everything below was executed or read; nothing
was built and nothing in the application repository was modified.

## 1. Environment and pins

| Item | Value | Verified by |
|---|---|---|
| Local agent dir | `/root/.t3/scratch/2026-12-04-make-a-new-folder-in-4d03bfca/campaign/agent-11-wireguard-apple/` | — |
| Central repo | `p2pKit/fb3cbgcbnf`, branch `agent-11-wireguard-apple` | `git checkout -b` |
| App checkout | `wg-src/` @ `2fec12a6e1f6e3460b6ee483aa00ad29cddadab1` | `git rev-parse HEAD` |
| xtool | `ghcr.io/ios-linux/qualification-xtool-ci@sha256:e9eaeab0…4986` / rev `4af76c88…` | pin recorded in workflow env |
| x86sim | `ghcr.io/ios-linux/qualification-x86sim-ci@sha256:2cd682e3…cd0f` / rev `0b82626e6…` | pin recorded in workflow env |
| ui-test-actions | `eb4aa1116513de6228b23a599782a7a2c2e16f41` | pin recorded in workflow env |
| Xcode SDK | `27.2 / 27B52` (`vars.QUALIFICATION_COMPONENT_REGISTRY_REF`) | variable exists in repo |
| iOS Sim runtime | `24B8117` | pinned in workflow env |

## 2. Repository secrets — the blocking prerequisite

```
$ gh secret list -R p2pKit/fb3cbgcbnf --json name
[]
$ gh variable list -R p2pKit/fb3cbgcbnf
QUALIFICATION_COMPONENT_REGISTRY_REF  ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642ca… 2026-12-07T00:15:10Z
```

Both required secrets are **absent**:

| Secret | Purpose | State |
|---|---|---|
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` | age identity for the encrypted Xcode 27.2 OCI package | missing |
| `IOS_LINUX_GHCR_TOKEN` | `read:packages` on org `ios-linux` for the private xtool/x86sim/Xcode images | missing |

Independent confirmation that the images really are private and cannot be substituted:

```
$ curl -s "https://ghcr.io/token?scope=repository:ios-linux/qualification-xtool-ci:pull&service=ghcr.io"
HTTP 401 {"errors":[{"code":"UNAUTHORIZED",...}]}          # anonymous
$ curl -H "Authorization: Bearer <local gh token>" "https://ghcr.io/token?scope=…"
HTTP 401                                                    # token has no read:packages on ios-linux
$ …/manifests/sha256:e9eaeab0…  -> HTTP 403 {"errors":[{"code":"DENIED","message":"invalid token"}]}
```

Consequence: **no `xtool`, no `x86sim`, no iOS SDK** can be obtained in this environment, so no
Phase B build, Phase C launch, Phase D UI run or Phase E measurement can be executed. Per the
assignment's fallback clause, all Phase A work, the Go/SwiftPM/entitlement audit, the workflow,
manifest and test scripts are complete and pushed, and the secret prerequisite is reported.

## 3. Static audit result (executed, no build)

`scripts/static-audit.py` run against the pristine checkout and the external manifest:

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
static audit: PASS
```

Additional tooling validation performed locally (no product build):

* workflow parsed by Ruby YAML and linted by `actionlint 1.7.7` → 0 findings;
* `bash -n` on `scripts/build-go-bridge.sh`;
* `python3 -m py_compile` on `scripts/qualify-ui.py`, `scripts/perf-probe.py`, `scripts/static-audit.py`;
* `xtool.yml` schema cross-checked against the pinned `PackSchema`/`PackSchemaBase` decoder
  (`Sources/PackLib/PackSchema.swift` at rev `4af76c88`): v2 requires `product` + `host.sources`
  with at least one `.swift`/`.m`/`.mm`/`.c` entry, `bundleID` xor `orgID`, and
  `host.appIcon` only alongside `host.assetCatalogs` — all satisfied.

## 4. Artefacts produced

| Path | Content |
|---|---|
| `apps/11-wireguard-apple/INVENTORY.md` | pinned-commit feature/source inventory, entitlement map, simulator-boundary classification |
| `apps/11-wireguard-apple/xtool.yml` | external declarative manifest (xtool v2 original-host) reproducing the `WireGuardiOS` target: 63 compile inputs, bridging header, resources, plist/entitlements overrides, `-lwg-go` |
| `apps/11-wireguard-apple/scripts/build-go-bridge.sh` | Linux cross-compile of the wireguard-go c-archive (replaces the macOS-shaped Makefile + `PBXLegacyTarget`) |
| `apps/11-wireguard-apple/scripts/static-audit.py` | the checks above, re-runnable in CI |
| `apps/11-wireguard-apple/scripts/qualify-ui.py` | one UI/lifecycle suite, two drivers: `x86sim` CLI and `uita` session (`ui_sdk`) |
| `apps/11-wireguard-apple/scripts/perf-probe.py` | launch / snapshot / tap / memory sampling for 1x and 2x |
| ~~`.github/workflows/qualify-11-wireguard-apple.yml`~~ | **removed**: the repo-local workflow only existed for the pre-central-runner phase (it could only report the missing secrets). Phase B–E now run through `ios-linux/ios-linux-qualification` → `campaign-14app-runner.yml`, which owns the credentials; see `REPORT.md` §9. |

## 4b. Post-checkpoint: Phases B–E were executed (2026-12-07)

The central runner (`ios-linux/ios-linux-qualification`) resolved the secret blocker; the full
pipeline then ran. Results are in `REPORT.md`; the short version:

* static manifest audit **8/8**; `wireguard-go` c-archive cross-compiled for `ios/arm64` and
  `ios-simulator/arm64` on Linux; Debug/Release `.app`, device `.ipa`, `.dSYM` all produced.
* simulator boot, install and launch succeeded; the app then traps in
  `UIKitCore ___UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption` (iOS 27 SDK's
  mandatory UIScene lifecycle, Apple TN3187) — an application incompatibility, reproduced by the
  platform faithfully and captured with an LLDB backtrace.
* three platform issues were filed/confirmed: `p2pKit/fb3cbgcbnf#2` (ibtool storyboard subsets),
  `#3` (`aot update` exit status breaking `x86sim-ci.sh prepare`), and a confirming comment with
  root cause on `ios-linux/xtool#26`.

## 5. Deterministic pipeline (as executed by `campaign-14app-runner.yml`)

```
preflight  → detects both secrets
qualify    → oras/pins → swift 6.4.3 + llvm 20 → x86sim sources @ pin
           → provision-baseline.sh (xtool + x86sim + actool)
           → receive-xcode-registry.sh → xtool sdk install --slim
           → clone app @ 2fec12a6 → static-audit
           → build-go-bridge.sh (sim arm64) → xtool dev build (Debug, Release)
           → build-go-bridge.sh (device arm64) → xtool dev build --ipa + dSYM
           → SwiftPM evaluation (dump-package + swift build --swift-sdk)
           → ringlogger C harness (repo's only test)
           → x86sim-ci prepare/boot → install → qualify-ui.py (1x, 2x) → perf-probe (1x, 2x)
           → collect + upload evidence → wipe decrypted store
```

## 6. Nothing was modified upstream

`git -C wg-src status --porcelain` is empty; the only file added to the app tree at build time is
`xtool.yml` (untracked, copied by the workflow) plus generated artefacts under the app's own
`build/` and `xtool/` directories, which are covered by its `.gitignore`.
