import Foundation

// Checks the protocol code against a simulated Dell monitor. Run with scripts/test.sh

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ok    \(what)" : "  FAIL  \(what)")
    if !ok { failures += 1 }
}

/// Behaves like the Dells people have documented: needs each frame twice, answers a lone one
/// with the "null message", rejects bad checksums, and can lose or damage replies.
final class FakeDell: I2CBus {
    var settings: [UInt8: (cur: Int, max: Int)] = [0x10: (75, 100), 0x62: (30, 100), 0x60: (0x11, 0x12)]
    var caps = "(prot(monitor)type(lcd)model(S2725HSM)cmds(01 02 03 07 0C E3 F3)vcp(02 04 10 12 14(05 08 0B 0C) 16 18 1A 60(11 12) 62(FF FE) 87 DC(00 03 05))mccs_ver(2.1))"
    var damageNextReplies = 0
    var dead = false
    var wantedOffset: UInt8?
    var lengthByteQuirk = false
    var writesSeen = 0
    var hatesRepeats = false   // a converter that only copes with single frames
    private var previous: [UInt8] = []
    private var reply: [UInt8] = [0x6E, 0x80, 0xBE]

    func write(_ f: [UInt8]) -> Bool {
        if dead { return false }
        guard f.reduce(0x6E ^ 0x51, ^) == 0, Int(f[0] & 0x7F) == f.count - 2 else { return true }
        let repeated = f == previous
        previous = repeated ? [] : f
        let doubled = repeated != hatesRepeats
        guard doubled else { reply = [0x6E, 0x80, 0xBE]; return true }
        switch f[1] {
        case 0x01:
            let s = settings[f[2]]
            let (c, m) = (s?.cur ?? 0, s?.max ?? 0)
            seal([0x6E, 0x88, 0x02, s == nil ? 1 : 0, f[2], 0, UInt8(m >> 8), UInt8(m & 255), UInt8(c >> 8), UInt8(c & 255)])
            if lengthByteQuirk { reply[1] = 0x51 }
        case 0x03:
            writesSeen += 1
            settings[f[2]]?.cur = Int(f[3]) << 8 | Int(f[4])
        case 0xF3:
            let off = Int(f[2]) << 8 | Int(f[3])
            let part = Array(Array(caps.utf8).dropFirst(off).prefix(32))
            seal([0x6E, UInt8(0x80 | (part.count + 3)), 0xE3, f[2], f[3]] + part)
        default: break
        }
        return true
    }
    private func seal(_ b: [UInt8]) { reply = b + [b.reduce(0x50, ^)] }

    func read(count: Int, offset: UInt8) -> [UInt8]? {
        if dead { return nil }
        var r = Array((reply + [UInt8](repeating: 0x55, count: 64)).prefix(count))
        if let wantedOffset, wantedOffset != offset { return [UInt8](repeating: 0, count: count) }
        if damageNextReplies > 0 { damageNextReplies -= 1; r[min(8, count - 1)] ^= 0x04 }
        return r
    }
}

func client(_ dell: FakeDell) -> DDCClient { DDCClient(bus: dell, pause: { _ in }) }

print("Packets")
check(DDCPacket.get(0x10) == [0x82, 0x01, 0x10, 0xAC], "brightness read matches the known-good frame")
check(DDCPacket.set(0x10, 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A], "brightness write matches the known-good frame")
check(DDCPacket.set(0xE5, 0xF010) == [0x84, 0x03, 0xE5, 0xF0, 0x10, 0xBD], "matches a frame captured from Dell's own software")

print("Talking to a simulated Dell")
do {
    let dell = FakeDell(), c = client(dell)
    check(c.read(0x10) == .value(VCPValue(current: 75, max: 100)), "reads brightness")
    check(c.write(0x10, 40) && dell.settings[0x10]!.cur == 40, "sets brightness")
    check(c.write(0x62, 0) && c.read(0x62) == .value(VCPValue(current: 0, max: 100)), "sets volume to zero and reads it back")
    check(c.read(0x8D) == .unsupported, "recognises a setting the monitor lacks")
    dell.damageNextReplies = 2
    check(c.read(0x10) == .value(VCPValue(current: 40, max: 100)), "retries past two damaged replies")
    dell.damageNextReplies = 99
    check(c.read(0x10) == .noAnswer, "gives up instead of trusting damaged data")
}
do {
    let dell = FakeDell(); dell.wantedOffset = 0x00
    check(client(dell).read(0x10) == .value(VCPValue(current: 75, max: 100)), "copes with adapters that want offset 0")
    let odd = FakeDell(); odd.lengthByteQuirk = true
    check(client(odd).read(0x62) == .value(VCPValue(current: 30, max: 100)), "copes with links that rewrite the length byte")
}
do {
    let dell = FakeDell(); dell.dead = true
    check(client(dell).read(0x10) == .noAnswer, "read: a silent adapter is reported")
    check(!client(dell).write(0x10, 10), "write: a silent adapter is reported")
    check(client(dell).capabilities() == nil, "capabilities: a silent adapter is reported")
}

print("Finding a style that gets answers")
do {
    let normal = FakeDell()
    check(DDCClient.findStyle(on: normal, pause: { _ in }) == .standard, "uses the standard one when it works")
    let picky = FakeDell(); picky.hatesRepeats = true
    let found = DDCClient.findStyle(on: picky, pause: { _ in })
    check(found?.repeats == 1, "falls back to single frames")
    if let found {
        check(DDCClient(bus: picky, style: found, pause: { _ in }).write(0x10, 20), "and keeps using that style")
    }
    let dead = FakeDell(); dead.dead = true
    check(DDCClient.findStyle(on: dead, pause: { _ in }) == nil, "reports when nothing works")
}

print("Adjusting on the Mac")
do {
    check(Gain.forLevel(0) == 0 && Gain.forLevel(100) == 1 && Gain.forLevel(50) == 0.25 && Gain.forLevel(400) == 1, "volume curve")
    check(Dimming.factor(100) == 1 && Dimming.factor(0) > 0.1, "full brightness is untouched and the lowest is not black")
    let stereo: [Float] = [1, -1, 1, -1]
    var out = [Float](repeating: 9, count: 4)
    Gain.copy(stereo, channels: 2, to: &out, channels: 2, frames: 2, from: 0.5, to: 0.5)
    check(out == [0.5, -0.5, 0.5, -0.5], "left and right at half gain")
    Gain.copy(stereo, channels: 2, to: &out, channels: 2, frames: 2, from: 0, to: 1)
    check(out == [0.5, -0.5, 1, -1], "glides from one level to the next")
    var wide = [Float](repeating: 9, count: 16)
    Gain.copy(stereo, channels: 2, to: &wide, channels: 8, frames: 2, from: 1, to: 1)
    check(wide == [1, -1, 0, 0, 0, 0, 0, 0, 1, -1, 0, 0, 0, 0, 0, 0], "eight-channel HDMI output")
    Gain.copy([0.25, 0.75], channels: 1, to: &out, channels: 2, frames: 2, from: 1, to: 1)
    check(out == [0.25, 0.25, 0.75, 0.75], "mono goes to both sides")
}

print("Capabilities")
do {
    let dell = FakeDell()
    check(client(dell).capabilities() == dell.caps, "reassembles the text from its pieces")
    dell.damageNextReplies = 3
    check(client(dell).capabilities() == dell.caps, "and survives damaged pieces")
    let p = Capabilities.parse(dell.caps)
    check(p[0x14] == [5, 8, 0xB, 0xC] && p[0x60] == [0x11, 0x12], "colour modes and inputs")
    check(p[0x10] == [] && p[0x87] == [] && p[0x01] == nil && p[0xE3] == nil, "only settings, not the command list")
    let compact = Capabilities.parse("vcp(101214(050C)60(1112))")
    check(compact[0x12] == [] && compact[0x14] == [5, 0xC] && compact[0x60] == [0x11, 0x12], "list without spaces")
    check(Capabilities.parse("garbage").isEmpty && Capabilities.parse("vcp(10 14(05").count == 2, "broken text does not crash")
}

print("EDID")
do {
    var e = [UInt8](repeating: 0, count: 128)
    e.replaceSubrange(0..<12, with: [0, 255, 255, 255, 255, 255, 255, 0, 0x10, 0xAC, 0x34, 0x12])
    e.replaceSubrange(72..<90, with: [0, 0, 0, 0xFC, 0] + Array("DELL S2725HSM".utf8))
    e[127] = 0 &- e.reduce(0, &+)
    let id = EDID(e)
    check(id?.vendor == EDID.dellVendor && id?.product == 0x1234 && id?.name == "DELL S2725HSM", "vendor, product, name")
    e[20] ^= 1
    check(EDID(e) == nil && EDID([]) == nil, "damaged data is refused")
}

print("Key steps")
check(Level.step(50, max: 100, up: true, fine: false) == 56 && Level.step(50, max: 100, up: false, fine: false) == 44, "one stop each way")
check(Level.step(99, max: 100, up: true, fine: false) == 100 && Level.step(100, max: 100, up: true, fine: false) == 100, "stops at the top")
check(Level.step(0, max: 100, up: false, fine: false) == 0 && Level.step(0, max: 100, up: false, fine: true) == 0, "stops at the bottom")
check(Level.step(50, max: 100, up: true, fine: true) == 51, "fine step is one unit")
var v = 0, presses = 0
while v < 100 { v = Level.step(v, max: 100, up: true, fine: false); presses += 1 }
check(presses == 16, "16 presses from empty to full")

print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
