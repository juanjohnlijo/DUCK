import SwiftUI
import UniformTypeIdentifiers

/// Small status tag.
struct Badge: View {
    let text: String
    var color: Color = Theme.dim
    var body: some View {
        Text(text.uppercased())
            .font(Theme.mono(8.5, .semibold)).tracking(1)
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2.5)
            .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 1))
    }
}

/// "Start call mode for <app>" / "End call mode". Manual activation for any app.
struct CallModeControl: View {
    @ObservedObject var m: AppModel

    var body: some View {
        if let i = m.manualApp, m.apps.indices.contains(i) {
            HStack(spacing: 10) {
                AppIconView(app: m.apps[i], size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Caps("Call mode", color: Theme.signal)
                    Text(m.apps[i].displayName).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                }
                Spacer()
                Button { m.endManualCall() } label: { Caps("End", color: Theme.text) }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
            }
        } else {
            Menu {
                ForEach(m.apps.filter(\.enabled)) { a in
                    Button(a.displayName) { m.startManualCall(a.id) }
                }
                if m.apps.filter(\.enabled).isEmpty { Text("Enable an app in Calling Apps") }
            } label: {
                HStack {
                    Image(systemName: "phone.arrow.up.right").font(.system(size: 11))
                    Text("START CALL MODE…").font(Theme.mono(10.5, .semibold)).tracking(1.2)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Theme.dim)
                }
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.line))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help("Tell DUCK you're on a call in an app it can't detect by itself")
        }
    }
}

// MARK: - Calling Apps tab

struct AppsTab: View {
    @ObservedObject var m: AppModel
    @State private var expanded: String?
    @State private var siteName = ""
    @State private var siteHost = ""
    @State private var addError = ""

    var body: some View {
        Panel {
            HStack {
                Caps("Calling apps")
                Spacer()
                Caps("\(m.apps.filter(\.enabled).count) on")
            }
            Text("DUCK watches for calls in the apps you turn on here. A call is detected when one of them starts using the microphone.")
                .font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if m.apps.isEmpty {
                Text("No apps yet. Add one below.").font(.system(size: 12)).foregroundStyle(Theme.dim)
            }
            ForEach(Array(m.apps.enumerated()), id: \.element.id) { i, app in
                if i > 0 { Divider().overlay(Theme.line) }
                AppRow(m: m, app: app, index: i, expanded: expanded == app.id) {
                    withAnimation(.easeOut(duration: 0.18)) { expanded = expanded == app.id ? nil : app.id }
                }
            }
        }

        Panel {
            Caps("Add an app")
            let available = m.catalog.filter { c in !m.apps.contains { $0.id == c.id } }
            if !available.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    ForEach(available) { c in
                        Button { m.addApp(c.id) } label: {
                            HStack(spacing: 8) {
                                AppIconView(app: c, size: 20)
                                Text(c.displayName).font(.system(size: 12)).foregroundStyle(Theme.text).lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.dim)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.04)))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Divider().overlay(Theme.line)
            Caps("Custom")
            KeyButton(title: "Choose an app…") { pickApp() }
            HStack(spacing: 8) {
                field("Name", $siteName).frame(width: 120)
                field("Web address, e.g. meet.jit.si", $siteHost)
                Button {
                    let host = siteHost
                    addError = m.addCustomSite(name: siteName.isEmpty ? host : siteName, host: host) ?? ""
                    if addError.isEmpty { siteName = ""; siteHost = "" }
                } label: { Caps("Add", color: siteHost.isEmpty ? Theme.faint : Theme.signal) }
                    .buttonStyle(.plain).disabled(siteHost.isEmpty)
            }
            if !addError.isEmpty { Text(addError).font(.system(size: 11)).foregroundStyle(Theme.signal) }
        }

        Panel {
            Caps("What the tags mean")
            legend("Verified", Theme.ok, "DUCK has heard the other person in a call from this app on this Mac.")
            legend("Auto · untested", Theme.text, "Should be detected automatically, but no call from it has been seen on this Mac yet.")
            legend("Experimental", Theme.signal, "Its call audio runs in a macOS system service. Detection or listening may not work.")
            legend("Manual", Theme.dim, "Not detected automatically. Use Start call mode.")
            Text("Any app can be started by hand with Start call mode. DUCK then listens to that app's audio, or to the browser it's running in.")
                .font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func legend(_ tag: String, _ c: Color, _ s: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Badge(text: tag, color: c).frame(width: 118, alignment: .leading)
            Text(s).font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(_ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain).font(.system(size: 12))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.line))
    }

    private func pickApp() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.prompt = "Add"
        p.message = "Choose the app you make calls with"
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK, let url = p.url {
            addError = m.addCustomApp(at: url) ?? ""
        }
    }
}

/// One app in the list: icon, name, tags, live status, toggle, and its settings when expanded.
struct AppRow: View {
    @ObservedObject var m: AppModel
    let app: CallApp
    let index: Int
    let expanded: Bool
    let toggleExpanded: () -> Void

    private var inCall: Bool { m.callActive && m.callApp == index }
    private var inCallMode: Bool { m.manualApp == index }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                AppIconView(app: app, size: 30).opacity(app.enabled ? 1 : 0.45)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(app.displayName).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(app.enabled ? Theme.text : Theme.dim)
                        supportBadge
                        if inCall { Badge(text: m.speaking ? "Speaking" : "In call", color: Theme.signal) }
                        else if inCallMode { Badge(text: "Call mode", color: Theme.signal) }
                    }
                    Text(status).font(Theme.mono(10)).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer()
                Button(action: toggleExpanded) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 12))
                        .foregroundStyle(expanded ? Theme.signal : Theme.dim).frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Configure \(app.displayName)")
                Switch(isOn: bind(\.enabled))
            }

            if expanded { config.transition(.opacity.combined(with: .move(edge: .top))) }
        }
        .padding(.vertical, 2)
    }

    private var status: String {
        if !app.enabled { return "Off" }
        var s = app.detectionSummary
        if m.runningApps.contains(index) && !inCall { s += " · running" }
        return s
    }

    @ViewBuilder private var supportBadge: some View {
        switch app.support {
        case "discontinued": Badge(text: "Discontinued", color: Theme.signal)
        case "experimental": Badge(text: "Experimental", color: Theme.signal)
        default:
            if !app.autoDetect { Badge(text: "Manual") }
            else if app.verified { Badge(text: "Verified", color: Theme.ok) }
            else { Badge(text: app.isCustom ? "Custom" : "Auto · untested", color: Theme.text.opacity(0.7)) }
        }
    }

    @ViewBuilder private var config: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !app.note.isEmpty {
                Text(app.note).font(.system(size: 11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Caps("Detection")
                Segmented(options: ["Automatic", "Manual only"], selection: Binding(
                    get: { app.autoDetect ? 0 : 1 }, set: { v in modify { $0.autoDetect = v == 0 } }))
            }
            VStack(alignment: .leading, spacing: 6) {
                Caps("Ducking")
                Segmented(options: ["Default", "When they speak", "Whole call"], selection: Binding(
                    get: { app.duckMode + 1 }, set: { v in modify { $0.duckMode = v - 1 } }))
            }
            ToggleRow(title: "Own duck level", hint: app.duckLevel < 0 ? "Uses the main duck level (\(pct(m.duckLevel)))." : "",
                      isOn: Binding(get: { app.duckLevel >= 0 }, set: { on in modify { $0.duckLevel = on ? m.duckLevel : -1 } }))
            if app.duckLevel >= 0 {
                SliderRow(title: "Duck level", hint: "", value: Binding(get: { app.duckLevel }, set: { v in modify { $0.duckLevel = v } }),
                          range: 0...1, step: 0.01, format: pct)
            }
            if !app.bundles.isEmpty || !app.sites.isEmpty {
                Text((app.bundles + app.sites).joined(separator: "  ·  "))
                    .font(Theme.mono(9.5)).foregroundStyle(Theme.faint).lineLimit(2)
            }
            HStack(spacing: 8) {
                if inCallMode { KeyButton(title: "End call mode") { m.endManualCall() } }
                else { KeyButton(title: "Start call mode", accent: false) { m.startManualCall(app.id) }.disabled(!app.enabled).opacity(app.enabled ? 1 : 0.4) }
                KeyButton(title: "Remove") { m.removeApp(app.id) }
            }
        }
        .padding(.leading, 42)
    }

    private func modify(_ f: (inout CallApp) -> Void) {
        var a = app
        f(&a)
        m.updateApp(a)
    }

    private func bind(_ kp: WritableKeyPath<CallApp, Bool>) -> Binding<Bool> {
        Binding(get: { app[keyPath: kp] }, set: { v in modify { $0[keyPath: kp] = v } })
    }
}
