import AppKit
import SwiftUI

/// About tab: name, logo, version (read from the bundle), features, credit.
struct AboutTab: View {
    static let instagramURL = URL(string: "https://www.instagram.com/juan_jjl_/")!

    /// "0.1.0 (1)" from CFBundleShortVersionString / CFBundleVersion.
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "—"
        let build = info["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }

    private let features = [
        "Real-time speech detection",
        "Lowers music when the other person speaks",
        "Restores music when the conversation pauses",
        "Supports multiple calling apps",
        "Works with any music player",
        "Customisable ducking settings",
        "Smooth audio transitions",
        "Private, on-device processing",
    ]

    var body: some View {
        Panel {
            VStack(alignment: .center, spacing: 12) {
                DotMatrix(text: "DUCK", dot: 6, gap: 3)
                    .padding(.top, 10)
                Text("VERSION \(Self.version)")
                    .font(Theme.mono(10, .medium)).tracking(1.4).foregroundStyle(Theme.dim)
                    .textSelection(.enabled)
                Text("Smart music ducking for uninterrupted conversations.")
                    .font(.system(size: 13)).foregroundStyle(Theme.text.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 6)
            }
            .frame(maxWidth: .infinity)
        }

        Panel {
            Caps("Features")
            VStack(alignment: .leading, spacing: 9) {
                ForEach(features, id: \.self) { f in
                    HStack(spacing: 10) {
                        Circle().fill(Theme.signal).frame(width: 4, height: 4)
                        Text(f).font(.system(size: 12.5)).foregroundStyle(Theme.text.opacity(0.85))
                    }
                }
            }
        }

        VStack(spacing: 5) {
            Caps("Built by Juan", color: Theme.text.opacity(0.8))
            InstagramLink()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}

/// "@juan_jjl_", styled as a link, opens the profile in the default browser.
struct InstagramLink: View {
    @State private var hover = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(AboutTab.instagramURL)
        } label: {
            Text("@juan_jjl_")
                .font(Theme.mono(12, .medium))
                .foregroundStyle(Theme.signal)
                .underline(hover, color: Theme.signal)
        }
        .buttonStyle(.plain)
        .onHover { h in
            hover = h
            if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help(AboutTab.instagramURL.absoluteString)
        .accessibilityAddTraits(.isLink)
    }
}
