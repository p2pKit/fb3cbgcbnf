# apps/08-firefox-ios — Firefox for iOS qualification

Read-only compatibility qualification of **Firefox for iOS** (`mozilla-mobile/firefox-ios`, MPL-2.0) at
**`8b3f186d830e52ffa9f2582f00f427d9dff06450`**, against the pinned baseline
(`xtool 4af76c88`, `x86sim 0b82626e`, `metal2vulkan e6a538c6b`, `ui-test-actions eb4aa111`, Xcode 27.2/27B52,
iOS runtime 24B8117) on free `ubuntu-24.04` GitHub-hosted runners.

No application source, build configuration, dependency, toolchain, SDK or runtime was modified.

## Result at a glance

| Verdict | Outcome |
| --- | --- |
| **Build** | **BLOCKED by four confirmed platform defects** (`ios-linux/xtool#24`, `#25`, `#26`, `#27`) plus two app-owned Xcode build phases. Empirically positive on this platform: `BrowserKit/WebEngine` cross-compiles (debug **and** release), the 229 MB Rust `MozillaRustComponents.xcframework` links, webpack emits all 11 user-script bundles, and Glean generates metrics. |
| **Runtime** | NOT RUN — no `.app` exists to install |
| **Feature** | NOT RUN — gated on runtime |
| **Overall** | **BLOCKED (build system)**, not a platform defect |

Full reasoning: [`REPORT.md`](./REPORT.md). Evidence: [`build-system-audit.md`](./build-system-audit.md).
Execution state and prerequisites: [`CHECKPOINT.md`](./CHECKPOINT.md).

## Contents

| File | Role |
| --- | --- |
| `REPORT.md` | Final deliverable: separate Build / Runtime / Feature verdicts + overall verdict |
| `CHECKPOINT.md` | Phase A checkpoint, pinned SHA, read-only compliance, exact secret prerequisite |
| `build-system-audit.md` | Every build blocker with source evidence and the attempt plan |
| `feature-inventory.md` | 14-area feature inventory mapped to fixtures and driver capabilities |
| `manifest.json` | Machine-readable pin, target/dependency inventory, strategy |
| `xtool.yml` | External Option A (v2 `host`) manifest — the best-effort attempt, documented as expected-to-fail |
| `fixtures/` | Controlled local HTTP fixtures (12 pages + attachment/redirect/cookie/slow/echo endpoints + service worker) |
| `tests/uita_suite.py` | Feature qualification through the accessibility tree |
| `tests/generic_webview_probe.py` | Address-field/WKWebView probe for any browser-like app (SampleBrowser path) |
| `run-qualification.sh` | The Phase B–E script executed by `campaign-14app-runner.yml` |
| `tests/perf_stability.py` | 1x/2x launch, navigation, snapshot-latency, memory and stability metrics |

## Running it

The workflow is on the agent branch so it can be dispatched without touching `main`:

```bash
gh workflow run qualify-08-firefox-ios.yml --ref agent-08-firefox-ios -R p2pKit/fb3cbgcbnf
```

Job graph:

```
preflight ──► build ──► runtime (only if a .app was produced)
                   └──► blocked  (records the runtime block in the run summary)
```

Artifacts: `ffios-build-evidence` (attempt logs A–E, `.app` if any) and, when runtime runs,
`ffios-runtime-evidence` (lifecycle captures, UITA results/screenshots, 1x/2x metrics, device collects).

### Fixtures locally

```bash
python3 apps/08-firefox-ios/fixtures/serve_fixtures.py --host 0.0.0.0 --port 8765
# FIXTURE_SERVER_READY http://127.0.0.1:8765
```

Pages: `index`, `js`, `webkit`, `nav`/`nav-b`, `cookies`, `tabs`/`tabs-dest`, `download`, `private`,
`permissions`, `accessibility`. Every page renders `PASS/FAIL <name> :: <detail>` lines and a
`FIXTURE-READY <n>` marker so results are readable from the accessibility tree alone.

## Prerequisite

`IOS_LINUX_GHCR_TOKEN` (`read:packages` on `ios-linux`) and `QUALIFICATION_COMPONENT_AGE_IDENTITY` (age key for the
Xcode 27.2 store) must exist in `p2pKit/fb3cbgcbnf`. Verified absent on 2026-12-07 — see `CHECKPOINT.md` §5.
