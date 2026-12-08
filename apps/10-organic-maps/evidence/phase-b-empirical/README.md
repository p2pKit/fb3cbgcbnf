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

## Run 47735810792 (Swift Build / xcodebuild), `run-47735810792/`

| File | What it shows |
|---|---|
| `swiftbuild-tools.txt` | `xcodebuild` 27.0, SDK 27.2; `metal`, `metallib`, `xcrun -find metal` absent |
| `xcodebuild-debug.log` | all 43 projects compiled; `CompileMetalFile` fails: `unable to spawn process 'metal'` |
| `xcodebuild-release.log` | same single failure class in Release |
| `xcodebuild-*-apps.txt` | partial `.app` produced without `shaders_metal.metallib` |
| `x86sim-prepare.log`, `x86sim-boot.log` | runtime device boot blocked: Apple `SimulatorHID`/`CoreSimulatorBridge` need an Xcode `.xip` |
| `SUMMARY.md` | classification for that run |

No Apple SDK files are included; logs are runner output only.

## Run 47964655915 / 48009431415 (Metal toolchain verified)

| File | What it shows |
|---|---|
| `run-47964655915/metal-success-excerpt.txt` | 13 `CompileMetalFile` jobs and `MetalLink` producing `shaders_metal.metallib` |
| `run-48009431415/metal-setup.log` | `x86sim dev setup metal` (MetalToolchain 27B47) |
| `run-48009431415/metal-probe-build.txt` | `metal -c` + `metallib` produce `MTLB` (9 656 bytes) |
| `run-48009431415/ibtool-blocker-excerpt.txt` | remaining build stop: `DirectionView.xib` unsupported color space |

Metal shader compilation on Linux is verified. The build now stops in the XIB resource compiler.
