# 03 — Twafiq

Independent, strictly read-only iOS compatibility qualification on the pinned
Linux Apple toolchain (`xtool` / `x86sim` / `metal2vulkan` / `ui-test-actions`)
using standard free `ubuntu-24.04` GitHub-hosted runners.

- **Application:** Twafiq (`Apdelrahman1911/twafiq`, private, `ADMIN`)
- **Pinned source:** `1785d95b792aae529a5b9036edbe69ac833a11e3`
- **Execution repository:** the application's own repository, isolated branch
  `qualify/ios-linux-campaign` (per the campaign's in-repo execution policy)
- **Status:** **PARTIAL** — Phase A complete; Debug simulator build, install,
  launch, lifecycle and 10/10 stability cycles pass on the golden x86sim stack.
  Functional UITA coverage is partial (3–4/16; remaining failures are harness
  interaction/session issues on the slow 2-core runner, not app crashes), and
  Release/device builds remain incomplete on the private runner. See `REPORT.md`.

| Document | Contents |
|---|---|
| [`REPORT.md`](./REPORT.md) | Final verdicts, build/runtime/feature status, evidence index |
| [`CHECKPOINT.md`](./CHECKPOINT.md) | Phase-by-phase checkpoint and run links |
| [`PREREQUISITES.md`](./PREREQUISITES.md) | Exact secret/variable prerequisite and runbook |
| [`FEATURE-INVENTORY.md`](./FEATURE-INVENTORY.md) | Sanitized source, dependency and feature inventory |
| [`TEST-PLAN.md`](./TEST-PLAN.md) | Sanitized functional, lifecycle and performance coverage |
| [`manifests/xtool.yml`](./manifests/xtool.yml) | External `xtool` v2 build manifest |
| [`workflow/qualify-ios-linux-campaign.yml`](./workflow/qualify-ios-linux-campaign.yml) | Reference copy of the in-repo workflow |

No application source, private screenshot, accessibility tree, UI label dump,
secret value or user data is published here.
