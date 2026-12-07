import Foundation
import VLCKit

/// A single symbol so SwiftPM must link VLCKit into the produced binary.
public func probeDescription() -> String {
    let media = VLCMedia(url: URL(fileURLWithPath: "/nonexistent.mp4"))
    return "VLCKitProbeLib: \(String(describing: media)) \(VLCMediaPlayer.self)"
}
