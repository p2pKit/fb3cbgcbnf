## ✅ Verified fixed for VLC for iOS — `AudioEntities.swift` compiles, macros produce zero errors

Run [47986148089](https://github.com/ios-linux/ios-linux-qualification/actions/runs/47986148089)
(pin `xtool 280c93a8c` / `OpenAppleMacros v1.5.0-x86sim.4`, `x86sim 1cb644c6`, runner `main@431ab75`).

### Result

* `Sources/App/iOS/AudioEntities.swift` **compiles** (all 12 App-Intents files do).
* **Zero** `EntityProperty … _IntentValue`, zero `_IntentValueRepresentable`, zero
  `macro expansion @AppEntity`/`@UnionValue` errors, zero `AppIntentsMacros` plugin errors.
* Build advanced far beyond every previously blocked stage:

| Metric | Value |
|---|---|
| Object compilations (`CompileC` + `SwiftCompile`) | **984** |
| `CompileXIB` | **21** |
| Link steps (`Ld`) | **8** |
| Errors from macros | **0** |

### Last remaining failure (different component, filed separately as #85)

The build now stops in the **CocoaPods resource phase**, not in Swift:

```
PhaseScriptExecution [CP] Copy Pods Resources (in target 'VLC-iOS-no-watch')

Pods/ADAL/ADALiOS/ADALiOS/ADAL_iPad_Storyboard.storyboard:
  error: <webView> isn't a view SweetPad's ibtool compiles yet
error: ibtool: unknown argument '--reference-external-strings-file'
```

Both are `ibtool` gaps in `[CP] Copy Pods Resources`: a legacy `<webView>` element in the ADAL pod’s
iPad storyboard, and CocoaPods passing `--reference-external-strings-file`, which the pinned
`ibtool` rejects. Details, repro and acceptance criteria: **ios-linux/xtool#85**.

### Conclusion

**This issue (#58) can be closed** — the `@AppEntity`/`@UnionValue` codegen problem is resolved on
`v1.5.0-x86sim.4`, and the R6a-shaped fix (unqualified `@Property` forcing extension expansion
first) matched exactly the predicted passing variant. Remaining work for VLC is tracked in #85.

Artifacts: `campaign-09-vlc-ios-evidence` of the run above — `logs/12d-xcodebuild-build.log`
(984 compilations, 21 XIBs, 8 links, the two ibtool errors), `logs/12c6-appintents-interface.log`.
