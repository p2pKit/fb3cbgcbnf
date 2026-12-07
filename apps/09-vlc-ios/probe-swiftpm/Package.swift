// swift-tools-version:5.9
//
// Capability probe (NOT VLC for iOS): a package shaped exactly like `xtool new` output
// (one auto library product) that depends on the same remote *binary* SwiftPM package the
// application uses, so that xtool's SwiftPM plan/pack path can be exercised with VLCKit.

import PackageDescription

let package = Package(
    name: "VLCKitProbeLib",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "VLCKitProbeLib", targets: ["VLCKitProbeLib"]),
    ],
    dependencies: [
        .package(url: "https://code.videolan.org/videolan/VLCKit.git", exact: "4.0.0-a27"),
    ],
    targets: [
        .target(
            name: "VLCKitProbeLib",
            dependencies: [.product(name: "VLCKit", package: "VLCKit")]
        ),
    ]
)
