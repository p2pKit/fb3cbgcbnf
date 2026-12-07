# Phase B empirical evidence (sanitized)

Source: central runner run
<https://github.com/ios-linux/ios-linux-qualification/actions/runs/47728515010>
(`campaign-14app-runner.yml`, pinned xtool `4af76c88`, x86sim `0b82626e6`, Xcode 27.2/27B52,
`ubuntu-24.04`). No Apple SDK files, tokens or secrets are included.

| File | What it shows |
|---|---|
| `SUMMARY.md` | run classification (generated) |
| `xtool-help.txt`, `xtool-dev-build-help.txt` | pinned CLI surface: no workspace/scheme/Metal commands |
| `spm-probe.log`, `spm-probe-apps.txt` | control SwiftPM app builds (`ProbeApp.app`, 47 s) |
| `om-workspace-attempt.log` | `Unknown option '--workspace'`, exit 64 |
| `om-scheme-attempt.log` | `Unknown option '--scheme'`, exit 64 |
| `om-workspace-facts.txt` | 43 projects, 1 088 app source entries, metal-library target |
| `metal-probe.txt`, `metal-exec-attempt.txt` | no `metal`/`metallib`/`xcrun` in store, SDK or PATH |
| `native-probe.txt` | C++23 + ObjC++ compile, `ld64.lld` link to arm64 Mach-O |
| `cmake-probe.txt` | CMake `CMAKE_SYSTEM_NAME=iOS` build of `libprobe.a` |

Note: the generated `SUMMARY.md` label for Phases C–E reflects the presence of the **control**
`ProbeApp.app`; `runtime.txt` records that no runtime was fetched and no Phase C–E run occurred.
