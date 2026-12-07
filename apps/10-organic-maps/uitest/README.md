# UITA journey for Organic Maps (iOS)

`qualify_organic_maps.py` drives a live `ui-test-actions` session over its authenticated
HTTP/1.1 API. It is the Phase D script referenced by
`.github/workflows/qualify-10-organic-maps.yml`.

## What it covers

| Step | Command | Required | Notes |
|---|---|---|---|
| session + capabilities | `GET /v2/capabilities` | no | recorded for driver evidence |
| launch | `app.launch` (`app.organicmaps.debug`) | **yes** | 60 s readiness |
| first map frame | `tree.snapshot` + `GET /v1/screenshot` | **yes** | waits up to 90 s for the Search control |
| pan | `pointer.swipe` | **yes** | centre-up |
| pinch zoom | `pointer.pinch` | **yes** | pinch-out |
| rotate | capability probe | no | UITA has no two-finger rotate; Organic Maps uses `UIRotationGestureRecognizer` |
| search | `element.click` + `text.insert("Vienna")` | no | skipped if the control is absent |
| routing | `element.click` on Route/Directions | no | requires a downloaded region |
| final screenshot | `GET /v1/screenshot` | no | |

Required-step failures produce exit code 1. Optional steps that are absent are recorded, not
treated as failures, because the UI label set depends on the downloaded map state.

## Prerequisites

1. A booted `x86sim` device with the app installed:
   `x86sim install OrganicMaps.app`
2. Simulated location (the assignment asks for it):
   `x86sim location set 48.8584,2.2945`
3. A UITA session started with `ios-backend: x86sim` and `app-ids: app.organicmaps.debug`, e.g.
   `uses: ui-test-actions/ui-test-actions@eb4aa1116513de6228b23a599782a7a2c2e16f41`.
4. `UITA_URL` and `UITA_TOKEN` exported from the published connection; never echo the token.

## Run

```sh
UITA_URL=... UITA_TOKEN=... OM_EVIDENCE=evidence/runtime/uitest \
  python3 apps/10-organic-maps/uitest/qualify_organic_maps.py
```

Outputs `journey.json`, six PNGs and a per-step JSON line stream.

## Why it did not run in this campaign

The pinned baseline's secrets were absent, so Phase B produced no `.app` (see `../REPORT.md`).
The script is complete and syntax-checked (`python3 -m py_compile`), but executing it without a real
Organic Maps binary would test a stub, which the read-only qualification contract forbids.

`measure_modes.py` likewise only summarises artifacts that exist; it reports
`insufficient-evidence` rather than inventing FPS or launch numbers.
