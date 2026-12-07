import SwiftUI
import UIKit
import CoreData
import WMFData
import WMFComponents

// Qualification harness — owned by p2pKit/fb3cbgcbnf, never by the application.
//
// It proves, at runtime on the pinned Linux simulator, that the application's
// existing Swift packages linked and that the platform serves the resources they
// carry. Every row is an independently readable accessibility element so the
// ui-test-actions session can assert on the result without screenshots.

enum ProbeState: String {
    case pass = "PASS"
    case fail = "FAIL"
    case info = "INFO"
}

struct Probe: Identifiable {
    let id: String
    let title: String
    let state: ProbeState
    let detail: String

    var accessibilityLabel: String { "\(title): \(state.rawValue) — \(detail)" }
}

enum ProbeRunner {
    static func all() -> [Probe] {
        var probes: [Probe] = []
        probes.append(Probe(id: "probe.wmfdata",
                            title: "WMFData module",
                            state: .pass,
                            detail: "linked and imported"))
        probes.append(Probe(id: "probe.wmfcomponents",
                            title: "WMFComponents module",
                            state: .pass,
                            detail: "linked and imported"))
        probes.append(contentsOf: nestedBundleProbes())
        probes.append(assetCatalogProbe())
        probes.append(coreDataModelProbe())
        probes.append(localizationProbe())
        probes.append(sdWebImageProbe())
        probes.append(classProbe(id: "probe.rive",
                                 title: "Rive runtime",
                                 candidates: ["RiveViewModel", "RiveRuntime.RiveViewModel", "RiveFile"]))
        probes.append(uikitProbe())
        probes.append(dynamicTypeProbe())
        probes.append(Probe(id: "probe.appversion",
                            title: "Bundle identity",
                            state: .info,
                            detail: "\(Bundle.main.bundleIdentifier ?? "?") / \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")"))
        return probes
    }

    private static func nestedBundleProbes() -> [Probe] {
        let bundles = Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? []
        let names = bundles.map { $0.deletingPathExtension().lastPathComponent }.sorted()
        return [Probe(id: "probe.resourcebundles",
                      title: "Nested resource bundles",
                      state: names.isEmpty ? .info : .pass,
                      detail: names.isEmpty ? "none present" : names.joined(separator: ", "))]
    }

    private static func assetCatalogProbe() -> Probe {
        // SwiftPM puts a target's compiled catalog inside its resource bundle,
        // not (necessarily) at the app root, so search both.
        let roots = [Bundle.main.bundleURL]
            + (Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? [])
        var found: [(String, Int)] = []
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator where url.lastPathComponent == "Assets.car" {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let owner = url.pathComponents.dropLast().last ?? "?"
                found.append((owner + "/Assets.car", size))
            }
        }
        guard let (name, size) = found.first else {
            return Probe(id: "probe.assetcatalog",
                         title: "Compiled asset catalog",
                         state: .fail,
                         detail: "no Assets.car in the app or any nested bundle")
        }
        return Probe(id: "probe.assetcatalog",
                     title: "Compiled asset catalog",
                     state: .pass,
                     detail: "\(name) (\(size) bytes, \(found.count) catalog(s))")
    }

    private static func coreDataModelProbe() -> Probe {
        let roots = [Bundle.main.bundleURL]
            + (Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? [])
        var modelURL: URL?
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) else { continue }
            for case let url as URL in enumerator
            where url.pathExtension == "momd" || url.pathExtension == "mom" {
                modelURL = url
                break
            }
            if modelURL != nil { break }
        }
        guard let url = modelURL else {
            return Probe(id: "probe.coredata",
                         title: "Core Data compiled model",
                         state: .fail,
                         detail: "no .momd/.mom in any bundle")
        }
        do {
            // The iOS 26+ SDK exposes this initialiser as failable and throwing,
            // so the result is optional. Absence is a legitimate probe result.
            guard let model = try NSManagedObjectModel(contentsOf: url) else {
                return Probe(id: "probe.coredata",
                             title: "Core Data compiled model",
                             state: .fail,
                             detail: "\(url.lastPathComponent): initialiser returned nil")
            }
            return Probe(id: "probe.coredata",
                         title: "Core Data compiled model",
                         state: .pass,
                         detail: "\(url.lastPathComponent) loaded, \(model.entities.count) entities")
        } catch {
            return Probe(id: "probe.coredata",
                         title: "Core Data compiled model",
                         state: .fail,
                         detail: "\(url.lastPathComponent) not loadable: \(error.localizedDescription)")
        }
    }

    private static func localizationProbe() -> Probe {
        let roots = [Bundle.main.bundleURL] + (Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? [])
        var total = 0
        for root in roots {
            let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            total += entries.filter { $0.pathExtension == "lproj" }.count
        }
        return Probe(id: "probe.localizations",
                     title: "Localization bundles",
                     state: total > 0 ? .pass : .fail,
                     detail: "\(total) .lproj present")
    }

    private static func classProbe(id: String, title: String, candidates: [String]) -> Probe {
        for candidate in candidates where NSClassFromString(candidate) != nil {
            return Probe(id: id, title: title, state: .pass, detail: "\(candidate) resolved")
        }
        return Probe(id: id, title: title, state: .fail, detail: "not registered at runtime")
    }

    private static func sdWebImageProbe() -> Probe {
        let candidates = ["SDWebImageManager", "SDWebImage.SDWebImageManager",
                          "SDImageCache", "SDWebImage.SDImageCache"]
        for candidate in candidates where NSClassFromString(candidate) != nil {
            return Probe(id: "probe.sdwebimage", title: "SDWebImage",
                         state: .pass, detail: "\(candidate) resolved")
        }
        // The package ships its resource bundle even when no class has been
        // loaded yet; report that separately instead of calling it a failure.
        let bundles = Bundle.main.urls(forResourcesWithExtension: "bundle", subdirectory: nil) ?? []
        if let bundle = bundles.first(where: { $0.lastPathComponent.hasPrefix("SDWebImage") }) {
            return Probe(id: "probe.sdwebimage", title: "SDWebImage", state: .pass,
                         detail: "linked; \(bundle.lastPathComponent) present (no class loaded yet)")
        }
        return Probe(id: "probe.sdwebimage", title: "SDWebImage", state: .fail,
                     detail: "neither a class nor a resource bundle is present")
    }

    private static func uikitProbe() -> Probe {
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        let size = controller.view.systemLayoutSizeFitting(CGSize(width: 320, height: 480))
        return Probe(id: "probe.uikit",
                     title: "UIKit view controller",
                     state: size.width > 0 ? .pass : .fail,
                     detail: "laid out at \(Int(size.width))x\(Int(size.height))")
    }

    private static func dynamicTypeProbe() -> Probe {
        let base = UIFont.systemFont(ofSize: 17)
        let scaled = UIFontMetrics.default.scaledFont(for: base, maximumPointSize: 40)
        return Probe(id: "probe.dynamictype",
                     title: "Dynamic Type scaling",
                     state: scaled.pointSize >= base.pointSize ? .pass : .fail,
                     detail: "17pt -> \(scaled.pointSize)pt")
    }
}

struct ProbeRow: View {
    let probe: Probe

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(probe.state.rawValue)
                .font(.system(.caption, design: .monospaced).bold())
                .foregroundStyle(color)
                .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(probe.title).font(.headline)
                Text(probe.detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(probe.id)
        .accessibilityLabel(probe.accessibilityLabel)
    }

    private var color: Color {
        switch probe.state {
        case .pass: return .green
        case .fail: return .red
        case .info: return .secondary
        }
    }
}

struct RTLRow: View {
    var body: some View {
        HStack {
            Text("القاهرة")
                .accessibilityIdentifier("probe.rtl.arabic")
            Spacer()
            Text("ירושלים")
                .accessibilityIdentifier("probe.rtl.hebrew")
        }
        .environment(\.layoutDirection, .rightToLeft)
        .padding(.vertical, 4)
    }
}

@main
struct QualificationApp: App {
    private let probes = ProbeRunner.all()

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    Section("Linked modules") {
                        ForEach(probes.prefix(2)) { ProbeRow(probe: $0) }
                    }
                    Section("Platform probes") {
                        ForEach(probes.dropFirst(2)) { ProbeRow(probe: $0) }
                    }
                    Section("Right-to-left layout") {
                        RTLRow()
                    }
                }
                .navigationTitle("Wikipedia Qualification")
                .accessibilityIdentifier("screen.probes")
            }
        }
    }
}
