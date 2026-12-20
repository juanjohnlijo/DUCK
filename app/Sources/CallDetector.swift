import AppKit
import CoreAudio
import Foundation

/// One detection sample.
struct Detection {
    var detected = false
    var source = ""                         // "Instagram · Google Chrome"
    var callProcesses: [AudioObjectID] = [] // the audio processes carrying the call
    var appIndex: Int = -1                  // index into the user's app list
    var isBrowser = false
    var manual = false
    var note = ""                           // why something was not counted (shown in UI)
    var running: Set<Int> = []              // apps whose native process is talking to the audio system
    /// One-line summary of what was seen, for the log ("mic: com.apple.WebKit.GPU → Safari: 12 tabs, no calling site").
    var trace = ""
}

/// Decides whether a call is in progress, and in which of the user's calling apps.
///
/// Signal 1 (CoreAudio): which processes are capturing the microphone right now.
///   - a native app on the user's list (Zoom, WhatsApp, …) capturing → call in that app
///   - a browser capturing → Signal 2
/// Signal 2 (browsers only, AppleScript): which of the user's calling sites is open.
///
/// Reels, videos, music and notifications never open the microphone, so they can't trigger.
/// Apps set to "manual" are never auto-detected; the user starts call mode for them.
final class CallDetector: @unchecked Sendable {
    private let scriptQueue = DispatchQueue(label: "duck.applescript")
    private var urlCache: [String: (time: Date, urls: [String], error: String?)] = [:]

    /// For testing: treat this PID's audio as a call (`DUCK_TEST_CALL_PID=<pid>`).
    private let testPID = ProcessInfo.processInfo.environment["DUCK_TEST_CALL_PID"].flatMap { pid_t($0) }

    /// - Parameters:
    ///   - names: display names of the user's apps, by index.
    ///   - manualApp: index of the app the user started call mode for, if any.
    func scan(names: [String], manualApp: Int? = nil) -> Detection {
        let procs = AudioProcess.all()
        func name(_ i: Int) -> String { names.indices.contains(i) ? names[i] : "Call" }

        var running: Set<Int> = []
        for p in procs {
            for i in names.indices where duck_app_owns_bundle(Int32(i), p.bundleID) { running.insert(i) }
        }

        if let testPID, let p = procs.first(where: { $0.pid == testPID }) {
            return Detection(detected: true, source: "Test call (pid \(testPID))", callProcesses: [p.object], running: running)
        }
        if let manualApp {
            var d = manual(manualApp, name: name(manualApp), procs: procs)
            d.running = running
            return d
        }

        var result = Detection(running: running)
        var browsersWithMic: [Int32: [AudioProcess]] = [:]
        let mic = procs.filter(\.isCapturing).filter { $0.pid != getpid() }
        result.trace = mic.isEmpty ? "mic: none" : "mic: " + mic.map { $0.bundleID.isEmpty ? "pid \($0.pid)" : $0.bundleID }.joined(separator: ", ")
        for p in mic {
            // Native calling app on the user's list?
            let app = duck_match_bundle(p.bundleID)
            if app >= 0 {
                result.detected = true
                result.appIndex = Int(app)
                result.source = name(Int(app))
                result.callProcesses = procs.filter { duck_app_owns_bundle(app, $0.bundleID) }.map(\.object)
                result.trace += " → \(result.source)"
                return result
            }
            let fam = duck_family_of(p.bundleID)
            if fam >= 0 { browsersWithMic[fam, default: []].append(p) }
        }

        for (fam, _) in browsersWithMic.sorted(by: { $0.key < $1.key }) {
            let browser = String(cString: duck_family_name(fam))
            switch Int(duck_family_kind(fam)) {
            case DUCK_KIND_BROWSER:
                let (urls, error) = tabURLs(script: String(cString: duck_family_script(fam)))
                if let error {
                    result.note = error
                    result.trace += " → \(browser): \(error)"
                } else {
                    result.trace += " → \(browser): \(urls.count) tabs"
                }
                if let app = urls.lazy.map({ duck_match_url($0) }).first(where: { $0 >= 0 }) {
                    result.detected = true
                    result.appIndex = Int(app)
                    result.source = "\(name(Int(app))) · \(browser)"
                    result.isBrowser = true
                    // Every audio process of that browser (Chrome's audio service, Safari's WebKit GPU process, …).
                    result.callProcesses = procs.filter { duck_family_of($0.bundleID) == fam }.map(\.object)
                    result.trace += ", \(result.source)"
                    return result
                }
                if error == nil {
                    result.trace += ", no calling site"
                    result.note = "\(browser) is using the microphone, but none of its tabs is a calling site on your list. On a call? Use Start call mode."
                }
            case DUCK_KIND_OPAQUE_BROWSER:
                result.note = "\(browser) is using the mic, but it doesn't let apps read its tabs, so DUCK can't confirm a call. Use manual call mode."
            default: break
            }
        }
        return result
    }

    /// Manual call mode: the user said "I'm on a call in <app>". Find that app's audio:
    /// its native processes if it is running, else the browser that's using the mic or playing.
    private func manual(_ idx: Int, name: String, procs: [AudioProcess]) -> Detection {
        var d = Detection(detected: true, source: "\(name) · manual", appIndex: idx, manual: true)
        let native = procs.filter { duck_app_owns_bundle(Int32(idx), $0.bundleID) }
        if !native.isEmpty {
            d.callProcesses = native.map(\.object)
            return d
        }
        let browserProcs = procs.filter { duck_family_of($0.bundleID) >= 0 }
        if let pick = browserProcs.first(where: \.isCapturing) ?? browserProcs.first(where: \.isPlaying) {
            let fam = duck_family_of(pick.bundleID)
            d.callProcesses = browserProcs.filter { duck_family_of($0.bundleID) == fam }.map(\.object)
            d.isBrowser = true
            d.source = "\(name) · \(String(cString: duck_family_name(fam))) · manual"
        } else {
            d.note = "Can't hear \(name) yet. DUCK picks up its audio as soon as the call plays sound."
        }
        return d
    }

    /// Tab URLs of a scriptable browser, cached for 2 s. Never launches the browser.
    private func tabURLs(script app: String) -> ([String], String?) {
        if let c = urlCache[app], Date().timeIntervalSince(c.time) < 2 { return (c.urls, c.error) }
        let src = """
        if application "\(app)" is running then
            with timeout of 2 seconds
                tell application "\(app)" to get URL of every tab of every window
            end timeout
        end if
        """
        var urls: [String] = []
        var err: String?
        scriptQueue.sync {
            var info: NSDictionary?
            guard let script = NSAppleScript(source: src) else { return }
            let out = script.executeAndReturnError(&info)
            if let info {
                let code = info[NSAppleScript.errorNumber] as? Int ?? 0
                err = switch code {
                case -1743: "Allow DUCK to control \(app) in System Settings › Privacy & Security › Automation"
                case -1712: "\(app) didn't answer in time (busy?)"
                default: "Couldn't read \(app) tabs (\(code))"
                }
                return
            }
            func collect(_ d: NSAppleEventDescriptor) {
                if d.numberOfItems > 0 {
                    for i in 1...d.numberOfItems { if let c = d.atIndex(i) { collect(c) } }
                } else if let s = d.stringValue { urls.append(s) }
            }
            collect(out)
        }
        urlCache[app] = (Date(), urls, err)
        return (urls, err)
    }
}
