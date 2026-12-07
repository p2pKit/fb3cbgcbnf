# Central-runner runs — Agent 13

All on `ios-linux/ios-linux-qualification`, `campaign-14app-runner.yml`, branch
`agent-13-home-assistant-ios`, app `84edcaad60d8507ff41fc28b2f40649eeccb5d72`.

| Run | Dispatch | Job | Build outcome |
|---|---|---|---|
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727414833 | phase=build, slim SDK | success | App-Debug: `Unable to find sdk 'watchos'` |
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47727472462 | phase=build, + full-SDK retry | success | same; full install: no WatchOS |
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47729569509 | phase=build, extract_macos_sdk=true | success | same; store platforms listed |
| https://github.com/ios-linux/ios-linux-qualification/actions/runs/47730903292 | phase=build, extract_macos_sdk=true, partial schemes | success | definitive: watchOS absent; Shared-iOS → SwiftGen/AppKit; Widgets → watchOS |

Artifacts: `campaign-13-home-assistant-ios-evidence` on each run (7-day retention).

Files here are sanitized excerpts from run 47730903292:
- `SUMMARY.md`, `results.tsv` — leg ledger
- `xcode-store-platforms.txt`, `sdk-platforms-before.txt`, `sdk-platforms-after.txt`
- `app-scheme-errors.txt` — App-Debug graph errors
- `shared-scheme-errors.txt`, `shared-scheme-tail.txt` — SwiftGen/AppKit failure
- `widgets-scheme-errors.txt`, `widgets-scheme-tail.txt` — watchOS failure
