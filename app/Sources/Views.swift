import SwiftUI

/// Map a dB value to 0…1 for meters (-80 dB … -10 dB).
func meterPos(_ db: Double) -> Double { min(max((db + 80) / 70, 0), 1) }
/// Speech threshold for the current sensitivity (mirrors the Rust VAD).
func thresholdDB(_ sens: Double) -> Double { -34 + (-62 + 34) * sens }

// MARK: - Live readout shared by menu panel and dashboard

/// The live voice bar. Observes only the fast meter state, so a level change redraws this bar alone.
struct VoiceMeter: View {
    @ObservedObject var meters: MeterState
    let callActive: Bool, speaking: Bool, sensitivity: Double

    var body: some View {
        SegmentBar(value: callActive ? meterPos(meters.voiceDB) : 0, segments: 32,
                   color: speaking ? Theme.signal : Theme.text.opacity(0.75),
                   marker: meterPos(thresholdDB(sensitivity)), height: 8)
    }
}

struct LiveReadout: View {
    @ObservedObject var m: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Caps("Music")
                    HStack(alignment: .lastTextBaseline, spacing: 2) {
                        Text("\(Int((m.musicGain * 100).rounded()))")
                            .font(.system(size: 46, weight: .ultraLight, design: .monospaced))
                            .foregroundStyle(m.musicGain < 0.98 ? Theme.signal : Theme.text)
                            .contentTransition(.numericText())
                            .animation(.easeOut(duration: 0.1), value: Int(m.musicGain * 100))
                        Text("%").font(Theme.mono(14)).foregroundStyle(Theme.dim)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Caps("Ducks to")
                    Text(pct(m.duckLevel)).font(Theme.mono(15, .medium)).foregroundStyle(Theme.text)
                }
            }
            SegmentBar(value: m.musicGain, color: m.musicGain < 0.98 ? Theme.signal : Theme.text, marker: m.duckLevel)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Caps("Their voice")
                    Spacer()
                    Text(m.callActive ? (m.speaking ? "SPEAKING" : "SILENT") : "—")
                        .font(Theme.mono(9.5, .semibold)).tracking(1.2)
                        .foregroundStyle(m.speaking ? Theme.signal : Theme.dim)
                }
                VoiceMeter(meters: m.meters, callActive: m.callActive, speaking: m.speaking, sensitivity: m.sensitivity)
            }
            .opacity(m.speechMode ? 1 : 0.35)
        }
    }
}

// MARK: - Menu bar panel

struct MenuPanel: View {
    @ObservedObject var m: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DotMatrix(text: "DUCK", dot: 2.6, gap: 1.3)
                Spacer()
                StatusPill(phase: m.phase, detail: m.callActive ? m.callSource : "")
            }

            Panel { LiveReadout(m: m) }

            Panel {
                ToggleRow(title: "Automatic ducking", hint: m.speechMode ? "Lowers music while the other person talks" : "Lowers music for the whole call", isOn: $m.autoEnabled)
                Divider().overlay(Theme.line)
                SliderRow(title: "Duck level", hint: "", value: $m.duckLevel, range: 0...1, step: 0.01, format: pct)
            }

            HStack(spacing: 8) {
                KeyButton(title: "Duck now", accent: m.override == 1) { m.manualDuck() }
                KeyButton(title: "Restore") { m.manualRestore() }
                if m.override != 0 { KeyButton(title: "Auto") { m.resumeAuto() } }
            }

            CallModeControl(m: m)

            Notices(m: m)

            HStack {
                Button { openDashboard() } label: { Caps("Open DUCK", color: Theme.text) }.buttonStyle(.plain)
                Spacer()
                Button { NSApp.terminate(nil) } label: { Caps("Quit") }.buttonStyle(.plain)
            }
            .padding(.horizontal, 2)
        }
        .padding(14)
        .frame(width: 330)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
    }

    private func openDashboard() {
        openWindow(id: "dashboard")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Warnings and hints, only when there is something to say.
struct Notices: View {
    @ObservedObject var m: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if m.permission == .denied {
                notice("System Audio Recording is off, so DUCK can't change music volume.", action: "Fix") {
                    m.openPrivacySettings("Privacy_AudioCapture")
                }
            }
            if !m.errorText.isEmpty { notice(m.errorText) }
            if !m.note.isEmpty { notice(m.note) }
            if m.callActive && m.callIsBrowser {
                notice("Music playing in the same browser as the call can't be ducked separately. Play music in another app.")
            }
        }
    }

    private func notice(_ s: String, action: String? = nil, _ run: (() -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(Theme.signal).frame(width: 5, height: 5).padding(.top, 5)
            Text(s).font(.system(size: 11)).foregroundStyle(Theme.text.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let action, let run {
                Button(action: run) { Caps(action, color: Theme.signal) }.buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Dashboard window

struct Dashboard: View {
    @ObservedObject var m: AppModel
    @State var tab = 0
    var snapshot = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                DotMatrix(text: "DUCK", dot: 4, gap: 2)
                Spacer()
                StatusPill(phase: m.phase, detail: m.callActive ? m.callSource : (m.engineRunning ? m.outputDevice : ""))
            }
            .padding(.horizontal, 22).padding(.top, 34).padding(.bottom, 16)

            Segmented(options: ["Overview", "Apps", "Tuning", "Access", "About"], selection: $tab)
                .padding(.horizontal, 22).padding(.bottom, 14)

            if snapshot { content } else { ScrollView { content } }
        }
        .frame(width: 540)
        .frame(minHeight: 560, idealHeight: 720, maxHeight: .infinity)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
    }

    private var content: some View {
        VStack(spacing: 12) {
            switch tab {
            case 0: overview
            case 1: AppsTab(m: m)
            case 2: tuning
            case 3: access
            default: AboutTab()
            }
        }
        .padding(.horizontal, 22).padding(.bottom, 22)
    }

    private var enabledNames: String {
        let n = m.apps.filter(\.enabled).map(\.displayName)
        return n.isEmpty ? "none" : n.joined(separator: ", ")
    }

    // Overview
    @ViewBuilder private var overview: some View {
        Panel { LiveReadout(m: m) }
        Panel {
            ToggleRow(title: "Automatic ducking", hint: "Detect calls in your enabled apps (\(enabledNames)) and lower music on its own.", isOn: $m.autoEnabled)
            Divider().overlay(Theme.line)
            VStack(alignment: .leading, spacing: 8) {
                Caps("Mode")
                Segmented(options: ["When they speak", "Whole call"], selection: Binding(
                    get: { m.speechMode ? 0 : 1 }, set: { m.speechMode = $0 == 0 }))
            }
            Divider().overlay(Theme.line)
            SliderRow(title: "Duck level", hint: "Music volume while ducked.", value: $m.duckLevel, range: 0...1, step: 0.01, format: pct)
        }
        HStack(spacing: 8) {
            KeyButton(title: "Duck now", accent: m.override == 1) { m.manualDuck() }
            KeyButton(title: "Restore") { m.manualRestore() }
            KeyButton(title: "Resume auto") { m.resumeAuto() }
        }
        CallModeControl(m: m)
        Notices(m: m)
        Panel {
            Caps("How it works")
            Text("DUCK watches which apps use the microphone. When one of your calling apps (or a browser with one of their sites open) starts using it, a call has begun. DUCK then listens to the call's output — the other person's voice, never your microphone — and lowers every other app's audio while they speak. Nothing is recorded or stored.")
                .font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    // Tuning
    @ViewBuilder private var tuning: some View {
        Panel {
            Caps("Speech detection")
            SliderRow(title: "Sensitivity", hint: "Higher reacts to quieter voices. Lower ignores more background noise.",
                      value: $m.sensitivity, range: 0...1, step: 0.01, format: pct)
            SliderRow(title: "Minimum speech", hint: "How long they must speak before music ducks.",
                      value: $m.minSpeechMs, range: 0...600, step: 10, format: ms)
            SliderRow(title: "Silence delay", hint: "Quiet time before music starts coming back.",
                      value: $m.holdMs, range: 0...3000, step: 50, format: ms)
        }
        Panel {
            Caps("Transitions")
            SliderRow(title: "Attack · fade down", hint: "How quickly music lowers.",
                      value: $m.attackMs, range: 10...2000, step: 10, format: ms)
            SliderRow(title: "Release · fade up", hint: "How quickly music returns.",
                      value: $m.releaseMs, range: 50...5000, step: 50, format: ms)
        }
        Panel {
            ToggleRow(title: "Launch at login", hint: m.loginItemStatus, isOn: $m.launchAtLogin)
        }
        HStack { Spacer(); Button { m.resetDefaults() } label: { Caps("Reset to defaults") }.buttonStyle(.plain) }
    }

    // Access
    @ViewBuilder private var access: some View {
        Panel {
            HStack {
                Caps("System audio recording")
                Spacer()
                Caps(m.permission == .authorized ? "Granted" : m.permission == .denied ? "Off" : "Not asked",
                     color: m.permission == .authorized ? Theme.ok : Theme.signal)
            }
            Text("Required. macOS has no per-app volume control, so DUCK uses Process Taps (macOS 14.2+): it reroutes other apps' audio through itself to change their volume, and reads the call app's output to hear when the other person speaks. Audio stays in memory for a few milliseconds and is never saved.")
                .font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            if m.permission == .denied {
                // After "Don't Allow", macOS never asks again: the only way back is System Settings.
                Text("You turned this off. Turn DUCK on in Privacy & Security › Screen & System Audio Recording.")
                    .font(.system(size: 12)).foregroundStyle(Theme.text.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                KeyButton(title: "Open settings", accent: true) { m.openPrivacySettings("Privacy_AudioCapture") }
            } else {
                HStack(spacing: 8) {
                    KeyButton(title: "Request access", accent: m.permission != .authorized) { m.requestPermission() }
                    KeyButton(title: "Open settings") { m.openPrivacySettings("Privacy_AudioCapture") }
                }
            }
        }
        Panel {
            Caps("Automation · browsers")
            Text("To tell an Instagram call from other mic use in a browser, DUCK reads the browser's tab addresses, and only while that browser is using the microphone. macOS asks once per browser. Firefox doesn't allow this.")
                .font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            KeyButton(title: "Open automation settings") { m.openPrivacySettings("Privacy_Automation") }
        }
        Panel {
            Caps("Limits")
            VStack(alignment: .leading, spacing: 6) {
                bullet("Music in the same browser as the call (e.g. YouTube Music in Chrome while on an Instagram call in Chrome) is one audio process to macOS. It can't be ducked separately, and it can confuse speech detection.")
                bullet("Native apps are detected by their microphone use. Web calls need the site open in Chrome, Safari, Arc, Brave, Edge, Vivaldi or Opera. Firefox needs Start call mode.")
                bullet("FaceTime and iPhone calls relayed to the Mac run in a macOS system service, not the FaceTime app. Support is experimental.")
                bullet("The other person's voice comes from the call app's output. Your microphone is never analysed.")
                bullet("Switching output device mid-call rebuilds the audio route. Expect a short gap.")
            }
        }
    }

    private func bullet(_ s: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("—").font(Theme.mono(11)).foregroundStyle(Theme.faint)
            Text(s).font(.system(size: 12)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
        }
    }
}
