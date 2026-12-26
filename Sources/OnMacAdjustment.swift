import AppKit
import CoreAudio

// Used only when the monitor can't be reached: the Mac darkens the picture and lowers the sound itself.

/// Darkens one screen through the graphics card's colour table. macOS undoes it by itself if the app quits.
@MainActor
final class SoftwareDimmer {
    private var display: CGDirectDisplayID = 0
    private var red: [CGGammaValue] = []
    private var green: [CGGammaValue] = []
    private var blue: [CGGammaValue] = []
    private var applied: Float = 1

    func apply(_ factor: Float, to target: CGDirectDisplayID) {
        if factor == 1, applied == 1 { return }   // untouched: leave the picture to macOS and other apps
        if display != target || red.isEmpty {
            restore()
            guard let normal = table(of: target) else { return }
            (red, green, blue) = normal
            display = target
        }
        // Nothing to do if the screen already looks as wanted. macOS resets it after sleep, so ask rather than assume.
        if applied == factor, let now = table(of: target)?.red.last, let full = red.last, abs(now - full * factor) < 0.02 { return }
        let status = CGSetDisplayTransferByTable(target, UInt32(red.count), red.map { $0 * factor }, green.map { $0 * factor }, blue.map { $0 * factor })
        if status == .success { applied = factor }
    }

    func restore() {
        if applied != 1 { CGDisplayRestoreColorSyncSettings() }
        applied = 1
        display = 0
        red = []
    }

    private func table(of target: CGDirectDisplayID) -> (red: [CGGammaValue], green: [CGGammaValue], blue: [CGGammaValue])? {
        var r = [CGGammaValue](repeating: 0, count: 256), g = r, b = r
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(target, 256, &r, &g, &b, &count) == .success, count > 1 else { return nil }
        let used = Int(count)
        return (Array(r.prefix(used)), Array(g.prefix(used)), Array(b.prefix(used)))
    }
}

/// Lowers the sound on its way to the monitor. macOS hands the app what all other apps are playing
/// and silences the original; the app passes it on to the monitor, quieter. Ends when the app quits.
final class SoftwareVolume {
    /// What the audio thread works with. Plain memory, because that thread must never wait.
    private final class Shared: @unchecked Sendable {
        let gain = UnsafeMutablePointer<Float>.allocate(capacity: 1)
        let current = UnsafeMutablePointer<Float>.allocate(capacity: 1)
        let heard = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
        init() { gain.initialize(to: 1); current.initialize(to: 1); heard.initialize(to: false) }
        deinit { gain.deallocate(); current.deallocate(); heard.deallocate() }
    }

    private let shared = Shared()
    private var tap = AudioObjectID(0)
    private var combined = AudioObjectID(0)
    private var process: AudioDeviceIOProcID?
    private var target = AudioObjectID(0)
    private var started = Date()

    var gain: Float {
        get { shared.gain.pointee }
        set { shared.gain.pointee = newValue }
    }
    var isRunning: Bool { process != nil }
    var secondsRunning: TimeInterval { isRunning ? Date().timeIntervalSince(started) : 0 }
    var heardSound: Bool { shared.heard.pointee }

    /// Starts, or carries on if already running for this device. Returns what went wrong, or nil.
    func start(on output: AudioOutput) -> String? {
        if isRunning, target == output.device { return nil }
        stop()
        // Leaving this app out is essential: otherwise it would catch and silence its own sound.
        guard let ourselves = ownProcess() else { return "Couldn't set up volume control (step 1)." }

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [ourselves])
        description.uuid = UUID()
        description.name = "DellBar volume"
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == 0 else { return failed(2, status) }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "DellBar volume",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output.uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                               kAudioSubTapDriftCompensationKey: true]],
        ]
        status = AudioHardwareCreateAggregateDevice(settings as CFDictionary, &combined)
        guard status == 0 else { return failed(3, status) }

        shared.current.pointee = shared.gain.pointee
        shared.heard.pointee = false
        status = AudioDeviceCreateIOProcIDWithBlock(&process, combined, nil, SoftwareVolume.renderer(shared))
        guard status == 0, process != nil else { return failed(4, status) }
        status = AudioDeviceStart(combined, process)
        guard status == 0 else { return failed(5, status) }
        target = output.device
        started = Date()
        return nil
    }

    func stop() {
        if let process {
            AudioDeviceStop(combined, process)
            AudioDeviceDestroyIOProcID(combined, process)
        }
        process = nil
        if combined != 0 { AudioHardwareDestroyAggregateDevice(combined) }
        combined = 0
        if tap != 0 { AudioHardwareDestroyProcessTap(tap) }
        tap = 0
        target = 0
    }

    private func failed(_ step: Int, _ status: OSStatus) -> String {
        stop()
        return "Couldn't set up volume control (step \(step), error \(status))."
    }

    private func ownProcess() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var pid = getpid()
        var object = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == 0 && object != 0 ? object : nil
    }

    /// The code that runs on the audio thread, about a hundred times a second.
    private static func renderer(_ shared: Shared) -> AudioDeviceIOBlock {
        return { _, input, _, output, _ in
            let sources = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let targets = UnsafeMutableAudioBufferListPointer(output)
            let sample = MemoryLayout<Float>.size
            for buffer in targets {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            guard let source = sources.first, let from = source.mData, source.mNumberChannels > 0,
                  let target = targets.first, let to = target.mData, target.mNumberChannels > 0 else { return }
            let inChannels = Int(source.mNumberChannels), outChannels = Int(target.mNumberChannels)
            let frames = min(Int(source.mDataByteSize) / (sample * inChannels), Int(target.mDataByteSize) / (sample * outChannels))
            let samples = from.assumingMemoryBound(to: Float.self)
            if !shared.heard.pointee {
                for i in 0..<(frames * inChannels) where samples[i] != 0 { shared.heard.pointee = true; break }
            }
            let wanted = shared.gain.pointee
            Gain.copy(samples, channels: inChannels, to: to.assumingMemoryBound(to: Float.self), channels: outChannels,
                      frames: frames, from: shared.current.pointee, to: wanted)
            shared.current.pointee = wanted
        }
    }
}
