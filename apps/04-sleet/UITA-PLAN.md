# Sleet — UI Test (ui-test-actions) Preparation Plan — NOT EXECUTED

**Status:** prepared, intentionally not implemented or run. No iOS artifact exists to drive, and an accessibility script aimed at screens with no iOS implementation would be a fabricated test. This is the executable specification to apply the moment the application owners publish an iOS target.

**Platform contract used:** `ui-test-actions` `eb4aa1116513de6228b23a599782a7a2c2e16f41` — accessibility-tree extraction, tap/swipe/text entry, lifecycle control; `x86sim` `0b82626e…` at `fidelity=1x` (`402x874`) and `fidelity=2x` (`804x1748`).

## Preconditions (all must hold before any run)

1. A buildable iOS target consumable by pinned `xtool` (SwiftPM manifest, or external `xtool.yml` around one) — **currently false**.
2. `QUALIFICATION_COMPONENT_AGE_IDENTITY`, `IOS_LINUX_GHCR_TOKEN`, `QUALIFICATION_COMPONENT_REGISTRY_REF` provisioned — **currently false**.
3. A signed-or-ad-hoc `.app` produced in Phase B and installed via `x86sim` — **not producible today**.

## Test matrix (capability IDs match `FEATURE-INVENTORY.md` §3)

| ID | Area | Steps | Assertions |
|---|---|---|---|
| T-01 | Launch | Cold launch; capture accessibility tree | Root screen renders; all navigation destinations exposed; no crash |
| T-02 | Lifecycle | Background → foreground; kill → relaunch | State survives; no duplicated navigation stack; no crash |
| T-03 | Overview | Cycle every selectable period; read indicators | Values track the selection; empty state renders with no data |
| T-04 | Permissions | Deny, then grant, camera permission | Denial path explained; grant path retries without app restart |
| T-05 | Single capture | Feed valid, unknown and malformed codes | Valid → accepted; unknown → creation flow; malformed → message, no crash |
| T-06 | Multi-capture | Enqueue duplicates and a large batch; finish early; interrupt with back | Duplicates suppressed; counters agree; completion state reachable |
| T-07 | Data maintenance | Create, rename (incl. empty/invalid input), delete via swipe | Validation messages; list refreshes; cancel leaves data intact |
| T-08 | Lists & export | Open a list; export PDF; open share sheet | PDF produced and non-empty; share sheet appears; cancel is safe |
| T-09 | Image composition | Single image; directory batch with mixed image/non-image files | Reported counts match inputs; failures reported, no crash |
| T-10 | External entry | Receive a shared spreadsheet; share own output | Inbound file adopted; outbound share sheet appears |
| T-11 | Persistence | Mutate, terminate, relaunch | Mutations persisted exactly once (no double-apply) |
| T-12 | Localisation | RTL locale rendering | Text not truncated; mirroring behaves per design |
| T-13 | Offline | Run with no network stack available | No network-dependent failure paths |
| T-14 | 2x fidelity | Repeat T-01/03/05 at `fidelity=2x` | Layout parity; no clipping; no crash |

## Harness shape when unblocked

```
x86sim boot <device> --fidelity {1x|2x}
x86sim install <App>.app
ui-test-actions run <suite> --accessibility-tree --junit-out results.xml
```

Per-test evidence retained in the private repo: accessibility tree snapshot, screenshot, console/os_log tail, JUnit XML. Only aggregated pass/fail counts and sanitized platform observations may be published.

## Simulation limits to classify correctly during a future run

Camera sensor, Bluetooth/NFC and Secure Enclave are unavailable on the headless simulator: capture tests must inject codes or synthetic frames and must not be reported as camera-hardware failures. Share-sheet behaviour depends on host services and must be verified empirically before being attributed to the platform.
