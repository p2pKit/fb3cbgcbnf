// swift-tools-version: 6.2
// Localization-only external harness — NOT part of the Wikipedia application.
//
// Purpose: produce a real `.app` from *application-owned* code on the pinned Linux
// toolchain without triggering Swift Build's host-tool resource pipeline
// (`actool` / `ibtool` / `momc`). `WMFLocalizations` ships only `.lproj` string
// resources, so this package isolates "can xtool build and run app code?" from
// "can it compile Xcode-only resource kinds?".

import PackageDescription

let package = Package(
    name: "WikipediaLocalizationHarness",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "WikipediaLocalizationHarness", targets: ["WikipediaLocalizationHarness"])
    ],
    dependencies: [
        .package(name: "WMFLocalizations", path: "../../../app-src/WMFLocalizations")
    ],
    targets: [
        .target(
            name: "WikipediaLocalizationHarness",
            dependencies: [
                .product(name: "WMFNativeLocalizations", package: "WMFLocalizations")
            ],
            path: "Sources/WikipediaLocalizationHarness"
        )
    ],
    swiftLanguageModes: [.v5]
)
