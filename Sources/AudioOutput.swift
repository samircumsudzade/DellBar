import CoreAudio
import Foundation

/// Where the Mac is currently playing sound.
struct AudioOutput {
    let device: AudioObjectID
    let uid: String
    let name: String
    /// True for sound sent through the video cable.
    let isMonitor: Bool
    /// False for HDMI and DisplayPort sound, which is why the Mac's volume keys do nothing there.
    let macCanSetVolume: Bool

    static func current() -> AudioOutput? {
        var device = AudioObjectID(0)
        guard read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, into: &device),
              device != 0 else { return nil }

        var transport = UInt32(0)
        _ = read(device, kAudioDevicePropertyTransportType, into: &transport)

        let settable = [UInt32(0), 1].contains { channel in
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                     mScope: kAudioDevicePropertyScopeOutput,
                                                     mElement: channel)
            var answer = DarwinBoolean(false)
            return AudioObjectHasProperty(device, &address)
                && AudioObjectIsPropertySettable(device, &address, &answer) == 0
                && answer.boolValue
        }
        return AudioOutput(device: device,
                           uid: text(device, kAudioDevicePropertyDeviceUID) ?? "",
                           name: text(device, kAudioObjectPropertyName) ?? "another device",
                           isMonitor: transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort,
                           macCanSetVolume: settable)
    }

    /// Calls back on the main thread whenever sound moves to another device.
    static func onChange(_ action: @escaping () -> Void) {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        _ = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main) { _, _ in action() }
    }

    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var value: Unmanaged<CFString>?
        guard read(object, selector, into: &value) else { return nil }
        return value.map { $0.takeRetainedValue() as String }
    }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, into value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) == 0
        }
    }
}
