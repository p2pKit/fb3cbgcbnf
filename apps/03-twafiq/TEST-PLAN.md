# 03 — Twafiq: functional test plan (sanitized)

The executable suite lives only in the private repository
(`.qualification/ui/twafiq_suite.py`) because it necessarily contains the app's
user-visible Arabic labels. This document lists the sanitized coverage.

## Phase C — install and lifecycle

- Cold install of the Debug simulator `.app`; installed-state verification.
- Cold launch to the first accessible screen; process/state recorded.
- Warm launch from the background; kill + relaunch.
- Background/foreground transition; foreground ownership verified.
- Persistence across relaunch: database and backup files present, records and
  notes still rendered.
- Accessibility tree snapshots at each stage; `ax-audit` report.

## Phase D — functional UI (each case independent)

| Group | Cases |
|---|---|
| Navigation | four top-level tabs; independent stacks; detail → back |
| People | empty state; create person #1 and #2 (all required fields, option pickers, Arabic text and phone digits); permanent numbering; search by name; filter by gender; clear filters |
| Person profile | edit name; add note; archive/restore note; change status; archive person; archived filter; restore person |
| Matching | recommendations appear for a compatible pair; open recommendation; start follow-up case; change stage; set participant decision; add case note; cases tab |
| Settings | switch matching mode to percentage and back; minimum threshold; toggle field visibility and matching participation; add/rename/disable an option; create backup; restore latest backup |
| Lifecycle | background/foreground; terminate/relaunch with data intact |
| Appearance | light and dark appearance captures |

Failure handling: a failing case records a screenshot and an accessibility tree,
then the suite continues. The job fails only after all cases have run.

## Phase E — performance and stability (1x and 2x)

- Install wall time; install-to-first-accessibility-tree.
- Five cold and five warm launch-to-ready samples.
- Three delivered-FPS samples on an idle screen after interaction.
- Tab-tap latency samples.
- Process CPU/RAM after interaction.
- Ten launch/terminate cycles with per-cycle readiness.
- Host limits, simulator capture and app log for the run.

Metrics are reported as raw values; no thresholds are asserted unless the
campaign baseline defines one.

## Out of scope / not applicable

The shipped app has no network client, no permissions, no accounts, no hardware
sensors, no push, no StoreKit, no widgets/extensions, and no App Intents. Those
lanes are recorded as not applicable rather than failures.
