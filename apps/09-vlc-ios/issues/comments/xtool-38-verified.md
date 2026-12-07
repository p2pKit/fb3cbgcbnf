## ✅ Verified fixed — `Info.plist` build-setting expansion (SwiftPM path)

Re-ran on the new pinned baseline (`xtool d3a10c399` / OCI
`sha256:1196c5fa724b4588d5e3f7d1ee71452072a3b4f2e91c01cf0f9cefb3740a8b8e`, runner pin
`2aa80ec`): [run 47764001367](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47764001367).

### Probe

A dedicated package (`apps/09-vlc-ios/probe-infoplist/`, kept in the campaign repo) whose
`Info.plist` deliberately uses the references from the original report:

```xml
<key>CFBundleExecutable</key><string>$(EXECUTABLE_NAME)</string>
<key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
<key>CFBundleShortVersionString</key><string>$(MARKETING_VERSION)</string>
<key>CFBundleVersion</key><string>$(CURRENT_PROJECT_VERSION)</string>
```

Built with `xtool dev build --triple arm64-apple-ios-simulator -c debug` (rc=0), then the
produced bundle's plist was read back:

```
macro_probe_build_rc=0  app=.../probe-infoplist/xtool/VLCKitMacroProbe.app
CFBundleExecutable = 'VLCKitMacroProbe'
CFBundleIdentifier = 'com.example.macroprobe'
CFBundleShortVersionString = '1.0.0'
CFBundleVersion = '1'
unexpanded references: []
```

`x86sim install` of a bundle with macro references now succeeds (previously:
`its executable "$(EXECUTABLE_NAME)" (CFBundleExecutable) is missing or not a Mach-O`).

**#38 can be closed from this side.** Evidence: artifact `campaign-09-vlc-ios-evidence` of the
run above → `logs/06e-macro-info.log`, `logs/06e-macro-build.console.log`,
`meta/06e-macro-build2.json`.

Side note from the same run (unrelated to #38): the VLCKit-linked probe app installs and
launches but aborts early with `SIGABRT`; its os_log stops at
`main bundle … (executable, loaded) getting handle` before any application log line. That is
reported in the campaign report as an open runtime observation, not as an #38 regression.
