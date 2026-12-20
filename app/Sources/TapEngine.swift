import CoreAudio
import Foundation

/// Per-application volume control the way macOS allows it (macOS 14.2+ Process Taps):
///
///  * MUSIC tap  – a global tap of every process EXCEPT the call app and DUCK, with
///                 `mutedWhenTapped`: macOS silences those apps' direct output and hands
///                 their audio to DUCK, which plays it back through a gain envelope.
///  * CALL tap   – a tap of only the call app's processes, `unmuted`: the call keeps
///                 playing normally and untouched; DUCK only *reads* it to detect when the
///                 other person speaks. The microphone is never part of this stream.
///
/// Both taps feed one private aggregate device built on the current output device,
/// so analysis and playback share one clock and one IO callback. Nothing is recorded:
/// samples go straight from the callback into the Rust DSP and out to the speakers.
final class TapEngine {
    enum EngineError: LocalizedError {
        case noOutputDevice, noSelfProcess, hal(String, OSStatus)
        var errorDescription: String? {
            switch self {
            case .noOutputDevice: "No output device"
            case .noSelfProcess: "DUCK's own audio process is not registered yet"
            case let .hal(what, s): "\(what) failed (\(s))"
            }
        }
    }

    private(set) var isRunning = false
    private(set) var hasCallTap = false
    private(set) var deviceName = ""
    private(set) var sampleRate: Double = 0
    private(set) var callObjects: Set<AudioObjectID> = []

    private var musicTap = AudioObjectID(0)
    private var callTap = AudioObjectID(0)
    private var aggregate = AudioObjectID(0)
    private var ioProc: AudioDeviceIOProcID?
    private let outPtrs = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 16)
    private let outChs = UnsafeMutablePointer<UInt32>.allocate(capacity: 16)
    /// Buffer layout seen by the IO thread, published once for diagnostics.
    private let layoutSeen = UnsafeMutablePointer<Int32>.allocate(capacity: 4)

    init() { layoutSeen.initialize(repeating: -1, count: 4) }

    deinit {
        stop()
        outPtrs.deallocate(); outChs.deallocate(); layoutSeen.deallocate()
    }

    /// Input/output buffer layout from the first IO cycle: (input buffers, input ch of last, output buffers, output ch of first).
    var layout: [Int32] { (0..<4).map { layoutSeen[$0] } }

    func start(callProcesses: [AudioObjectID]) throws {
        stop()
        let selfObject = CA.processObject(pid: getpid())
        guard selfObject != 0 else { throw EngineError.noSelfProcess }

        let outDev = CA.defaultOutputDevice()
        guard outDev != 0, let outUID = CA.deviceUID(outDev) else { throw EngineError.noOutputDevice }

        do {
            // 1. Music: everything except DUCK itself (avoids a feedback loop) and the call.
            let music = CATapDescription(stereoGlobalTapButExcludeProcesses: [selfObject] + callProcesses)
            music.name = "DUCK music"
            music.uuid = UUID()
            music.isPrivate = true
            music.muteBehavior = .mutedWhenTapped
            var st = AudioHardwareCreateProcessTap(music, &musicTap)
            guard st == noErr else { throw EngineError.hal("Music tap", st) }

            var tapList: [[String: Any]] = [[kAudioSubTapUIDKey: music.uuid.uuidString,
                                            kAudioSubTapDriftCompensationKey: true]]

            // 2. Call: listen-only tap of the call app.
            if !callProcesses.isEmpty {
                let call = CATapDescription(stereoMixdownOfProcesses: callProcesses)
                call.name = "DUCK call listener"
                call.uuid = UUID()
                call.isPrivate = true
                call.muteBehavior = .unmuted
                st = AudioHardwareCreateProcessTap(call, &callTap)
                guard st == noErr else { throw EngineError.hal("Call tap", st) }
                tapList.append([kAudioSubTapUIDKey: call.uuid.uuidString,
                                kAudioSubTapDriftCompensationKey: true])
            }
            hasCallTap = callTap != 0
            callObjects = Set(callProcesses)

            // 3. Private aggregate device: output device + taps.
            let desc: [String: Any] = [
                kAudioAggregateDeviceNameKey: "DUCK",
                kAudioAggregateDeviceUIDKey: "com.duck.aggregate.\(UUID().uuidString)",
                kAudioAggregateDeviceMainSubDeviceKey: outUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
                kAudioAggregateDeviceTapListKey: tapList,
            ]
            st = AudioHardwareCreateAggregateDevice(desc as CFDictionary, &aggregate)
            guard st == noErr else { throw EngineError.hal("Aggregate device", st) }

            sampleRate = CA.f64(aggregate, kAudioDevicePropertyNominalSampleRate) ?? 48000
            deviceName = CA.deviceName(outDev) ?? "Output"
            duck_dsp_init(Float(sampleRate))

            // 4. Real-time IO: taps are the last input buffers, in tap-list order.
            let tapCount = tapList.count
            let outPtrs = self.outPtrs, outChs = self.outChs, seen = self.layoutSeen
            st = AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, nil) { _, inData, _, outData, _ in
                let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
                let outs = UnsafeMutableAudioBufferListPointer(outData)
                let nOut = min(outs.count, 16)
                guard nOut > 0 else { return }

                var frames = Int.max
                for i in 0..<nOut {
                    let ch = max(outs[i].mNumberChannels, 1)
                    outPtrs[i] = outs[i].mData?.assumingMemoryBound(to: Float.self)
                    outChs[i] = ch
                    frames = min(frames, Int(outs[i].mDataByteSize) / (4 * Int(ch)))
                }

                var musicPtr: UnsafePointer<Float>? = nil, musicCh: UInt32 = 0
                var callPtr: UnsafePointer<Float>? = nil, callCh: UInt32 = 0
                if ins.count >= tapCount {
                    let m = ins[ins.count - tapCount]
                    musicCh = m.mNumberChannels
                    musicPtr = UnsafePointer(m.mData?.assumingMemoryBound(to: Float.self))
                    if musicCh > 0 { frames = min(frames, Int(m.mDataByteSize) / (4 * Int(musicCh))) }
                    if tapCount == 2 {
                        let c = ins[ins.count - 1]
                        callCh = c.mNumberChannels
                        callPtr = UnsafePointer(c.mData?.assumingMemoryBound(to: Float.self))
                        if callCh > 0 { frames = min(frames, Int(c.mDataByteSize) / (4 * Int(callCh))) }
                    }
                }
                if seen[0] < 0 {
                    seen[0] = Int32(ins.count); seen[1] = Int32(musicCh)
                    seen[2] = Int32(outs.count); seen[3] = Int32(outs[0].mNumberChannels)
                }
                if frames == Int.max { frames = 0 }
                duck_process(callPtr, callCh, musicPtr, musicCh, outPtrs, outChs, UInt32(nOut), UInt32(frames))
            }
            guard st == noErr, let ioProc else { throw EngineError.hal("IO proc", st) }
            st = AudioDeviceStart(aggregate, ioProc)
            guard st == noErr else { throw EngineError.hal("Device start", st) }
            isRunning = true
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if aggregate != 0, let ioProc {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        ioProc = nil
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if musicTap != 0 { AudioHardwareDestroyProcessTap(musicTap); musicTap = 0 }
        if callTap != 0 { AudioHardwareDestroyProcessTap(callTap); callTap = 0 }
        isRunning = false
        hasCallTap = false
        callObjects = []
        layoutSeen.update(repeating: -1, count: 4)
    }
}
