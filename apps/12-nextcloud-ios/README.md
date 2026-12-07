# Agent 12 — Nextcloud for iOS

Independent, read-only qualification of **Nextcloud for iOS** (`nextcloud/ios`) on the pinned
Linux Apple build (`xtool`) and iOS simulator (`x86sim`) baseline.

- **Pinned app revision:** `3171ade58735a5e376f155e5bdc874d65bc27ea1`
- **Pinned platform:** xtool `4af76c88…`, x86sim `0b82626e…`, Xcode 27.2 `/ 27B52`, iOS 27.2 `24B8117`
- **Final report:** [`REPORT.md`](./REPORT.md)
- **Feature inventory:** [`INVENTORY.md`](./INVENTORY.md)
- **Build-system audit:** [`BUILD-AUDIT.md`](./BUILD-AUDIT.md)
- **Checkpoint:** [`CHECKPOINT.md`](./CHECKPOINT.md)

## Layout

| Path | Purpose |
|---|---|
| `audit_project.py` | Read-only parser/auditor for `Nextcloud.xcodeproj` and the pinned xtool source |
| `pbxproj.py` | Dependency-free OpenStep `project.pbxproj` reader |
| `prepare_build.py` | Generates the external xtool v2 manifest from the pinned target membership |
| `xtool.yml` | Generated Release manifest for the canonical `app-source/` layout |
| `run-qualification.sh` | Phase B entry point invoked by `campaign-14app-runner.yml` |
| `run-runtime.sh` | Phase C–E entry point: isolated server, x86sim boot, UITA, 1x/2x metrics |
| `uitest_nextcloud.py` | UITA feature journey (auth, files, uploads, previews, offline, File Provider) |
| `audit.json` / `AUDIT-SUMMARY.md` | Static evidence from the pinned checkout |
| `.github/workflows/qualify-12-nextcloud-ios.yml` | Public Phase A audit workflow |

## Running

Phase A (public, no secrets):

```bash
gh workflow run qualify-12-nextcloud-ios.yml -R p2pKit/fb3cbgcbnf --ref agent-12-nextcloud-ios
```

Phase B–E (centralized credentials, Ubuntu 24.04):

```bash
gh workflow run campaign-14app-runner.yml \
  -R ios-linux/ios-linux-qualification --ref main \
  -f agent_branch=agent-12-nextcloud-ios \
  -f app_slug=12-nextcloud-ios \
  -f script_relpath=apps/12-nextcloud-ios/run-qualification.sh \
  -f phase=build -f mode=both \
  -f provision_x86sim=true -f fetch_ios_runtime=false -f extract_macos_sdk=false
```

For runtime (after a simulator `.app` exists), dispatch with `phase=all` and
`fetch_ios_runtime=true`; `run-qualification.sh` rebuilds, then `run-runtime.sh` starts an
isolated `nextcloud:30-apache` container on `127.0.0.1:8080`, boots x86sim at 1x and 2x, and
drives the app through the pinned `ui-test-actions` revision.

No application source, project setting, dependency, xtool, x86sim or Apple SDK file is modified.
The only file added to the app checkout is Firebase's public mock `GoogleService-Info.plist`,
exactly as upstream CI does.
