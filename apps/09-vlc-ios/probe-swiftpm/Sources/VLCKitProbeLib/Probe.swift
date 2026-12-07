import Foundation
import VLCKit

/// A single symbol so SwiftPM must link VLCKit into the produced binary.
public func probeDescription() -> String {
    let media = VLCMedia(path: "/nonexistent.mp4")
    return "VLCKitProbeLib: \(type(of: media)) \(VLCMediaPlayer.self)"
}
