# Build evidence — nextcloud/ios@3171ade58735a5e376f155e5bdc874d65bc27ea1

- xtool: 4af76c8807293861beb9fe948b781477ec3d35bf
- x86sim: 0b82626e615b3f3547b6d52e8d2c9a41e78e8391
- Native xcodebuild Debug .app: failed
- Debug simulator .app: failed
- Release simulator .app: not-run
- ARM64 iPhoneOS Release .ipa/.dSYM: not-run
- Unit tests: not-run
- Runtime/UITA: not-run

Native logs: logs/native-*.log; xtool fallback: logs/build-*.log.
Known platform gaps: ios-linux/xtool#18 (Debug appex alias), #19 (Release AppIntents), #20 (v2 host).
