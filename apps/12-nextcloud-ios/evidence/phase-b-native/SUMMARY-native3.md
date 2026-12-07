# Build evidence — nextcloud/ios@3171ade58735a5e376f155e5bdc874d65bc27ea1

- xtool: d3a10c399da76e43141f6f797e15bc44e6b39d9a
- x86sim: 45d3996eac209fa1f7ef5d64bdf1c6805261b571
- Native xcodebuild Debug .app: failed
- Debug simulator .app: failed
- Release simulator .app: not-run
- ARM64 iPhoneOS Release .ipa/.dSYM: not-run
- Unit tests: not-run
- Runtime/UITA: blocked: no simulator .app

Native logs: logs/native-*.log; xtool fallback: logs/build-*.log.
Known platform gaps: ios-linux/xtool#18 (Debug appex alias), #19 (Release AppIntents), #20 (v2 host).
