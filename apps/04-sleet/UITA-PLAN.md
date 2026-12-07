# Sleet — UI Test (ui-test-actions) Preparation Plan — NOT EXECUTED

**Status:** prepared, intentionally not implemented or run. No iOS artifact exists to drive, and writing an accessibility-driven script against screens that have no iOS implementation would be a fabricated test. This plan is the executable specification to apply the moment the application owners publish an iOS target.

**Platform contract used:** `ui-test-actions` `eb4aa1116513de6228b23a599782a7a2c2e16f41` — accessibility-tree extraction, tap/swipe/text entry, lifecycle control; `x86sim` `0b82626e…` at `fidelity=1x` (`402x874`) and `fidelity=2x` (`804x1748`).

## Preconditions (all must hold before any run)

1. Repository contains a buildable iOS target consumable by pinned `xtool` (SwiftPM manifest, or external `xtool.yml` around one) — **currently false**.
2. `QUALIFICATION_COMPONENT_AGE_IDENTITY`, `IOS_LINUX_GHCR_TOKEN`, `QUALIFICATION_COMPONENT_REGISTRY_REF` provisioned — **currently false**.
3. A signed-or-ad-hoc `.app` produced in Phase B and installed via `x86sim` — **not producible today**.

## Test matrix (maps 1:1 to `FEATURE-INVENTORY.md`)

| ID | Area | Steps | Assertions |
|---|---|---|---|
| T-01 | Launch | Cold launch; capture accessibility tree | Root screen renders; 4 navigation destinations exposed; no crash |
| T-02 | Lifecycle | Background → foreground; kill → relaunch | State survives; no duplicate navigation stack; no crash |
| T-03 | Home overview | Switch month across all school months; read progress per level | Values change per month; empty state renders when no data |
| T-04 | Permissions | Deny then grant camera permission | Explicit denial path shown; grant path retries scan without restart |
| T-05 | Single scan | Scan one valid code; scan unknown code; scan malformed code | Valid → recorded; unknown → add-student flow; malformed → error message, no crash |
| T-06 | Multi-scan | Enqueue duplicates and >10 codes; finish early; interrupt with back | Duplicates suppressed; counters agree; completion state reachable |
| T-07 | Register edit | Add, rename (incl. empty/invalid input), delete via swipe | Validation messages; list refreshes; cancel leaves data intact |
| T-08 | Lists & export | Open per-slot list; export PDF; open share sheet | PDF produced and non-empty; share sheet appears; cancel is safe |
| T-09 | Card generation | Single image; directory batch with mixed image/non-image files | Counts reported match inputs; failures reported, no crash |
| T-10 | External entry | Receive shared spreadsheet; share own workbook | Inbound file adopted; outbound share sheet appears |
| T-11 | Persistence | Mutate, terminate, relaunch | Mutations persisted exactly once (no double-apply) |
| T-12 | Localisation | Arabic content and RTL layout | Text not truncated; RTL mirroring per design |
| T-13 | Offline | Airplane-mode equivalent (no network stack declared) | No network-dependent failure paths |
| T-14 | 2x fidelity | Repeat T-01/03/05 at `fidelity=2x` | Layout parity; no clipping; no crash |

## Harness shape when unblocked

```
x86sim boot <device> --fidelity {1x|2x}
x86sim install <App>.app
ui-test-actions run <suite> --accessibility-tree --junit-out results.xml
```

Per-test evidence to retain in the private repo: accessibility tree snapshot, screenshot, console/os_log tail, JUnit XML. Only aggregated pass/fail counts and sanitized platform observations may be published.

## Known simulation limits to classify correctly during a future run

Camera sensor and Bluetooth/NFC/Secure Enclave are unavailable on the headless simulator; any scan-flow test must feed synthetic frames or injected codes and must not be reported as a camera-hardware failure. Share-sheet behaviour depends on host services and must be verified empirically before being attributed to the platform.
