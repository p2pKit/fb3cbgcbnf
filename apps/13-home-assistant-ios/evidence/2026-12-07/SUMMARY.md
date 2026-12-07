# Home Assistant for Apple Platforms — campaign runner evidence

- phase: `build`, mode: `both`
- app: `84edcaad60d8507ff41fc28b2f40649eeccb5d72`
- budget: 78 min, used 5 min
- script exit: 0

| Leg | Status | Seconds | Note |
|---|---|---|---|
| clone-app | passed | 5 | exit 0 |
| pin-app | passed | 0 | 84edcaad60d8507ff41fc28b2f40649eeccb5d72 |
| swiftbuild-setup | passed | 2 |  |
| xcodebuild-present | passed | 0 | /home/runner/work/_temp/campaign-private/work/xcodebin/xcodebuild |
| xcodebuild-list | passed | 1 |  |
| resolve-packages | passed | 0 |  |
| build-debug-configured | failed | 67 | exit 65 |
| build-debug-override | failed | 51 | exit 65 |
| build-debug-target | failed | 0 | exit 65 |
| sdk-install-full | failed | 12 | exit 1 |
| sdk-install-full | failed | 0 | the pinned store has no WatchOS platform |
| build-shared-ios | failed | 99 | exit 65 |
| build-widgets | failed | 51 | exit 65 |
| build-release-sim | skipped | 0 | no time budget left |
| build-device-release | failed | 50 | exit 65 |
