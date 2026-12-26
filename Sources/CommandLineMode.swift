import Foundation

/// `DellBar diagnose`, `DellBar get 10`, `DellBar set 10 40`: for checking the connection without the app.
enum CommandLineMode {
    static func run(_ arguments: [String]) -> Int32 {
        let numbers = arguments.dropFirst()
        switch arguments.first {
        case "diagnose":
            return diagnose()
        case "get":
            guard let code = numbers.first.flatMap({ UInt8($0, radix: 16) }), numbers.count == 1 else { return usage() }
            let link = MonitorLink()
            guard link.connect() else { print("No controllable monitor found."); return 1 }
            let reply = link.read(code)
            print(describe(reply))
            if case .value = reply { return 0 }
            return 1
        case "set":
            guard numbers.count == 2, let code = numbers.first.flatMap({ UInt8($0, radix: 16) }),
                  let value = numbers.last.flatMap({ Int($0) }), (0...0xFFFF).contains(value) else { return usage() }
            let link = MonitorLink()
            guard link.connect() else { print("No controllable monitor found."); return 1 }
            let sent = link.write(code, value)
            print(sent ? "Sent. The monitor now reports: \(describe(link.read(code)))" : "The monitor didn't take the command.")
            return sent ? 0 : 1
        default:
            return usage()
        }
    }

    private static func usage() -> Int32 {
        print("""
        DellBar diagnose            check the connection and list what the monitor supports
        DellBar get <code>          read a setting, code in hex (10 brightness, 62 volume, 12 contrast)
        DellBar set <code> <value>  change a setting, value in decimal
        """)
        return 2
    }

    private static func describe(_ reply: VCPReply) -> String {
        switch reply {
        case .value(let v): return "\(v.current) of \(v.max)"
        case .unsupported: return "not supported by this monitor"
        case .noAnswer: return "no answer"
        }
    }

    private static func diagnose() -> Int32 {
        print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let monitors = AVServiceBus.all()
        print("Monitors with a control line: \(monitors.count)")
        for m in monitors {
            print("  - \(m.edid?.name ?? "unknown name")" + (m.edid.map { String(format: " (%04X:%04X)", $0.vendor, $0.product) } ?? ""))
        }
        if let audio = AudioOutput.current() {
            print("Sound output: \(audio.isMonitor ? audio.name : "not the monitor"), through the video cable: \(audio.isMonitor), Mac can set its volume: \(audio.macCanSetVolume)")
        }

        let link = MonitorLink()
        guard link.connect() else {
            print("\nRESULT: no control line. The app will adjust brightness and volume on the Mac instead.")
            return 1
        }
        print("\nWays of asking for the brightness:")
        for style in DDCStyle.all {
            for offset in [UInt8(0x51), 0x00] { print("  " + attempt(on: link.bus, style, offset)) }
        }
        guard link.findWorkingStyle() else {
            print("""

            RESULT: the monitor isn't answering in any of the known ways.
              - Replies above of "6E 80 BE" mean the converter works, but the monitor refuses: check Menu > Others > DDC/CI.
              - Only errors, zeros or repeated bytes mean the converter isn't passing commands on.
            The app will adjust brightness and volume on the Mac instead.
            """)
            return 1
        }
        print("\nSettings:")
        let settings: [(UInt8, String)] = [
            (VCP.brightness, "brightness"), (VCP.volume, "volume"), (VCP.contrast, "contrast"), (VCP.sharpness, "sharpness"),
            (VCP.colorPreset, "color mode"), (VCP.input, "input"),
            (VCP.redGain, "red"), (VCP.greenGain, "green"), (VCP.blueGain, "blue"),
        ]
        for (code, name) in settings {
            let reply = link.read(code)
            print(String(format: "  %02X  ", code) + "\(name): \(describe(reply))")
        }
        print("\nCapabilities: \(link.capabilities() ?? "no answer")")
        print("\nRESULT: working. The app can control this monitor.")
        return 0
    }

    private static func attempt(on bus: AVServiceBus?, _ style: DDCStyle, _ offset: UInt8) -> String {
        guard let bus else { return "no monitor" }
        let request = DDCPacket.get(VCP.brightness)
        for _ in 0..<style.repeats {
            _ = bus.write(request)
            usleep(style.gap * 1000)
        }
        let label = String(format: "%dx, %3d ms, offset %02X: write %08X", style.repeats, Int(style.gap), Int(offset), UInt32(bitPattern: bus.lastWriteStatus))
        guard let bytes = bus.read(count: 11, offset: offset) else {
            return label + String(format: ", read error %08X", UInt32(bitPattern: bus.lastReadStatus))
        }
        return label + ", reply " + bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
