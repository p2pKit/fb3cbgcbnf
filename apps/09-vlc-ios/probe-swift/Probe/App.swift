// Control probe (NOT VLC for iOS): a Swift-only SwiftUI app built through the xtool.yml v2
// original-host path. If this builds while the Objective-C probe does not, the ObjC compile
// path is isolated as the failing component rather than "the v2 path is broken".

import SwiftUI

@main
struct VLCKitProbeSwiftApp: App {
    var body: some Scene {
        WindowGroup {
            Text("xtool swift-only probe")
        }
    }
}
