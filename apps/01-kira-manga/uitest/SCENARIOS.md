# Kira Manga — Phase C/D/E test plan (deterministic scenarios)

Companion to `kira_suite.py`. Every scenario names the observable assertion; nothing here is
satisfied by "the app looked fine". Selectors are English labels from the application's own
`ui/src/commonMain/composeResources/values*/strings*.xml` catalogs.

## Phase C — install, launch, initial screen

| Step | Command / action | Assertion |
|---|---|---|
| C1 | `x86sim device create --model "iPhone 17 Pro" --ios 24B8117 kira` | device created on the pinned runtime |
| C2 | `x86sim fidelity kira fast` (1x) / `x86sim fidelity kira high` (2x) | fidelity mode recorded in evidence |
| C3 | `x86sim start kira --wait 180` | guest boots |
| C4 | `x86sim install Kira.app` | exit 0; `x86sim listapps --json` contains `me.manga.kira.debug` |
| C5 | `x86sim launch --console me.manga.kira.debug` → UITA session | process running; AX tree has ≥1 app-owned visible node |
| C6 | UITA `app.status` / cold restart | fresh PID after terminate+launch |
| C7 | home button → `app.status` → relaunch | app returns to running with state restored |
| C8 | `x86sim app-state me.manga.kira.debug` | exit code 0; reports foreground/background |
| C9 | `x86sim logs me.manga.kira.debug` | no `SIGSEGV`/`SIGABRT`/unimplemented-symbol crash in the session |

A cold/warm launch is only `PASS` when an app-owned screen is in the AX tree; a SpringBoard frame is a
`FAIL` of the launch case, not of the app.

## Phase D — functional matrix

Journeys run in this order (each restarts cleanly on failure of a *setup* step, never on assertion):

1. `startup` — first screen ∈ {Welcome, Get Started, Home, Library}; PID receipt.
2. `onboarding` — Get Started → "Choose Your Theme" → Dark Mode → Continue → "Start Reading".
3. `theme` — Dark vs Light frames differ (SHA-256), survives relaunch.
4. `activation_invalid` — pasted invalid link yields visible invalid-link feedback and does not reach Home.
5. `activation_valid` — **blocked without a campaign-issued link**; with one, Home must appear in 90 s.
6. `home_feed` / `search` / `details` / `reader` / `download` — **content journeys**, each requiring #5.
   Reader step additionally asserts a page-surface node within 120 s and that a vertical swipe keeps the
   app foregrounded (no crash, no SpringBoard).
7. `library` — visible nodes with the empty-state or rows.
8. `statistics` — screen renders after navigation.
9. `settings` — all four section headers (`General`, `Downloads`, `Navigation`, `Other`).
10. `settings_persistence` — a switch flips and the new value survives terminate+launch.
11. `language_rtl` — Arabic selected; Arabic labels observable afterwards.
12. `rotation` — `device.rotate left` reports `verified: true`, viewport flips, frame differs.
13. `lifecycle` — background → foreground returns to running; cold restart time recorded.
14. `persistence` — first-run wizard does not reappear.
15. `latency` — five tap→AX round trips; p50/max recorded (not asserted; reported).

Statuses: `passed`, `failed`, `blocked`, `simulator-prerequisite-missing` (declared gap, e.g. no
activation link), `verification-error` (harness/session problem — never silently a pass).

## Phase E — performance and stability

| Metric | Instrument | Note |
|---|---|---|
| cold/warm launch | `app.launch`/`app.status` wall clock + `x86sim app-state` | ms, 3 samples |
| install time | `x86sim install` wall clock | ms |
| tap→AX latency p50/p95/p99 | `latency` journey (5 samples) | AX round trip, upper bound of UI latency |
| keyboard latency | `text.insert` + one `keyboard.press` round trip | ms |
| unique visible FPS | `scripts/qualification/compose-frame-check.py` (SIMFB) | requires frame subscription; 1x and 2x |
| framebuffer publish rate | SIMFB protocol stats | frames/s over a 10 s idle window |
| frame latency p50/p95/p99 | frame-check samples | 1x and 2x |
| CPU/RSS | `x86sim` device process stats after 60 s idle | % and MiB |
| crash/freeze | `x86sim logs` + `app-state` every 30 s over the soak | 0 crashes expected |
| rendering/accessibility reliability | 100 consecutive `tree.snapshot` calls | no `driver_timeout`, node count stable ±10 % |

Fidelity: `1x` = `402x874 @ scale 1` (Fast CI), `2x` = `804x1748 @ scale 2` (Quality). Both use
`LP_NUM_THREADS=2`, `X86SIM_OS_LOG=none`.

## Evidence layout (uploaded, sanitized)

```
build/          build-receipt.json, xtool-receipt.json, gradle link log (no tokens)
runtime/        install.json, launch.json, app-state.jsonl, logs/
uitest/         kira-report.json, summary.json, screens/*.png, ax-tree.json
perf/           frame-check-1x.json, frame-check-2x.json, latency.json
```

No activation link, device token, signing material, or third-party page content is uploaded; the
suite records only counts, labels, timings and hashes.
