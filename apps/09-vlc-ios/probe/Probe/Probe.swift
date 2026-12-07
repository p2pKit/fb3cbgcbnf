/*
 * Swift half of the capability probe: proves that the prebuilt VLCKit.xcframework exposes
 * its Clang module to swiftc through xtool's `-F` staging, and that the Swift/ObjC boundary
 * (bridging header + generated ObjC interface) compiles for arm64-apple-ios-simulator.
 */

import Foundation
import VLCKit

@objc(ProbeSwiftDescription)
public func ProbeSwiftDescription() -> String {
    let media = VLCMedia(url: URL(fileURLWithPath: "/nonexistent.mp4"))
    let player = VLCMediaPlayer()
    return "swift: \(type(of: player)) / \(String(describing: media)) / \(VLCMediaPlayer.self)"
}
