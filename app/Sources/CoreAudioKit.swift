import AppKit
import CoreAudio
import Foundation

/// Thin helpers over the CoreAudio HAL property API.
enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ sel: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func u32(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> UInt32? {
        var a = addr(sel); var v: UInt32 = 0; var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func i32(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> Int32? {
        var a = addr(sel); var v: Int32 = 0; var size = UInt32(MemoryLayout<Int32>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func f64(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> Float64? {
        var a = addr(sel); var v: Float64 = 0; var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = addr(sel); var v: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr, let s = v else { return nil }
        return s.takeRetainedValue() as String
    }

    static func objects(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
        var a = addr(sel); var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func defaultOutputDevice() -> AudioDeviceID {
        var a = addr(kAudioHardwarePropertyDefaultOutputDevice)
        var dev = AudioDeviceID(0); var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(system, &a, 0, nil, &size, &dev)
        return dev
    }

    static func deviceUID(_ dev: AudioDeviceID) -> String? { string(dev, kAudioDevicePropertyDeviceUID) }
    static func deviceName(_ dev: AudioDeviceID) -> String? { string(dev, kAudioObjectPropertyName) }

    /// The HAL process object for a PID (0 if that process has never talked to the audio server).
    static func processObject(pid: pid_t) -> AudioObjectID {
        var a = addr(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var p = pid; var obj = AudioObjectID(0); var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(system, &a, UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
        return obj
    }
}

/// One audio client process as the HAL sees it.
struct AudioProcess: Hashable {
    let object: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isCapturing: Bool   // microphone (or other input) in use
    let isPlaying: Bool

    static func all() -> [AudioProcess] {
        CA.objects(CA.system, kAudioHardwarePropertyProcessObjectList).map { obj in
            let pid = CA.i32(obj, kAudioProcessPropertyPID) ?? -1
            var bid = CA.string(obj, kAudioProcessPropertyBundleID) ?? ""
            if bid.isEmpty, pid > 0 { bid = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "" }
            var capturing = (CA.u32(obj, kAudioProcessPropertyIsRunningInput) ?? 0) != 0
            if let fake = testFakes.first(where: { $0.pid == pid }) { bid = fake.bundle; capturing = fake.mic }
            return AudioProcess(object: obj, pid: pid, bundleID: bid, isCapturing: capturing,
                                isPlaying: (CA.u32(obj, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0)
        }
    }

    /// Testing aid: `DUCK_TEST_FAKE_APP=<pid>=<bundle-id>[=nomic][,<pid>=<bundle-id>…]` makes those
    /// processes look like the given apps, capturing the mic unless `nomic`. Exercises the real detection path.
    private static let testFakes: [(pid: pid_t, bundle: String, mic: Bool)] = {
        guard let v = ProcessInfo.processInfo.environment["DUCK_TEST_FAKE_APP"] else { return [] }
        return v.split(separator: ",").compactMap { item in
            let parts = item.split(separator: "=").map(String.init)
            guard parts.count >= 2, let pid = pid_t(parts[0]) else { return nil }
            return (pid, parts[1], parts.count < 3 || parts[2] != "nomic")
        }
    }()
}

/// Listens for a HAL property change and calls back on the main queue.
final class CAListener {
    private let obj: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let block: AudioObjectPropertyListenerBlock

    init(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ onChange: @escaping () -> Void) {
        self.obj = obj
        self.address = CA.addr(sel)
        self.block = { _, _ in onChange() }
        AudioObjectAddPropertyListenerBlock(obj, &address, .main, block)
    }
    deinit { AudioObjectRemovePropertyListenerBlock(obj, &address, .main, block) }
}

/// "System Audio Recording" permission (TCC service kTCCServiceAudioCapture).
/// macOS has no public preflight API for it; like other tap-based apps we use the
/// TCC functions via dlsym and fall back to "unknown" if they are unavailable.
enum AudioCapturePermission {
    enum Status { case authorized, denied, unknown }

    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping (Bool) -> Void) -> Void

    static func status() -> Status {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessPreflight") else { return .unknown }
        switch unsafeBitCast(sym, to: Preflight.self)("kTCCServiceAudioCapture" as CFString, nil) {
        case 0: return .authorized
        case 1: return .denied
        default: return .unknown
        }
    }

    static func request(_ done: @escaping (Bool) -> Void) {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessRequest") else { done(false); return }
        unsafeBitCast(sym, to: Request.self)("kTCCServiceAudioCapture" as CFString, nil) { ok in
            DispatchQueue.main.async { done(ok) }
        }
    }
}
