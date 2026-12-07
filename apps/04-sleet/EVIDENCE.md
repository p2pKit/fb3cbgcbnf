# Sleet — Sanitized Run Evidence

Run coordinates (private repository; links resolve only for authorized accounts):

- Repository: `Apdelrahman1911/sleet` (private)
- Branch: `qualify/ios-linux-campaign`
- Workflow: `qualify-ios-linux-campaign`
- Run: https://github.com/Apdelrahman1911/sleet/actions/runs/47722728310
- Trigger: `push` of workflow commit `ce6562c65067181989f8882908eacc49d468240c` (tree under test remains `80274d1d9454c5e273b4f553349e490abb0de7b8`)
- Created `2026-12-07T00:29:26Z`, finished `2026-12-07T00:33:23Z` (3 m 57 s)
- Runner: `ubuntu-24.04` (GitHub-hosted, free tier), all jobs `conclusion=success`

## Job 1 — iOS target evidence scan (9 s)

```
commit=ce6562c65067181989f8882908eacc49d468240c
describe=v1.1.1-1-gce6562c
files scanned (excluding VCS/build dirs): 136
Gradle modules: :app
iOS build target present: False
CONFIRMED: repository contains no iOS build inputs.
```

Indicator classes, all measured as `0` matches:

```
swift_source_files, xcode_projects, xcode_workspaces, swiftpm_manifests,
swiftpm_resolved, apple_ui_resources, info_plists, cocoapods_manifests,
carthage_manifests, ios_app_directories
gradle tokens: kotlin_multiplatform_plugin, kotlin_native_ios_targets,
compose_multiplatform, xcode_framework_embed_task, cocoapods_gradle_integration
```

Declared Gradle plugin ids resolved from the version catalog: `libs.plugins.android.application`, `libs.plugins.jetbrains.kotlin.android` (no multiplatform/compose plugin).

Artifact `ios-target-evidence`: 1 415 bytes, sha256 `524c8f42f8ef7a6f5517661f08389b97f2199e88d3a81de48335c9a40abe5228`.

## Job 2 — Pinned toolchain prerequisite probe (8 s)

```
secret_QUALIFICATION_COMPONENT_AGE_IDENTITY=no
secret_IOS_LINUX_GHCR_TOKEN=no
var_QUALIFICATION_COMPONENT_REGISTRY_REF=no
anonymous_manifest_http_status=401
probe=skipped
reason=IOS_LINUX_GHCR_TOKEN not provisioned in this repository
expected_entry_point=xtool build (requires Package.swift or xtool.yml)
```

Interpretation: the pinned OCI images are private and require credentials (HTTP 401 anonymous). The `xtool build` path was not exercised — with no SwiftPM manifest and no `xtool.yml` there is no build description to hand the pinned toolchain, and creating one would mean authoring an application.

Artifact `toolchain-probe`: 666 bytes, sha256 `ce01f4938d34a32b804053023222a8b25b05a920962c39b2f57e834cbbfc5314`.

## Job 3 — Native Android corroboration (3 m 43 s, out of iOS scope)

```
BUILD SUCCESSFUL in 3m 33s
gradle_exit_code=0
apk_present=yes
unit_test_suites=3
unit_test_tests=41
unit_test_failures=0
unit_test_errors=0
unit_test_skipped=0
```

Interpretation: the application's own supported toolchain (Android) builds and its JVM suite passes on the same free `ubuntu-24.04` runner. This isolates the iOS blocker to *missing platform target*, not to broken application code, and rules out any claim that a toolchain failure caused the outcome.

## Not measured (deliberately, no fabrication)

`x86sim` boot, `.app` install, launch, accessibility-tree extraction, cold/warm launch, kill/relaunch, background/foreground, persistence, UI interaction coverage, 1x/2x fidelity, FPS, launch latency, CPU, RAM, stability. None of these were run because no iOS artifact exists.

## Secret hygiene

No secret values were read, printed, or transferred. Only presence booleans (`yes`/`no`) were emitted. No application source, symbols, or private strings were copied out of the private repository; the private run's log lines quoted above are platform-side status output only.
