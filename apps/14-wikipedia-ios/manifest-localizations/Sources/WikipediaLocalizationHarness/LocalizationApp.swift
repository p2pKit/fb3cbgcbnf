import SwiftUI
import UIKit
import WMFNativeLocalizations

// Minimal app built from an application-owned module (WMFLocalizations) that has
// no Xcode-only resource kinds. Its rows are stable accessibility identifiers so
// the ui-test-actions session can assert on them.

struct LocProbe: Identifiable {
    let id: String
    let title: String
    let detail: String
    var label: String { "\(title): \(detail)" }
}

struct LocProbeRow: View {
    let probe: LocProbe
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(probe.title).font(.headline)
                Text(probe.detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(probe.id)
        .accessibilityLabel(probe.label)
    }
}

@main
struct LocalizationHarnessApp: App {
    private let probes: [LocProbe] = {
        var items: [LocProbe] = []
        let roots = [Bundle.main.bundleURL]
            + (Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? [])

        var lproj = 0
        var bundleNames: [String] = []
        for root in roots {
            let entries = (try? FileManager.default.contentsOfDirectory(at: root,
                                                                       includingPropertiesForKeys: nil)) ?? []
            lproj += entries.filter { $0.pathExtension == "lproj" }.count
            bundleNames += entries.filter { $0.pathExtension == "bundle" }
                .map { $0.lastPathComponent }
        }
        items.append(LocProbe(id: "loc.bundles", title: "Nested bundles",
                              detail: bundleNames.isEmpty ? "none" : bundleNames.joined(separator: ", ")))
        items.append(LocProbe(id: "loc.lproj", title: "Localization bundles",
                              detail: "\(lproj) .lproj present"))

        // Compile-time + runtime proof that the application module was linked and
        // its localised strings resolve from the package resource bundle.
        let searchTitle = CommonStrings.searchTitle
        items.append(LocProbe(id: "loc.module", title: "WMFNativeLocalizations",
                              detail: "linked (CommonStrings.searchTitle = \(searchTitle))"))

        let base = UIFont.systemFont(ofSize: 17)
        let scaled = UIFontMetrics.default.scaledFont(for: base, maximumPointSize: 40)
        items.append(LocProbe(id: "loc.dynamictype", title: "Dynamic Type",
                              detail: "17pt -> \(scaled.pointSize)pt"))

        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        items.append(LocProbe(id: "loc.uikit", title: "UIKit",
                              detail: "UIViewController instantiated"))

        items.append(LocProbe(id: "loc.appversion", title: "Bundle",
                              detail: "\(Bundle.main.bundleIdentifier ?? "?")"))
        return items
    }()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Section("Wikipedia localization package") {
                        ForEach(probes) { LocProbeRow(probe: $0) }
                    }
                    Section("Right-to-left") {
                        HStack {
                            Text("القاهرة").accessibilityIdentifier("loc.rtl.arabic")
                            Spacer()
                            Text("ירושלים").accessibilityIdentifier("loc.rtl.hebrew")
                        }
                        .environment(\.layoutDirection, .rightToLeft)
                    }
                }
                .navigationTitle("Wikipedia Qualification")
                .accessibilityIdentifier("screen.probes")
            }
        }
    }
}
