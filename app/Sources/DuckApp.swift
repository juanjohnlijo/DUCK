import SwiftUI

@main
struct DuckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuPanel(m: model)
        } label: {
            MenuBarIcon(icon: model.icon)
        }
        .menuBarExtraStyle(.window)

        Window("DUCK", id: "dashboard") {
            Dashboard(m: model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 540, height: 720)
        .defaultPosition(.center)
    }
}

/// The status item label. It observes only the icon, and because it is always alive
/// it also handles "open the dashboard" requests.
struct MenuBarIcon: View {
    @ObservedObject var icon: IconState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: icon.symbol)
            .onReceive(NotificationCenter.default.publisher(for: .duckShowDashboard)) { _ in
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let dir = ProcessInfo.processInfo.environment["DUCK_SNAPSHOT"] {
            MainActor.assumeIsolated { Snapshot.render(to: dir) }
            exit(0)
        }
        // Show the dashboard on first launch, or when launched by hand (not at login).
        let firstRun = !FileManager.default.fileExists(atPath: AppModel.shared.settingsPath)
        let atLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil
        if firstRun || !atLogin {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { AppModel.shared.showDashboard() }
        }
    }

    /// Opening DUCK.app again (Finder, Spotlight, Raycast) brings up the dashboard.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        AppModel.shared.showDashboard()
        return false
    }
}

/// Developer aid: `DUCK_SNAPSHOT=<dir>` renders the UI to PNGs and exits.
@MainActor
enum Snapshot {
    static func render(to dir: String) {
        let m = AppModel.shared
        func save<V: View>(_ v: V, _ name: String) {
            let r = ImageRenderer(content: v.environment(\.colorScheme, .dark))
            r.scale = 2
            guard let img = r.nsImage, let tiff = img.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        save(MenuPanel(m: m), "menu.png")
        for (i, n) in ["overview", "apps", "tuning", "access", "about"].enumerated() {
            save(Dashboard(m: m, tab: i, snapshot: true).frame(width: 540), "dash-\(n).png")
        }
    }
}
