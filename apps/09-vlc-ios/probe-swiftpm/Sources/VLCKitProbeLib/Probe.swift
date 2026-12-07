import SwiftUI
import VLCKit

// A SwiftUI entry point so the SwiftPM path produces a real executable (mirrors what
// `xtool new` generates), while still forcing VLCKit to be linked and its framework to be
// embedded. Used to decide whether the SwiftPM plan/pack path handles a remote dynamic
// binaryTarget correctly.

@main
struct VLCKitProbeLibApp: App {
    var body: some Scene {
        WindowGroup {
            Text("VLCKit via SwiftPM: \(probeDescription())")
        }
    }
}

public func probeDescription() -> String {
    let media = VLCMedia(url: URL(fileURLWithPath: "/nonexistent.mp4"))
    return "\(String(describing: media)) \(VLCMediaPlayer.self)"
}
