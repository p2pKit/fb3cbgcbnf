# Sleet — Sanitized Feature Inventory (Phase A)

**Revision:** `80274d1d9454c5e273b4f553349e490abb0de7b8` (`v1.1.1`, branch `main`)
**Target platform present in repository:** **Android only**
**Apple-framework dependencies present:** none

> Sanitization rule for this public file: descriptive feature categories and aggregate counts only. No package/class identifiers, no resource strings, no workbook schema, no business rules, no source excerpts.

## 1. Build & platform facts

| Fact | Value |
|---|---|
| Build system | Gradle 8.7 wrapper, Android Gradle Plugin 8.4.0, Kotlin 1.9.0 |
| Modules | 1 (`:app`) |
| JDK / SDK | JDK 17; `compileSdk 34`, `minSdk 27`, `targetSdk 34` |
| UI technology | Android Views + XML layouts, ViewBinding, AppCompat/Material, Navigation component |
| Compute extras | RenderScript support enabled (Android GPU compute, used for image blur) |
| Kotlin sources | 16 files / 3 199 lines in `main`; 6 test files / 917 lines |
| XML resources | 71 files (14 layouts, navigation, menus, values, 46 drawables); 96 resource files total |
| Tests in repo | 3 JVM suites (41 tests, all passing as observed) + 2 instrumentation suites requiring a device/emulator |
| Submodules / binary blobs | none |
| Gradle wrapper executable bit | not set in git (`100644`) — must be invoked as `sh gradlew` |

## 2. Third-party dependency categories

| Category | Purpose in app |
|---|---|
| AndroidX / Material Components | UI, lifecycle, navigation, view paging |
| Embedded barcode/QR scanner library (+ core encoder/decoder) | Camera-driven scanning of student codes |
| Apache POI (OOXML) | Reading/writing `.xlsx` register workbooks |
| PDF/basic graphics (platform drawing APIs) | Exporting per-list PDF reports |
| Generative-AI client (declared) | Declared in the version catalog; **no call site found** in `main` sources — dead dependency |
| RenderScript toolkit | Blur effect on generated card images |

## 3. Feature surface (for Phase D planning; not executed)

| # | Area | Description | Reachable screens |
|---|---|---|---|
| 1 | Home overview | Per-level payment progress for a selected school month; month selector; unpaid summary; share register workbook | 1 destination |
| 2 | Scanning | Camera QR/barcode capture; single scan; continuous multi-scan queue with duplicate suppression, commit progress and completion state; unknown-code handling | 1 destination + 1 capture activity |
| 3 | Register maintenance | Add unknown student, rename student, remove student (swipe actions + dialogs) | dialogs over scanning destination |
| 4 | Lists / reporting | Per-level, per-time-slot list of unresolved ("false name") entries; PDF export; share | 1 destination |
| 5 | Card generation | Pick a single image or a directory; batch render ID-style cards with reflection/blur effects; save to storage | 1 destination |
| 6 | External entry points | Receives shared spreadsheet files via `ACTION_SEND`/`SEND_MULTIPLE`; shares its own workbook via `FileProvider` | launcher intent filters |
| 7 | Localisation | Arabic UI content; right-to-left text in resources while manifest declares `supportsRtl="false"` | app-wide |
| 8 | Offline posture | No `INTERNET` permission declared; zero HTTP/network call sites in `main` sources — fully offline | app-wide |

Navigation: bottom navigation over 4 destinations (home, scanning, lists, card generation) plus one camera capture activity and two dialogs.

## 4. Permissions & storage model

- Camera (`required=true` feature) — core to scanning.
- Legacy storage permissions (`READ_EXTERNAL_STORAGE`, `WRITE_EXTERNAL_STORAGE` capped at API 32) plus broad `MANAGE_EXTERNAL_STORAGE`.
- Register data lives in `.xlsx` workbooks on shared external storage; there is no database, no key-value store, no cloud sync.
- `FileProvider` used only for outbound sharing of generated files.

## 5. iOS portability assessment (read-only judgement, no work performed)

| Layer | iOS counterpart in repo | Would require |
|---|---|---|
| UI (Activities/Fragments/XML) | none | full re-implementation (SwiftUI/UIKit or Compose Multiplatform) |
| Camera scanning (`zxing-android-embedded`, `Intent` capture) | none | AVFoundation/VisionKit implementation |
| Spreadsheet I/O (Apache POI on shared external storage) | none | different library + app-sandbox file model |
| PDF export / card rendering (platform Canvas, RenderScript blur) | none | CoreGraphics/CoreImage implementation |
| Persistence model (`MANAGE_EXTERNAL_STORAGE`, document tree pickers) | none | iOS document-picker/security-scoped URL model |
| Pure data layer (Android-import-free, JVM-tested) | none wired to iOS | new Kotlin/Native module + framework + new app shell |

Conclusion: an iOS build of Sleet does not exist and cannot be produced by re-expressing the existing build externally. It requires an iOS implementation authored by the application owners.
