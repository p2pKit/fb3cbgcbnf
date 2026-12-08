# Organic Maps — empirical run summary

- revision: `389c466cf6c90d229cf2256b011a822fe6f36cee`
- xtool SwiftPM probe: **yes**
- Organic Maps build: **FAILED**; app present: **yes**
- `metal` binary in Xcode store: **no**

| Stage | Result | Evidence |
|---|---|---|
| SwiftPM baseline (xtool + slim SDK) | PASS | `spm-probe.log`, `spm-probe-apps.txt` |
| 43-project workspace (x86sim xcodebuild) | COMPILED (Metal blocked) | `xcodebuild-debug.log` |
| Metal toolchain | ABSENT | `metal-probe.txt`, `metal-exec-attempt.txt` |
| Workspace/scheme flags | unsupported | `om-workspace-attempt.log` |
| xcodebuild -workspace Debug | FAILED (app=yes) | `xcodebuild-debug.log` |
| actool asset-tag query | OK | `actool-blocker.txt` |
| xcodebuild -workspace Release | NOT-RUN/FAILED | `xcodebuild-release.log` |
| Native C++23/ObjC++ | PASS | `native-probe.txt` |
| CMake iOS cross-compile | PASS | `cmake-probe.txt` |
| Phases C-E | RUNTIME-BLOCKED | `runtime.txt`, `x86sim-prepare.log` |

Classification is empirical only; absent stages are marked BLOCKED/NOT-RUN, never PASS.
