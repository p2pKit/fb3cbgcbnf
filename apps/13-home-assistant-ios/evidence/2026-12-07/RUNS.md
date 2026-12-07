# Central-runner runs — Agent 13

All on `ios-linux/ios-linux-qualification`, `campaign-14app-runner.yml`, branch
`agent-13-home-assistant-ios`, app `84edcaad60d8507ff41fc28b2f40649eeccb5d72`.

| Run | Dispatch | Job | Build outcome |
|---|---|---|---|
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727414833 | phase=build, slim SDK | success | App-Debug: `Unable to find sdk 'watchos'` |
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727472462 | phase=build, + full-SDK retry | success | same; full install: no WatchOS |
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729569509 | phase=build, extract_macos_sdk=true | success | same; store platforms listed |
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730903292 | phase=build, extract_macos_sdk=true, partial schemes | success | definitive: watchOS absent; Shared-iOS → SwiftGen/AppKit; Widgets → watchOS |
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47887505955 | phase=build, xtool 01c30fb46 / x86sim ab4f73675 | success | watchOS pruning verified; actool `--compile is required` (issue #4) |
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47904423614 | phase=build, **xtool f2b975aa7 / x86sim be371ece5** | success | **actool #64 fixed**; watch targets compile; sole blocker `Run SwiftGen` → AppKit |

Artifacts: `campaign-13-home-assistant-ios-evidence` on each run (7-day retention).

Files here are sanitized excerpts from runs 47730903292 and 47887505955:
- `SUMMARY.md`, `results.tsv` — leg ledger
- `xcode-store-platforms.txt`, `sdk-platforms-before.txt`, `sdk-platforms-after.txt`
- `app-scheme-errors.txt` — App-Debug graph errors
- `shared-scheme-errors.txt`, `shared-scheme-tail.txt` — SwiftGen/AppKit failure
- `widgets-scheme-errors.txt`, `widgets-scheme-tail.txt` — watchOS failure
- `SUMMARY-run47887505955.md`, `results-run47887505955.tsv`, `actool-blocker-errors.txt`, `build-debug-override-run47887505955.log` — new-toolchain run
- `SUMMARY-run47904423614.md`, `results-run47904423614.tsv`, `final-state-run47904423614.txt`, `build-debug-override-run47904423614.log` — current toolchain
