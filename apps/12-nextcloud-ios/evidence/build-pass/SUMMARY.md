# Build evidence — nextcloud/ios@3171ade58735a5e376f155e5bdc874d65bc27ea1

- xtool: 138ac0b76caefb1090e26cd03e6f1d79e4d6da2d
- x86sim: d614420630fc7991a95448cbef433ef825053689
- Native xcodebuild Debug .app: passed
- Debug simulator .app: passed
- Release simulator .app: passed
- ARM64 iPhoneOS Release .ipa/.dSYM: passed
- Unit tests: failed
- Runtime/UITA: failed

Native logs: logs/native-*.log; xtool fallback: logs/build-*.log.
Known platform gaps: ios-linux/xtool#18 (Debug appex alias), #19 (Release AppIntents), #20 (v2 host).
