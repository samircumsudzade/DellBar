import AppKit
import ApplicationServices

/// Catches the keyboard's brightness, volume and mute keys. macOS allows this only for apps the
/// person has switched on under Privacy & Security → Accessibility.
@MainActor
final class MediaKeys {
    enum Key { case brightnessUp, brightnessDown, volumeUp, volumeDown, mute }

    /// Return true to take the key, false to leave it to macOS.
    var onKey: (_ key: Key, _ pressed: Bool, _ isRepeat: Bool, _ fine: Bool) -> Bool = { _, _, _, _ in false }
    private var tap: CFMachPort?

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Shows macOS's own "would like to control this computer" prompt.
    static func askForPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    var isRunning: Bool { tap != nil }

    func start() {
        guard tap == nil, MediaKeys.isAllowed else { return }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let keys = Unmanaged<MediaKeys>.fromOpaque(context).takeUnretainedValue()
            let taken = MainActor.assumeIsolated { keys.handle(type, event) }
            return taken ? nil : Unmanaged.passUnretained(event)
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << systemDefined)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        self.tap = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        // Shift-Option means small steps, as everywhere in macOS. Option alone opens System Settings: leave it.
        let option = event.flags.contains(.maskAlternate), shift = event.flags.contains(.maskShift)
        if option && !shift { return false }

        if type == .keyDown {
            // Some keyboards send brightness as plain key codes.
            switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 144: return onKey(.brightnessUp, true, false, option)
            case 145: return onKey(.brightnessDown, true, false, option)
            default: return false
            }
        }
        guard type.rawValue == systemDefined, let details = NSEvent(cgEvent: event), details.subtype.rawValue == 8 else {
            return false
        }
        let key: Key
        switch (details.data1 & 0xFFFF0000) >> 16 {
        case 0: key = .volumeUp
        case 1: key = .volumeDown
        case 2: key = .brightnessUp
        case 3: key = .brightnessDown
        case 7: key = .mute
        default: return false
        }
        let pressed = (details.data1 & 0xFF00) >> 8 == 0x0A
        return onKey(key, pressed, details.data1 & 1 == 1, option)
    }
}

/// The event type macOS uses for the special keys (NX_SYSDEFINED).
private let systemDefined: UInt32 = 14
