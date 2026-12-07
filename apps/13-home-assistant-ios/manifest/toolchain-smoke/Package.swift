// swift-tools-version:5.9
// Toolchain smoke fixture only — NOT Home Assistant and NOT part of any
// application build or verdict. See ../README.md.
import PackageDescription

let package = Package(
    name: "ToolchainSmoke",
    platforms: [.iOS(.v16)],
    products: [.executable(name: "ToolchainSmoke", targets: ["ToolchainSmoke"])],
    targets: [
        .executableTarget(
            name: "ToolchainSmoke",
            path: "Sources/ToolchainSmoke"
        ),
    ]
)
