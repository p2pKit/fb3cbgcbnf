// Qualifier-owned linker probe. It exists only to force SwiftPM to build each
// NetNewsWire module product (and its transitive graph) as a dynamic library
// for the requested iOS destination. It is not part of the application.
import Foundation
import RSCore
import RSCoreObjC
import RSDatabase
import RSDatabaseObjC
import RSParser
import RSWeb
import Account
import Articles
import ArticlesDatabase
import ActivityLog
import CloudKitSync
import ErrorLog
import FeedFinder
import Secrets
import SyncDatabase
import NewsBlur
import RSTree
import HTMLMetadata
import ArticleExtractor
import Images
import NNWZipShim

@main
struct NNWProbeMain {
	static func main() {
		print("NetNewsWire module probe for iOS")
	}
}
