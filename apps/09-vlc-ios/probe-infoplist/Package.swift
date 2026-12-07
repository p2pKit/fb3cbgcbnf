// swift-tools-version:5.9
//
// Verification probe for ios-linux/xtool#38: the same SwiftPM shape as the working probe,
// but its Info.plist uses Xcode build-setting references ($(EXECUTABLE_NAME) etc.). With the
// fix, xtool must expand them; the built bundle must install and launch.

import PackageDescription

let package = Package(
    name: "VLCKitMacroProbe",
    platforms: [.iOS(.v15)],
    products: [.library(name: "VLCKitMacroProbe", targets: ["VLCKitMacroProbe"])],
    targets: [.target(name: "VLCKitMacroProbe")]
)
