# Sleet — Sanitized Feature Inventory (Phase A)

**Revision:** `80274d1d9454c5e273b4f553349e490abb0de7b8` (`v1.1.1`, branch `main`)
**Target platform present in repository:** **Android only**
**Apple-framework dependencies present:** none

> Sanitization rule for this public file: build/platform facts and coarse capability categories only. Business domain, record schemas, field semantics, resource strings, package/class identifiers and source excerpts are deliberately withheld.

## 1. Build & platform facts

| Fact | Value |
|---|---|
| Build system | Gradle 8.7 wrapper, Android Gradle Plugin 8.4.0, Kotlin 1.9.0 |
| Modules | 1 (`:app`) |
| JDK / SDK | JDK 17; `compileSdk 34`, `minSdk 27`, `targetSdk 34` |
| UI technology | Android Views + XML layouts, ViewBinding, AppCompat/Material, Navigation component |
| Compute extras | RenderScript support enabled (Android GPU compute, used for an image effect) |
| Kotlin sources | 16 files / 3 199 lines in `main`; 6 test files / 917 lines |
| XML resources | 71 files (14 layouts, navigation, menus, values, 46 drawables); 96 resource files total |
| Tests in repo | 3 JVM suites (41 tests, observed passing) + 2 instrumentation suites requiring a device/emulator |
| Submodules / binary blobs | none |
| Gradle wrapper executable bit | not set in git (`100644`) — must be invoked as `sh gradlew` |

## 2. Third-party dependency categories

| Category | Capability used |
|---|---|
| AndroidX / Material Components | UI, lifecycle, navigation, paging |
| Embedded barcode/QR scanner library (+ core encoder/decoder) | Camera-driven code capture |
| JVM OOXML spreadsheet library | Reading/writing `.xlsx` data files |
| Platform drawing APIs | PDF page rendering / export |
| RenderScript toolkit | Image blur effect |
| Generative-AI client (declared) | Declared in the version catalog; **no call site found** in `main` sources — unused dependency |

## 3. Capability surface (Phase D planning input; not executed)

| # | Area | Capability | Screens |
|---|---|---|---|
| 1 | Overview | Per-category summary with a selectable reporting period, numeric status indicators, and export/share of the data file | 1 destination |
| 2 | Capture | Camera code capture; single capture; continuous multi-capture queue with duplicate suppression, progress counters and completion state | 1 destination + 1 capture activity |
| 3 | Data maintenance | Create, rename and delete entries; confirmation dialogs; swipe actions | dialogs over capture destination |
| 4 | Lists / reporting | Per-category, per-slot list of unresolved entries; PDF export; share | 1 destination |
| 5 | Image composition | Pick one image or a directory; batch render composite cards with reflection/blur; save to storage | 1 destination |
| 6 | External entry points | Receives shared spreadsheet files via `ACTION_SEND`/`SEND_MULTIPLE`; shares its own output via `FileProvider` | launcher intent filters |
| 7 | Localisation | One non-Latin locale with right-to-left text in resources, while the manifest declares `supportsRtl="false"` | app-wide |
| 8 | Offline posture | No `INTERNET` permission declared; zero HTTP/network call sites in `main` sources — fully offline | app-wide |

Navigation: bottom navigation over 4 destinations plus one camera capture activity and two dialogs.

## 4. Permissions & storage model

- Camera permission and a required camera hardware feature.
- Legacy external-storage permissions plus broad `MANAGE_EXTERNAL_STORAGE`.
- Data lives in `.xlsx` workbooks on shared external storage; no database, no key-value store, no cloud sync.
- `FileProvider` used only for outbound sharing of generated files.

## 5. iOS portability assessment (read-only judgement, no work performed)

| Layer | iOS counterpart in repo | Would require |
|---|---|---|
| UI (Activities/Fragments/XML) | none | full re-implementation (SwiftUI/UIKit or Compose Multiplatform) |
| Camera code capture (`Intent`-driven embedded scanner) | none | AVFoundation/VisionKit implementation |
| Spreadsheet I/O on shared external storage | none | different library + app-sandbox file model |
| PDF export / image composition (platform Canvas, RenderScript) | none | CoreGraphics/CoreImage implementation |
| Persistence model (broad external storage, document-tree pickers) | none | iOS document-picker / security-scoped-URL model |
| Pure data layer (Android-import-free, JVM-tested) | none wired to iOS | new Kotlin/Native module + framework + new app shell |

Conclusion: an iOS build of Sleet does not exist and cannot be produced by re-expressing the existing build externally. It requires an iOS implementation authored by the application owners.
