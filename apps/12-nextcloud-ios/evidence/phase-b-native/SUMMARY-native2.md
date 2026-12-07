# Build evidence — nextcloud/ios@3171ade58735a5e376f155e5bdc874d65bc27ea1

- xtool: 4912891f5a5bab595dec59fcb64339eeb307293b
- x86sim: 69199475a886a37f39668193d49123782d4d1f7d
- Native xcodebuild Debug .app: failed
- Debug simulator .app: failed
- Release simulator .app: not-run
- ARM64 iPhoneOS Release .ipa/.dSYM: not-run
- Unit tests: not-run
- Runtime/UITA: blocked: no simulator .app

Native logs: logs/native-*.log; xtool fallback: logs/build-*.log.
Known platform gaps: ios-linux/xtool#18 (Debug appex alias), #19 (Release AppIntents), #20 (v2 host).
