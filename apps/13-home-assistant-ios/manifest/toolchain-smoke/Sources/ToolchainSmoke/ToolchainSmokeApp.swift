import SwiftUI

@main
struct ToolchainSmokeApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 12) {
                Text("toolchain smoke")
                    .font(.title)
                Text("xtool + SwiftUI + actool path")
                    .font(.footnote)
            }
            .padding()
        }
    }
}
