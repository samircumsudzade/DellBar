import Foundation
import IOKit

/// The control line inside the video cable, reached through IOKit's IOAVService calls.
/// Apple doesn't document them, but they are the only route on Apple silicon; MonitorControl,
/// m1ddc and BetterDisplay rely on the same ones. Looked up at run time so that a macOS update
/// that removes them leaves the app saying "can't control" instead of crashing.
final class AVServiceBus: I2CBus {
    private typealias CreateFunction = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias TransferFunction = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> Int32

    private struct Functions {
        let create: CreateFunction
        let read: TransferFunction
        let write: TransferFunction

        static func load() -> Functions? {
            guard let kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
                  let create = dlsym(kit, "IOAVServiceCreateWithService"),
                  let read = dlsym(kit, "IOAVServiceReadI2C"),
                  let write = dlsym(kit, "IOAVServiceWriteI2C") else { return nil }
            return Functions(create: unsafeBitCast(create, to: CreateFunction.self),
                             read: unsafeBitCast(read, to: TransferFunction.self),
                             write: unsafeBitCast(write, to: TransferFunction.self))
        }
    }

    private let functions: Functions
    private let service: CFTypeRef
    private let chip: UInt32
    let edid: EDID?
    /// Result codes of the last transfers, for `diagnose`.
    private(set) var lastWriteStatus: Int32 = 0
    private(set) var lastReadStatus: Int32 = 0

    private init(functions: Functions, service: CFTypeRef, chip: UInt32) {
        self.functions = functions
        self.service = service
        self.chip = chip
        var bytes = [UInt8](repeating: 0, count: 128)
        let status = functions.read(service, 0x50, 0, &bytes, 128)
        edid = status == 0 ? EDID(bytes) : nil
    }

    func write(_ bytes: [UInt8]) -> Bool {
        var bytes = bytes
        lastWriteStatus = functions.write(service, chip, 0x51, &bytes, UInt32(bytes.count))
        return lastWriteStatus == 0
    }

    func read(count: Int, offset: UInt8) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        lastReadStatus = functions.read(service, chip, UInt32(offset), &bytes, UInt32(count))
        return lastReadStatus == 0 ? bytes : nil
    }

    /// Every external monitor the Mac has a control line to.
    static func all() -> [AVServiceBus] {
        guard let functions = Functions.load() else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }
        var found: [AVServiceBus] = []
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }
            guard property("Location", of: entry) == "External",
                  let service = functions.create(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
            found.append(AVServiceBus(functions: functions, service: service, chip: chipAddress(for: entry)))
        }
        return found
    }

    /// 0x37 is the standard address. Macs with a built-in HDMI port behind an MCDP29xx chip use 0xB7.
    private static func chipAddress(for entry: io_service_t) -> UInt32 {
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { return 0x37 }
        defer { IOObjectRelease(parent) }
        return property("EPICProviderClass", of: parent) == "AppleDCPMCDP29XX" ? 0xB7 : 0x37
    }

    private static func property(_ key: String, of entry: io_registry_entry_t) -> String? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
    }
}

/// The monitor the app is currently talking to. Use from one queue only: each call blocks for
/// about a tenth of a second, and overlapping conversations garble each other.
final class MonitorLink: @unchecked Sendable {
    private(set) var bus: AVServiceBus?
    private var style = DDCStyle.standard

    /// Keeps the app and its command-line mode from talking at the same moment.
    private let lock = open(NSTemporaryDirectory() + "dellbar-ddc.lock", O_CREAT | O_RDWR, 0o600)

    private func exclusively<T>(_ body: () -> T) -> T {
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { flock(lock, LOCK_UN) } }
        return body()
    }

    /// Looks the monitor up again; needed after sleep or replugging. Prefers a Dell.
    func connect() -> Bool {
        exclusively {
            let all = AVServiceBus.all()
            bus = all.first { $0.edid?.vendor == EDID.dellVendor } ?? all.first
            return bus != nil
        }
    }

    /// Looks for a way of asking that this converter and monitor respond to. Takes a few seconds when there is none.
    func findWorkingStyle() -> Bool {
        guard let bus else { return false }
        return exclusively {
            guard let found = DDCClient.findStyle(on: bus) else { return false }
            style = found
            return true
        }
    }

    func read(_ code: UInt8) -> VCPReply {
        guard let bus else { return .noAnswer }
        return exclusively { DDCClient(bus: bus, style: style).read(code) }
    }

    @discardableResult
    func write(_ code: UInt8, _ value: Int) -> Bool {
        guard let bus else { return false }
        return exclusively { DDCClient(bus: bus, style: style).write(code, value) }
    }

    func capabilities() -> String? {
        guard let bus else { return nil }
        return exclusively { DDCClient(bus: bus, style: style).capabilities() }
    }
}
