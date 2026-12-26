import Foundation

// DDC/CI protocol: building requests, checking replies, retrying. No Apple frameworks here,
// so all of it can be tested without a monitor (see Tests/).

/// Monitor settings ("VCP codes") this app uses.
enum VCP {
    static let brightness: UInt8 = 0x10
    static let contrast: UInt8 = 0x12
    static let colorPreset: UInt8 = 0x14
    static let redGain: UInt8 = 0x16
    static let greenGain: UInt8 = 0x18
    static let blueGain: UInt8 = 0x1A
    static let input: UInt8 = 0x60
    static let volume: UInt8 = 0x62
    static let sharpness: UInt8 = 0x87

    static let customColorPreset = 0x0C
}

struct VCPValue: Equatable {
    var current: Int
    var max: Int
}

enum VCPReply: Equatable {
    case value(VCPValue)
    case unsupported   // the monitor answered "I don't have this setting"
    case noAnswer      // nothing usable came back
}

/// The wire to the monitor. The real one is `AVServiceBus`; tests use a simulated monitor.
protocol I2CBus {
    func write(_ bytes: [UInt8]) -> Bool
    func read(count: Int, offset: UInt8) -> [UInt8]?
}

enum DDCPacket {
    static func request(_ payload: [UInt8]) -> [UInt8] {
        let body = [UInt8(0x80 | payload.count)] + payload
        return body + [body.reduce(0x6E ^ 0x51, ^)]
    }

    static func get(_ code: UInt8) -> [UInt8] { request([0x01, code]) }

    static func set(_ code: UInt8, _ value: Int) -> [UInt8] {
        request([0x03, code, UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }

    static func capabilities(offset: Int) -> [UInt8] {
        request([0xF3, UInt8((offset >> 8) & 0xFF), UInt8(offset & 0xFF)])
    }

    /// Reply layout: 6E 88 02 <result> <code> <type> <max hi> <max lo> <cur hi> <cur lo> <checksum>.
    /// Some links return 0x51 in place of the length byte while the checksum still covers 0x88.
    static func parseGet(_ r: [UInt8], code: UInt8) -> VCPReply {
        guard r.count >= 11, r[0] == 0x6E, r[1] == 0x88 || r[1] == 0x51, r[2] == 0x02, r[4] == code else {
            return .noAnswer
        }
        guard r[2..<10].reduce(0x50 ^ 0x6E ^ 0x88, ^) == r[10] else { return .noAnswer }
        if r[3] == 0x01 { return .unsupported }
        guard r[3] == 0x00 else { return .noAnswer }
        return .value(VCPValue(current: Int(r[8]) << 8 | Int(r[9]), max: Int(r[6]) << 8 | Int(r[7])))
    }

    /// Reply layout: 6E <0x80|len> E3 <offset hi> <offset lo> <text…> <checksum>. Nil when damaged.
    static func parseCapabilities(_ r: [UInt8], offset: Int) -> [UInt8]? {
        guard r.count >= 6, r[0] == 0x6E, r[1] & 0x80 != 0, r[2] == 0xE3 else { return nil }
        let length = Int(r[1] & 0x7F)
        guard length >= 3, r.count >= length + 3 else { return nil }
        guard r[0..<(length + 2)].reduce(0x50, ^) == r[length + 2] else { return nil }
        guard Int(r[3]) << 8 | Int(r[4]) == offset else { return nil }
        return Array(r[5..<(length + 2)])
    }
}

/// How requests are paced. Converters differ, so the app looks for one that gets answers.
struct DDCStyle: Equatable {
    var repeats = 2
    var gap: UInt32 = 50   // milliseconds after each frame

    /// Dell monitors often ignore a lone request, and drop a command that comes too soon after
    /// another, so by default every frame goes out twice with a gap, as Dell's own software does.
    static let standard = DDCStyle()
    static let all = [standard, DDCStyle(repeats: 1, gap: 50), DDCStyle(repeats: 2, gap: 150), DDCStyle(repeats: 1, gap: 200)]
}

/// One conversation at a time with one monitor. Slow (about 0.1 s per call): keep off the main thread.
struct DDCClient {
    let bus: I2CBus
    var style = DDCStyle.standard
    var pause: (_ milliseconds: UInt32) -> Void = { usleep($0 * 1000) }

    /// The first style that gets a proper answer about brightness, or nil if none does.
    static func findStyle(on bus: I2CBus, pause: @escaping (UInt32) -> Void = { usleep($0 * 1000) }) -> DDCStyle? {
        DDCStyle.all.first { DDCClient(bus: bus, style: $0, pause: pause).read(VCP.brightness, attempts: 2) != .noAnswer }
    }

    private func send(_ frame: [UInt8]) -> Bool {
        var delivered = false
        for _ in 0..<style.repeats {
            if bus.write(frame) { delivered = true }
            pause(style.gap)
        }
        return delivered
    }

    func read(_ code: UInt8, attempts: Int = 4) -> VCPReply {
        for attempt in 0..<attempts {
            if send(DDCPacket.get(code)),
               // Adapters differ in which read offset they want; alternate between the two in use.
               let bytes = bus.read(count: 11, offset: attempt % 2 == 0 ? 0x51 : 0x00) {
                let reply = DDCPacket.parseGet(bytes, code: code)
                if reply != .noAnswer { return reply }
            }
            pause(40)
        }
        return .noAnswer
    }

    func write(_ code: UInt8, _ value: Int) -> Bool {
        for _ in 0..<3 {
            if send(DDCPacket.set(code, value)) { return true }
            pause(40)
        }
        return false
    }

    /// The monitor's own list of what it supports, sent in pieces of up to 32 characters.
    func capabilities() -> String? {
        var text: [UInt8] = []
        var failures = 0
        while text.count < 4096 {
            var piece: [UInt8]?
            if send(DDCPacket.capabilities(offset: text.count)),
               let bytes = bus.read(count: 38, offset: failures % 2 == 0 ? 0x51 : 0x00) {
                piece = DDCPacket.parseCapabilities(bytes, offset: text.count)
            }
            guard let piece else {
                failures += 1
                if failures >= 6 { return nil }
                pause(40)
                continue
            }
            failures = 0
            if piece.isEmpty { break }
            text += piece
        }
        let string = String(decoding: text.filter { $0 != 0 }, as: UTF8.self)
        return string.isEmpty ? nil : string
    }
}

enum Capabilities {
    /// Turns "…vcp(10 12 14(05 08 0B 0C) 60(11 12))…" into [0x10: [], 0x14: [5, 8, 0xB, 0xC], …].
    static func parse(_ text: String) -> [UInt8: [Int]] {
        guard let start = text.range(of: "vcp(", options: .caseInsensitive) else { return [:] }
        var result: [UInt8: [Int]] = [:]
        var depth = 1
        var digits = ""
        var lastCode: UInt8?
        for character in text[start.upperBound...] {
            if character.isHexDigit {
                digits.append(character)
                guard digits.count == 2, let number = UInt8(digits, radix: 16) else { continue }
                digits = ""
                if depth == 1 {
                    lastCode = number
                    result[number] = []
                } else if depth == 2, let lastCode {
                    result[lastCode, default: []].append(Int(number))
                }
            } else {
                digits = ""
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1 }
                if depth == 0 { break }
            }
        }
        return result
    }
}

/// The identification block every monitor carries.
struct EDID: Equatable {
    static let dellVendor = 0x10AC

    let vendor: Int
    let product: Int
    let name: String?

    init?(_ b: [UInt8]) {
        guard b.count >= 128, Array(b[0..<8]) == [0, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0],
              b[0..<128].reduce(0, &+) == 0 else { return nil }
        vendor = Int(b[8]) << 8 | Int(b[9])
        product = Int(b[10]) | Int(b[11]) << 8
        var found: String?
        for d in stride(from: 54, through: 108, by: 18) where Array(b[d..<(d + 4)]) == [0, 0, 0, 0xFC] {
            let raw = b[(d + 5)..<(d + 18)].prefix { $0 != 0x0A }
            found = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        }
        name = found
    }
}

enum Level {
    /// The next stop for a key press: 16 stops like the Mac's own keys, or single units when fine.
    static func step(_ value: Int, max: Int, up: Bool, fine: Bool) -> Int {
        guard max > 0 else { return value }
        if fine { return Swift.min(Swift.max(value + (up ? 1 : -1), 0), max) }
        let stops = (0...16).map { Int((Double($0 * max) / 16).rounded()) }
        return up ? stops.first { $0 > value } ?? max : stops.last { $0 < value } ?? 0
    }
}

enum Names {
    static func input(_ value: Int) -> String {
        switch value {
        case 0x01: return "VGA"
        case 0x03: return "DVI"
        case 0x0F: return "DisplayPort 1"
        case 0x10: return "DisplayPort 2"
        case 0x11: return "HDMI 1"
        case 0x12: return "HDMI 2"
        case 0x1B: return "USB-C"
        default: return String(format: "Input %02X", value)
        }
    }

    /// Standard colour preset numbers, with the names Dell's menu uses where they line up.
    static func preset(_ value: Int) -> String {
        switch value {
        case 0x01: return "sRGB"
        case 0x02: return "Native"
        case 0x04: return "Warm (5000K)"
        case 0x05: return "Standard"
        case 0x06: return "7500K"
        case 0x08: return "Cool"
        case 0x0B: return "Warm"
        case 0x0C: return "Custom Color"
        default: return String(format: "Preset %02X", value)
        }
    }
}

/// Lowers the sound on its way to a monitor whose own volume can't be reached.
enum Gain {
    /// Hearing isn't linear; squaring makes the middle of the slider sound like the middle.
    static func forLevel(_ level: Int) -> Float {
        let fraction = Float(min(max(level, 0), 100)) / 100
        return fraction * fraction
    }

    /// Copies left and right, gliding between two gains so that changes don't click. Other output channels stay silent.
    /// Runs on the audio thread: no allocation, no locks.
    static func copy(_ input: UnsafePointer<Float>, channels inChannels: Int,
                     to output: UnsafeMutablePointer<Float>, channels outChannels: Int,
                     frames: Int, from start: Float, to end: Float) {
        guard frames > 0, inChannels > 0, outChannels > 0 else { return }
        let slope = (end - start) / Float(frames)
        for frame in 0..<frames {
            let gain = start + slope * Float(frame + 1)
            for channel in 0..<outChannels {
                output[frame * outChannels + channel] =
                    channel < 2 ? input[frame * inChannels + min(channel, inChannels - 1)] * gain : 0
            }
        }
    }
}

/// Darkens the picture on its way to a monitor whose own brightness can't be reached.
enum Dimming {
    /// Never fully black, so the slider can always be found again.
    static func factor(_ level: Int) -> Float {
        0.15 + 0.85 * Float(min(max(level, 0), 100)) / 100
    }
}
