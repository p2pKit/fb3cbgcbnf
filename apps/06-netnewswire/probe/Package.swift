// swift-tools-version:6.2
// Qualifier-owned probe package. It is copied into the pinned NetNewsWire
// checkout as NNWQualification/ and only builds the application's local SwiftPM
// modules as dynamic products so the external xtool.yml host build can link
// them. It contains none of the application's source.
import PackageDescription

let modules = [
	"RSCore", "RSCoreObjC", "RSDatabase", "RSDatabaseObjC", "RSParser", "RSWeb",
	"Account", "Articles", "ArticlesDatabase", "ActivityLog", "CloudKitSync",
	"ErrorLog", "FeedFinder", "Secrets", "SyncDatabase", "NewsBlur", "RSTree",
	"HTMLMetadata", "ArticleExtractor", "Images",
]

let packageDependencies: [Package.Dependency] = modules.map { .package(path: "../Modules/\($0)") } + [
	.package(path: "ZipShim"),
]

let targetDependencies: [Target.Dependency] = modules.map { .product(name: $0, package: $0) } + [
	.product(name: "NNWZipShim", package: "ZipShim"),
]

let package = Package(
	name: "NNWQualification",
	platforms: [.iOS(.v18)],
	products: [
		.executable(name: "NNWProbe", targets: ["NNWProbe"]),
	],
	dependencies: packageDependencies,
	targets: [
		.executableTarget(
			name: "NNWProbe",
			dependencies: targetDependencies,
			path: "Sources/NNWProbe"
		),
	]
)
