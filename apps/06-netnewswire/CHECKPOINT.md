# Agent 06 — NetNewsWire · Checkpoint

**Status:** Phase A complete. **Phase B PASS.** **Phase C partial.** Phase D/E blocked by the first-launch notification-alert lifecycle in the pinned x86sim/UITA backend ([ios-linux/xtool#84](https://github.com/ios-linux/xtool/issues/84)).
**App revision:** `70d7fd2ff0be060d0dee5cc2a1caade89ada8827`
**Central branch:** `agent-06-netnewswire`

## Phase ledger

| Phase | State | Evidence |
|---|---|---|
| A — Source & feature inspection | ✅ complete | `SOURCE.md`, `FEATURES.md`; 162 Swift + 1 ObjC host sources, 18 packages / 20 products, 4 storyboards |
| A — External `xtool.yml` manifest | ✅ complete | `xtool.yml`, `xtool-device.yml`, `probe/`, staging scripts |
| A — Fixtures / UITA journey | ✅ complete | loopback RSS/Atom/HTML server, OPML, `uitests/run_uitests.py` |
| B — Debug simulator `.app` | ✅ PASS | 204 s, 49 MB |
| B — Release simulator `.app` | ✅ PASS | 210 s, 45 MB |
| B — ARM64 device `.ipa` + `.dSYM` | ✅ PASS | 284 s, 57 MB; IPA SHA-256 `17ddc5b1…` |
| B — Module unit tests | ⛔ not executable | xtool v2 does not emit XCTest bundles for x86sim; documented |
| C — Boot / install / cold launch | ✅ PASS (both 1x/2x) | x86sim home `seq: 4941`; first-run sidebar reached |
| C — Lifecycle after notification alert | ⛔ blocked | `alert.deny` does not dismiss `SBAlertItemWindow`; app cannot be re-foregrounded/relaunched. Issue #84 |
| D — Functional UI/RSS | ⚪ not completed | Blocked at #84 |
| E — Performance/stability 1x/2x | ⚪ not measured | No completed journey |

## Key runs

- Build PASS: https://github.com/ios-linux/ios-linux-qualification/actions/runs/47792218355
- Build + boot: https://github.com/ios-linux/ios-linux-qualification/actions/runs/47799146110
- Launch + first-run UI / alert block: https://github.com/ios-linux/ios-linux-qualification/actions/runs/47979886661

## Platform issues

- **#48** (`unroutable outlet` in `Main.storyboard`) — **fixed and verified**; comment posted.
- **#84** (SpringBoard notification alert cannot be dismissed / app cannot be re-foregrounded) — **open**, blocks Phase D/E.

## Build workarounds (harness only)

Swift Build dynamic products are stubs → static archives from target objects + `-all_load`; local `xcstringstool`; SDK `GENERATE_*_TEXT_BASED_STUBS=NO`; `rsvg-convert`; ObjC module maps; `iOS/UIKit Extensions` header path; no `InferIsolatedConformances`/`-warnings-as-errors` on the host compile (documented).

## Next action

Once #84 is fixed, re-run:

```bash
gh workflow run campaign-14app-runner.yml -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-06-netnewswire -f app_slug=06-netnewswire \
  -f script_relpath=apps/06-netnewswire/run-qualification.sh \
  -f phase=all -f mode=both -f provision_x86sim=true \
  -f fetch_ios_runtime=true -f extract_macos_sdk=false
```

The same script will then drive the local RSS feed, WebKit article, star/unread/search/theme/persistence journey and record 1x/2x metrics.
