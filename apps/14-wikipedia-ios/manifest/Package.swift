// swift-tools-version: 6.2
// External qualification wrapper — NOT part of the Wikipedia application.
//
// This package lives in p2pKit/fb3cbgcbnf, never inside the application checkout.
// Its only job is to compile and link the application's four *existing* Swift
// packages (WMFData, WMFComponents, WMFLocalizations, WMFTestKitchen) with the
// pinned Linux toolchain, and to give `x86sim` an `.app` that exercises the
// linked modules at runtime.
//
// The path dependencies point at the read-only application checkout that the
// workflow clones to `<repo-root>/app-src` at the pinned commit.

import PackageDescription

let package = Package(
    name: "WikipediaQualification",
    platforms: [.iOS(.v17)],
    products: [
        .executable(name: "WikipediaQualification", targets: ["WikipediaQualification"])
    ],
    dependencies: [
        .package(name: "WMFData", path: "../../../app-src/WMFData"),
        .package(name: "WMFComponents", path: "../../../app-src/WMFComponents"),
        .package(name: "WMFLocalizations", path: "../../../app-src/WMFLocalizations")
    ],
    targets: [
        .executableTarget(
            name: "WikipediaQualification",
            dependencies: [
                .product(name: "WMFData", package: "WMFData"),
                .product(name: "WMFComponents", package: "WMFComponents"),
                .product(name: "WMFNativeLocalizations", package: "WMFLocalizations")
            ],
            path: "Sources/WikipediaQualification"
        )
    ],
    swiftLanguageModes: [.v5]
)
