import AppKit
import CoreAudio
import Foundation
import ServiceManagement
import SwiftUI

enum DuckKey: UInt32 {
    case auto = 0, mode, duckLevel, sensitivity, attack, release, hold, minSpeech, otherApps, launchAtLogin
}

/// The fast-changing live voice level, observed only by the small meter view.
final class MeterState: ObservableObject {
    @Published var voiceDB: Double = -120
}

final class IconState: ObservableObject {
    @Published var symbol = "bird"
}

extension Notification.Name {
    static let duckShowDashboard = Notification.Name("duck.showDashboard")
}

enum DuckPhase: Equatable {
    case idle, listening, ducking, manual
    var label: String {
        switch self {
        case .idle: "STANDBY"
        case .listening: "IN CALL"
        case .ducking: "DUCKING"
        case .manual: "MANUAL"
        }
    }
}

/// App state + control loop. Rust owns settings, detection rules and DSP;
/// this class wires them to CoreAudio, AppleScript and the UI.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // Settings mirror (source of truth is the Rust core).
    @Published var autoEnabled = true { didSet { set(.auto, autoEnabled ? 1 : 0) } }
    @Published var speechMode = true { didSet { set(.mode, speechMode ? 0 : 1) } }
    @Published var duckLevel: Double = 0.2 { didSet { set(.duckLevel, duckLevel) } }
    @Published var sensitivity: Double = 0.55 { didSet { set(.sensitivity, sensitivity) } }
    @Published var attackMs: Double = 120 { didSet { set(.attack, attackMs) } }
    @Published var releaseMs: Double = 900 { didSet { set(.release, releaseMs) } }
    @Published var holdMs: Double = 600 { didSet { set(.hold, holdMs) } }
    @Published var minSpeechMs: Double = 120 { didSet { set(.minSpeech, minSpeechMs) } }
    @Published var launchAtLogin = false { didSet { if !loading { applyLaunchAtLogin() } } }

    // Live state.
    @Published private(set) var phase: DuckPhase = .idle
    @Published private(set) var callActive = false
    @Published private(set) var callSource = ""
    @Published private(set) var callIsBrowser = false
    @Published private(set) var speaking = false
    /// Live levels change ~20×/s; they are not @Published here (that would redraw every view
    /// observing the model). The voice meter observes `meters` instead.
    private(set) var voiceDB: Double = -120 { didSet { if meters.voiceDB != voiceDB { meters.voiceDB = voiceDB } } }
    private(set) var floorDB: Double = -70
    let meters = MeterState()
    @Published private(set) var musicGain: Double = 1
    @Published private(set) var override: UInt32 = 0
    @Published private(set) var engineRunning = false
    @Published private(set) var outputDevice = ""
    @Published private(set) var note = ""
    @Published private(set) var errorText = ""
    @Published private(set) var permission: AudioCapturePermission.Status = .unknown
    @Published private(set) var loginItemStatus = ""

    // Calling apps.
    @Published private(set) var apps: [CallApp] = []
    @Published private(set) var catalog: [CallApp] = []
    /// App index the user started call mode for (manual activation), if any.
    @Published private(set) var manualApp: Int?
    /// App index of the current call (-1 if unknown / none).
    @Published private(set) var callApp: Int = -1
    /// Apps whose native process is currently known to the audio system.
    @Published private(set) var runningApps: Set<Int> = []

    /// Separate tiny observable for the menu bar icon: the status item only redraws on phase changes.
    let icon = IconState()

    private let engine = TapEngine()
    private let detector = CallDetector()
    private let detectQueue = DispatchQueue(label: "duck.detect", qos: .utility)
    private var detectTimer: Timer?
    private var meterTimer: Timer?
    private var saveWork: DispatchWorkItem?
    private var deviceListener: CAListener?
    private var loading = true
    private var lastCallProcesses: [AudioObjectID] = []
    private var lastLog = Date.distantPast
    private let startTime = Date()

    let settingsPath: String = {
        // DUCK_SETTINGS_DIR lets tests run without touching the real settings.
        let dir = ProcessInfo.processInfo.environment["DUCK_SETTINGS_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DUCK", isDirectory: true)
        return dir.appendingPathComponent("settings.json").path
    }()

    private init() {
        duck_settings_load(settingsPath)
        pullSettings()
        catalog = Self.decode(duck_catalog_json())
        pullApps()
        if let id = ProcessInfo.processInfo.environment["DUCK_TEST_MANUAL"] { // testing aid
            DispatchQueue.main.async { self.startManualCall(id) }
        }
        loading = false
        refreshPermission()
        refreshLoginItem()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        Log.write("DUCK \(version) started. permission=\(permission) apps=\(apps.filter(\.enabled).map(\.id)) settings=\(settingsPath)")
        // Ask for System Audio Recording up front, on first launch, instead of in the middle
        // of the first call (the system prompt blocks audio setup until it is answered).
        if permission == .unknown && ProcessInfo.processInfo.environment["DUCK_SNAPSHOT"] == nil {
            requestPermission()
        }

        detectTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.detectTick() }
        }
        detectTimer?.tolerance = 0.2
        if let t = detectTimer { RunLoop.main.add(t, forMode: .common) } // keep firing while a menu is open
        deviceListener = CAListener(CA.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            Task { @MainActor in self?.outputDeviceChanged() }
        }
        outputDevice = CA.deviceName(CA.defaultOutputDevice()) ?? ""
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.engine.stop() }
        }
    }

    // MARK: settings

    private func set(_ k: DuckKey, _ v: Double) {
        guard !loading else { return }
        duck_set(k.rawValue, Float(v))
        scheduleSave()
        reconcile()
    }

    private func pullSettings() {
        loading = true
        autoEnabled = duck_get(DuckKey.auto.rawValue) != 0
        speechMode = duck_get(DuckKey.mode.rawValue) == 0
        duckLevel = Double(duck_get(DuckKey.duckLevel.rawValue))
        sensitivity = Double(duck_get(DuckKey.sensitivity.rawValue))
        attackMs = Double(duck_get(DuckKey.attack.rawValue))
        releaseMs = Double(duck_get(DuckKey.release.rawValue))
        holdMs = Double(duck_get(DuckKey.hold.rawValue))
        minSpeechMs = Double(duck_get(DuckKey.minSpeech.rawValue))
        launchAtLogin = duck_get(DuckKey.launchAtLogin.rawValue) != 0
        loading = false
    }

    func resetDefaults() {
        let keepApps = duck_apps_json()
        duck_settings_reset()
        if let keepApps { duck_apps_set_json(keepApps); duck_free_string(keepApps) } // reset tuning, not the app list
        pullSettings()
        scheduleSave()
    }

    // MARK: calling apps

    private static func decode(_ p: UnsafeMutablePointer<CChar>?) -> [CallApp] {
        guard let p else { return [] }
        defer { duck_free_string(p) }
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase
        return (try? d.decode([CallApp].self, from: Data(String(cString: p).utf8))) ?? []
    }

    private func pullApps() { apps = Self.decode(duck_apps_json()) }

    /// Write a modified list back to the core, persist, and re-read the clean version.
    private func pushApps(_ list: [CallApp]) {
        let e = JSONEncoder(); e.keyEncodingStrategy = .convertToSnakeCase
        guard let data = try? e.encode(list.map(\.config)), let json = String(data: data, encoding: .utf8) else { return }
        let manualID = manualApp.flatMap { apps.indices.contains($0) ? apps[$0].id : nil }
        duck_apps_set_json(json)
        pullApps()
        if let manualID { manualApp = apps.firstIndex { $0.id == manualID && $0.enabled } }
        scheduleSave()
    }

    func addApp(_ catalogID: String) {
        guard !apps.contains(where: { $0.id == catalogID }), let c = catalog.first(where: { $0.id == catalogID }) else { return }
        pushApps(apps + [c])
    }

    /// Add a native app the catalog doesn't know, by its .app bundle.
    func addCustomApp(at url: URL) -> String? {
        guard let b = Bundle(url: url), let bid = b.bundleIdentifier else { return "That doesn't look like an app." }
        if let existing = apps.first(where: { $0.bundles.contains { bid == $0 || bid.hasPrefix($0 + ".") } }) {
            return "\(existing.displayName) is already on your list."
        }
        let name = (b.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (b.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
        var c = CallApp.custom(name: name)
        c.bundleId = bid
        pushApps(apps + [c])
        return nil
    }

    /// Add a calling website the catalog doesn't know.
    func addCustomSite(name: String, host: String) -> String? {
        var c = CallApp.custom(name: name)
        c.host = host
        let before = apps.count
        pushApps(apps + [c])
        return apps.count > before ? nil : "Enter a web address like meet.jit.si"
    }

    func removeApp(_ id: String) {
        if let m = manualApp, apps.indices.contains(m), apps[m].id == id { endManualCall() }
        pushApps(apps.filter { $0.id != id })
    }

    func updateApp(_ app: CallApp) {
        pushApps(apps.map { $0.id == app.id ? app : $0 })
    }

    /// Manual activation: "I'm on a call in this app". Works for every app, including ones
    /// DUCK can't detect on its own. Ends with endManualCall().
    func startManualCall(_ id: String) {
        guard let i = apps.firstIndex(where: { $0.id == id }) else { return }
        manualApp = i
        Log.write("Manual call mode: \(apps[i].displayName)")
        detectTick()
    }

    func endManualCall() {
        guard manualApp != nil else { return }
        manualApp = nil
        Log.write("Manual call mode ended")
        // End the call now rather than after the 2.5 s auto-detection grace period.
        duck_session_reset()
        if callActive { Log.write("Call ended: \(callSource)") }
        update(\.callActive, false)
        update(\.callApp, -1)
        applyProfile(for: -1, manual: false)
        if override == 2 { setOverride(0) }
        reconcile()
        detectTick()
    }

    private func applyProfile(for idx: Int, manual: Bool) {
        if apps.indices.contains(idx) {
            let a = apps[idx]
            duck_set_profile(Int32(a.duckMode), Float(a.duckLevel))
        } else {
            duck_set_profile(-1, -1)
        }
        duck_set_manual_session(manual)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let path = settingsPath
        let w = DispatchWorkItem { _ = duck_settings_save(path) }
        saveWork = w
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    private func applyLaunchAtLogin() {
        duck_set(DuckKey.launchAtLogin.rawValue, launchAtLogin ? 1 : 0)
        scheduleSave()
        do {
            if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            errorText = "Launch at login: \(error.localizedDescription)"
        }
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        switch SMAppService.mainApp.status {
        case .enabled: loginItemStatus = "Enabled"
        case .requiresApproval: loginItemStatus = "Needs approval in System Settings › General › Login Items"
        case .notRegistered: loginItemStatus = "Off"
        case .notFound: loginItemStatus = "Move DUCK.app to Applications first"
        @unknown default: loginItemStatus = ""
        }
    }

    // MARK: manual controls

    /// Duck now, regardless of calls.
    func manualDuck() { setOverride(1) }

    /// Bring music back now. During a call this holds full volume until the call ends.
    func manualRestore() { setOverride(callActive ? 2 : 0) }

    /// Return to automatic behaviour.
    func resumeAuto() { setOverride(0) }

    private func setOverride(_ o: UInt32) {
        duck_set_override(o)
        override = o
        reconcile()
    }

    // MARK: permissions

    func refreshPermission() {
        // Snapshot mode runs the binary from a shell, where TCC answers for the parent process;
        // DUCK_SNAPSHOT_PERMISSION lets the UI be rendered in a given permission state.
        let env = ProcessInfo.processInfo.environment
        if env["DUCK_SNAPSHOT"] != nil, let forced = env["DUCK_SNAPSHOT_PERMISSION"] {
            permission = forced == "denied" ? .denied : forced == "authorized" ? .authorized : .unknown
            return
        }
        permission = AudioCapturePermission.status()
    }

    func requestPermission() {
        AudioCapturePermission.request { [weak self] _ in self?.refreshPermission() }
    }

    func openPrivacySettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: control loop

    private var scanInFlight = false
    private var lastTrace = ""

    private func detectTick() {
        // One scan at a time: if a browser is slow to answer, don't queue up stale scans.
        guard !scanInFlight else { return }
        scanInFlight = true
        let detector = self.detector
        let names = apps.map(\.displayName)
        let manual = manualApp
        detectQueue.async {
            let d = detector.scan(names: names, manualApp: manual)
            DispatchQueue.main.async {
                self.scanInFlight = false
                guard manual == self.manualApp else { return } // call mode changed while scanning
                self.apply(detection: d)
            }
        }
        if Int(Date().timeIntervalSince(startTime)) % 10 == 0 { refreshPermission() }
    }

    private func apply(detection d: Detection) {
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        let r = duck_session_update(now, d.detected, d.source)
        let active = r & 1 != 0, changed = r & 2 != 0
        if d.detected {
            lastCallProcesses = d.callProcesses
            update(\.callIsBrowser, d.isBrowser)
            if d.appIndex != callApp || (active && changed) {
                update(\.callApp, d.appIndex)
                applyProfile(for: d.appIndex, manual: d.manual)
            }
        }
        update(\.note, d.note)
        update(\.runningApps, d.running)
        if !d.trace.isEmpty && d.trace != lastTrace { // log what detection saw, only when it changes
            lastTrace = d.trace
            Log.write("Detect: \(d.trace)")
        }
        if changed {
            var buf = [CChar](repeating: 0, count: 128)
            duck_session_source(&buf, 128)
            callSource = String(cString: buf)
            Log.write(active ? "Call started: \(callSource)" : "Call ended: \(callSource)")
            if !active && override == 2 { setOverride(0) } // manual restore lasts one call
            if !active { update(\.callApp, -1); applyProfile(for: -1, manual: false) }
        } else if active && d.detected && !d.source.isEmpty && d.source != callSource {
            callSource = d.source
        }
        update(\.callActive, active)
        reconcile()
    }

    /// Start or stop the audio engine so it only runs while it can matter.
    private func reconcile() {
        let wants = duck_wants_duck()
        // In "when they speak" mode the engine runs for the whole call so it can listen.
        let needed = wants || (callActive && (autoEnabled || manualApp != nil))
        let settled = musicGain > 0.999 && !wants

        if needed && !engineRunning {
            startEngine()
        } else if engineRunning && callActive && !lastCallProcesses.isEmpty && Set(lastCallProcesses) != engine.callObjects
                    && (settled || !engine.hasCallTap) {
            // Rebuild when the call's audio processes change. If DUCK has no call audio yet
            // (call mode started before the call made sound), attach right away, even mid-duck:
            // the music level is carried over the rebuild.
            Log.write("Call processes changed, rebuilding taps")
            startEngine()
        } else if !needed && engineRunning && settled {
            stopEngine()
        }
        updatePhase()
    }

    private func startEngine() {
        refreshPermission()
        if permission == .denied {
            errorText = "DUCK needs System Audio Recording access to control music volume."
            Log.write("Engine not started: System Audio Recording is denied")
            return
        }
        do {
            try engine.start(callProcesses: callActive ? lastCallProcesses : [])
            engineRunning = true
            errorText = ""
            outputDevice = engine.deviceName
            Log.write("Engine started: device=\(engine.deviceName) sr=\(engine.sampleRate) callTap=\(engine.hasCallTap) procs=\(lastCallProcesses)")
            startMeters()
        } catch {
            engineRunning = false
            errorText = error.localizedDescription
            Log.write("Engine start failed: \(error.localizedDescription)")
        }
    }

    private func stopEngine() {
        engine.stop()
        engineRunning = false
        musicGain = 1
        speaking = false
        voiceDB = -120
        meterTimer?.invalidate(); meterTimer = nil
        Log.write("Engine stopped")
        updatePhase()
    }

    private func outputDeviceChanged() {
        outputDevice = CA.deviceName(CA.defaultOutputDevice()) ?? ""
        Log.write("Output device changed: \(outputDevice)")
        if engineRunning { startEngine() }
    }

    private func startMeters() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.meterTick() }
        }
        if let t = meterTimer { RunLoop.main.add(t, forMode: .common) }
    }

    private func meterTick() {
        guard engineRunning else { return }
        update(\.musicGain, (pow(10, Double(duck_meter(UInt32(DUCK_METER_GAIN_DB))) / 20) * 1000).rounded() / 1000)
        update(\.voiceDB, Double(duck_meter(UInt32(DUCK_METER_BAND_DB))).rounded())
        update(\.floorDB, Double(duck_meter(UInt32(DUCK_METER_FLOOR_DB))).rounded())
        update(\.speaking, duck_meter(UInt32(DUCK_METER_SPEAKING)) != 0)
        // First time DUCK actually hears the other person in this app: mark it verified on this Mac.
        if speaking && callActive && callApp >= 0 && duck_app_set_verified(Int32(callApp)) {
            Log.write("Verified: \(apps.indices.contains(callApp) ? apps[callApp].displayName : "?")")
            pullApps(); scheduleSave()
        }
        updatePhase()
        if Date().timeIntervalSince(lastLog) >= 1 {
            lastLog = Date()
            Log.write(String(format: "meter voice=%.1fdB floor=%.1fdB speaking=%d music=%.0f%% musicSilentMs=%.0f layout=%@",
                             voiceDB, floorDB, speaking ? 1 : 0, musicGain * 100, Double(duck_meter(UInt32(DUCK_METER_MUSIC_ZERO_MS))), engine.layout.description))
        }
        // Once fully restored and no longer needed, release the taps.
        if !duck_wants_duck() || !callActive { reconcile() }
    }

    private func updatePhase() {
        let p: DuckPhase
        if override != 0 { p = .manual }
        else if callActive && (musicGain < 0.98 || (duck_effective_mode() == 1 && (autoEnabled || manualApp != nil))) { p = .ducking }
        else if callActive { p = .listening }
        else if musicGain < 0.98 { p = .ducking }
        else { p = .idle }
        if p != phase {
            phase = p
            icon.symbol = switch p {
            case .idle: "bird"
            case .listening: "phone"
            case .ducking, .manual: "speaker.wave.1"
            }
        }
    }

    /// Assign only when the value changed, so SwiftUI isn't invalidated every tick.
    private func update<T: Equatable>(_ kp: ReferenceWritableKeyPath<AppModel, T>, _ v: T) {
        if self[keyPath: kp] != v { self[keyPath: kp] = v }
    }

    /// Ask the menu bar label (always alive) to open the dashboard window.
    func showDashboard() {
        NotificationCenter.default.post(name: .duckShowDashboard, object: nil)
    }
}

/// Small rotating text log in ~/Library/Logs/DUCK/duck.log (state changes + 1 Hz meters during calls).
enum Log {
    private static let url: URL = {
        let dir = ProcessInfo.processInfo.environment["DUCK_LOG_DIR"].map { URL(fileURLWithPath: $0) } // tests
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DUCK")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("duck.log")
    }()
    private static let q = DispatchQueue(label: "duck.log")
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()

    static func write(_ s: String) {
        let line = "\(fmt.string(from: Date())) \(s)\n"
        q.async {
            if let a = try? FileManager.default.attributesOfItem(atPath: url.path), (a[.size] as? Int ?? 0) > 1_000_000 {
                try? FileManager.default.removeItem(at: url)
            }
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}
