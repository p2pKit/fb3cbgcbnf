# 03 — Twafiq: prerequisite and execution runbook

## Exact prerequisite (blocking)

The pinned qualification workflow runs **inside `Apdelrahman1911/twafiq`** on the
isolated branch `qualify/ios-linux-campaign`. That repository currently has **no
Actions secrets and no Actions variables** (verified with the GitHub API:
`total_count = 0`). The following must be provisioned there:

| Name | Kind | Required | Purpose |
|---|---|---|---|
| `QUALIFICATION_COMPONENT_AGE_IDENTITY` | secret | **yes** | age identity that decrypts the pinned Xcode 27.2 OCI component |
| `IOS_LINUX_GHCR_TOKEN` | secret | **yes** | token with `read:packages` on `ios-linux` for `qualification-xtool-ci`, `qualification-x86sim-ci`, and `qualification-xcode-*` |
| `QUALIFICATION_COMPONENT_REGISTRY_REF` | variable | no | pinned Xcode OCI digest; the workflow falls back to the public pinned digest when absent |

Set them without putting values in a command line or log:

```bash
gh secret set QUALIFICATION_COMPONENT_AGE_IDENTITY -R Apdelrahman1911/twafiq
gh secret set IOS_LINUX_GHCR_TOKEN -R Apdelrahman1911/twafiq
# Optional; the pinned default is used when absent.
gh variable set QUALIFICATION_COMPONENT_REGISTRY_REF -R Apdelrahman1911/twafiq \
  --body 'ghcr.io/ios-linux/qualification-xcode-27.2-27b52-arm64@sha256:af4642caeb1be13b762374ab3b22caf4a01fc36baa21480a323e694ac162b74c'
```

The workflow reads the secrets only into step environments, never prints them,
and reports presence as `yes`/`no`.

## Execution

```bash
# Probe (default; also runs on every push to the qualification branch)
gh workflow run qualify-ios-linux-campaign.yml -R Apdelrahman1911/twafiq \
  --ref qualify/ios-linux-campaign -f mode=probe

# Build the Debug/Release simulator .app and the arm64 iPhoneOS Release .ipa/.dSYM
gh workflow run qualify-ios-linux-campaign.yml -R Apdelrahman1911/twafiq \
  --ref qualify/ios-linux-campaign -f mode=build

# Full acceptance and performance at 1x and 2x
gh workflow run qualify-ios-linux-campaign.yml -R Apdelrahman1911/twafiq \
  --ref qualify/ios-linux-campaign -f mode=full
```

## What each mode does

| Mode | Jobs |
|---|---|
| `probe` | `preflight`, secret-free `host-tests` (Kotlin/JVM + Android host tests + debug APK) |
| `build` | probe jobs + Debug/Release simulator builds + unsigned arm64 Release IPA/dSYM |
| `full` | build jobs + Kotlin/Native tests in the guest + install/launch/lifecycle/AX + functional suite + performance/stability at `1x` and `2x` |

## Source-integrity guard

Before any Apple SDK is decrypted, `build-ios.sh` asserts:

```bash
git diff --quiet "$APP_SOURCE_COMMIT" -- . ':(exclude).qualification' ':(exclude).github'
```

The pinned commit is `1785d95b792aae529a5b9036edbe69ac833a11e3`. Only
`.qualification/**` and `.github/workflows/qualify-ios-linux-campaign.yml` may
differ. The manifest is copied to `xtool.yml` at build time (untracked). No app
source, Gradle file, dependency, or SDK is modified.

## Runner capacity (current blocker)

The private repository's free `ubuntu-24.04` runner provides **2 vCPU / 8 GB RAM**.
The disk limit is solved by a qualification-only cleanup step (36 GB free; the
runtime downloads, decrypts and unpacks). The remaining limit is CPU/RAM:

- **4 vCPU / ≥16 GB RAM** for Release/device Kotlin/Native linking and simulator
  JIT/AOT boot (on 2 vCPU / 8 GB the link receives a runner shutdown, JIT boot
  does not reach home within 40 minutes, and AOT does not finish within 45).
- **≥36 GB free disk** (already achieved).

A standard public-repo 4 vCPU/16 GB runner satisfies both, but the private source
must not run in a public repository. A larger private runner or an explicitly
approved private-execution lane is required. This is not an app or platform
defect.

## Confidentiality

Job artifacts (screenshots, accessibility trees, UI labels, private data) stay in
`Apdelrahman1911/twafiq`. Only sanitized verdicts and platform findings go to
`p2pKit/fb3cbgcbnf`.
