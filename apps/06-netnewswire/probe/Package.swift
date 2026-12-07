// swift-tools-version:6.2
// Qualifier-owned probe package. It is copied into the pinned NetNewsWire
// checkout as NNWQualification/ and only builds the application's local SwiftPM
// modules as dynamic products so the external xtool.yml host build can link
// them. It contains none of the application's source.
import PackageDescription

// RSCoreObjC and RSDatabaseObjC are products of the RSCore and RSDatabase
// packages, not packages of their own.
let packages = [
	"RSCore", "RSDatabase", "RSParser", "RSWeb", "Account", "Articles",
	"ArticlesDatabase", "ActivityLog", "CloudKitSync", "ErrorLog", "FeedFinder",
	"Secrets", "SyncDatabase", "NewsBlur", "RSTree", "HTMLMetadata",
	"ArticleExtractor", "Images",
]

let products: [(name: String, package: String)] = [
	("RSCore", "RSCore"), ("RSCoreObjC", "RSCore"),
	("RSDatabase", "RSDatabase"), ("RSDatabaseObjC", "RSDatabase"),
	("RSParser", "RSParser"), ("RSWeb", "RSWeb"), ("Account", "Account"),
	("Articles", "Articles"), ("ArticlesDatabase", "ArticlesDatabase"),
	("ActivityLog", "ActivityLog"), ("CloudKitSync", "CloudKitSync"),
	("ErrorLog", "ErrorLog"), ("FeedFinder", "FeedFinder"),
	("Secrets", "Secrets"), ("SyncDatabase", "SyncDatabase"),
	("NewsBlur", "NewsBlur"), ("RSTree", "RSTree"),
	("HTMLMetadata", "HTMLMetadata"), ("ArticleExtractor", "ArticleExtractor"),
	("Images", "Images"),
]

let packageDependencies: [Package.Dependency] = packages.map { .package(path: "../Modules/\($0)") } + [
	.package(path: "ZipShim"),
]

let targetDependencies: [Target.Dependency] = products.map {
	.product(name: $0.name, package: $0.package)
} + [
	.product(name: "NNWZipShim", package: "ZipShim"),
]

let package = Package(
	name: "NNWQualification",
	platforms: [.iOS(.v18)],
	products: [
		// xtool v1 builds applications from an automatic library product; the
		// library's @main entry point becomes the app executable.
		.library(name: "NNWProbe", targets: ["NNWProbe"]),
	],
	dependencies: packageDependencies,
	targets: [
		.target(
			name: "NNWProbe",
			dependencies: targetDependencies,
			path: "Sources/NNWProbe"
		),
	]
)
