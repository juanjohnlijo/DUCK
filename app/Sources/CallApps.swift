import AppKit
import SwiftUI

/// What the Rust core stores per app.
struct AppConfig: Codable, Equatable {
    var id: String
    var enabled: Bool
    var autoDetect: Bool
    var duckMode: Int      // -1 global, 0 when they speak, 1 whole call
    var duckLevel: Double  // < 0 global
    var verified: Bool
    var name: String
    var bundleId: String
    var host: String
}

/// One calling app as the UI sees it: config plus facts from the built-in catalog.
struct CallApp: Codable, Identifiable, Equatable {
    var id: String
    var enabled: Bool
    var autoDetect: Bool
    var duckMode: Int
    var duckLevel: Double
    var verified: Bool
    var name: String
    var bundleId: String
    var host: String
    var displayName: String
    var support: String    // automatic | experimental | discontinued | custom
    var note: String
    var bundles: [String]
    var sites: [String]

    var config: AppConfig {
        AppConfig(id: id, enabled: enabled, autoDetect: autoDetect, duckMode: duckMode, duckLevel: duckLevel,
                  verified: verified, name: name, bundleId: bundleId, host: host)
    }

    static func custom(name: String) -> CallApp {
        CallApp(id: "custom-\(UUID().uuidString.prefix(8).lowercased())", enabled: true, autoDetect: true, duckMode: -1,
                duckLevel: -1, verified: false, name: name, bundleId: "", host: "", displayName: name,
                support: "custom", note: "", bundles: [], sites: [])
    }

    var isCustom: Bool { support == "custom" }
    var hasWeb: Bool { !sites.isEmpty }

    /// URL of the installed native app, if any.
    var installedURL: URL? { AppIconCache.url(for: bundles) }
    var isInstalled: Bool { installedURL != nil }

    /// Plain statement of how DUCK detects this app's calls on this Mac.
    var detectionSummary: String {
        if support == "discontinued" { return "Discontinued service" }
        if !autoDetect { return "Manual only. Start call mode yourself." }
        var ways: [String] = []
        if isInstalled { ways.append("app") }
        if hasWeb { ways.append("web (\(sites[0]))") }
        if ways.isEmpty { return bundles.isEmpty ? "Automatic" : "Automatic once installed" }
        return "Automatic · " + ways.joined(separator: " + ")
    }
}

/// App icons, looked up once per bundle ID.
enum AppIconCache {
    private static var urls: [String: URL?] = [:]
    private static var icons: [String: NSImage] = [:]

    static func url(for bundles: [String]) -> URL? {
        for b in bundles {
            if let cached = urls[b] { if let u = cached { return u } else { continue } }
            let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b)
            urls[b] = u
            if let u { return u }
        }
        return nil
    }

    static func icon(for app: CallApp) -> NSImage? {
        guard let u = url(for: app.bundles) else { return nil }
        if let i = icons[u.path] { return i }
        let i = NSWorkspace.shared.icon(forFile: u.path)
        icons[u.path] = i
        return i
    }
}

/// Real icon if the app is installed, else a monogram tile (no imitation logos).
struct AppIconView: View {
    let app: CallApp
    var size: CGFloat = 30

    var body: some View {
        if let img = AppIconCache.icon(for: app) {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Color.white.opacity(0.06))
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).strokeBorder(Theme.line)
                if app.hasWeb && app.bundles.isEmpty {
                    Image(systemName: "globe").font(.system(size: size * 0.42, weight: .light)).foregroundStyle(Theme.dim)
                } else {
                    Text(String(app.displayName.prefix(1)).uppercased())
                        .font(.system(size: size * 0.45, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text)
                }
            }
            .frame(width: size, height: size)
        }
    }
}
