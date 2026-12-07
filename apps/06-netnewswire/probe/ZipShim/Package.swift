// swift-tools-version:6.2
// Qualifier-owned dynamic-library shim around the application's pinned Zip
// dependency. NetNewsWire imports `Zip` directly; this product makes the static
// Zip package available to the external xtool host link as a dylib.
import PackageDescription

let package = Package(
	name: "ZipShim",
	platforms: [.iOS(.v18)],
	products: [
		.library(name: "NNWZipShim", type: .dynamic, targets: ["NNWZipShim"]),
	],
	dependencies: [
		.package(url: "https://github.com/marmelroy/Zip.git", revision: "bca30f6d6c7d37cbc4aa8f6b0002e281dcc36195"),
	],
	targets: [
		.target(
			name: "NNWZipShim",
			dependencies: [.product(name: "Zip", package: "Zip")],
			path: "Sources/NNWZipShim"
		),
	]
)
