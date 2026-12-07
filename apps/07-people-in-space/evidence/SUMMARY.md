# PeopleInSpace qualification run

- phase: `build` (mode `both`)
- app commit: `2db46a039837989b3a9337a56bab832318c05fa4` (Kotlin 2.5.0-Beta2)
- build: **blocked**
- shared JVM tests exit: 0
- Apple compile probe exit: 1
- Apple source set discoverable on Linux: no
- kotlin-linux-apple supports pinned Kotlin: false
- runtime: no simulator .app was produced, so install/launch, functional UI and performance phases cannot run

Kotlin/Native Apple compilation cannot see the app's Apple source set: the repository ships common/src/iOSMain while Kotlin's default Apple source set directory is common/src/iosMain, which only resolves on a case-insensitive filesystem (macOS default). On Linux the iosMain actual declarations are absent, so :common:compileKotlinIosSimulatorArm64 fails with 'has no actual declaration'. Renaming the directory would modify application source, which is out of scope.
