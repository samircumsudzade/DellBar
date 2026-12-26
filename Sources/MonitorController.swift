import AppKit

/// What the panel and the keys work with: the monitor's current settings, on the main thread.
/// Changes show at once and are sent in the background; during a fast drag only the newest value goes out.
@MainActor
final class MonitorController {
    enum State: Equatable {
        case searching
        case noMonitor
        case onMac   // the monitor can't be reached, so the Mac adjusts picture and sound before sending them
        case ready
    }

    private(set) var state = State.searching
    private(set) var name = "Monitor"
    private(set) var values: [UInt8: VCPValue] = [:]
    private(set) var presets: [Int] = []
    private(set) var inputs: [Int] = []
    var onChange: () -> Void = {}
    /// After every attempt to reach the monitor, whether or not anything changed.
    var onRefreshed: () -> Void = {}

    private let link = MonitorLink()
    private let queue = DispatchQueue(label: "ddc", qos: .userInitiated)
    private let outbox = Outbox()
    private var changedAt: [UInt8: Date] = [:]
    private var refreshing = false
    private var refreshAgain = false
    private var pendingRefresh: DispatchWorkItem?
    private var identity: EDID?
    private let dimmer = SoftwareDimmer()
    private let volume = SoftwareVolume()
    private let defaults = UserDefaults.standard

    var isPresent: Bool { state == .ready || state == .onMac }

    // MARK: Changing settings

    func set(_ code: UInt8, to value: Int) {
        guard isPresent, values[code] != nil else { return }
        let limit = values[code]?.max ?? 100
        values[code] = VCPValue(current: value, max: limit)
        changedAt[code] = Date()
        if code == VCP.volume, value > 0 {
            muted = false
            defaults.set(value, forKey: "volumeBeforeMute")
        }
        if state == .onMac {
            defaults.set(value, forKey: "onMac-\(code)")
            applyOnMac()
            onChange()
            return
        }
        outbox.put(code, value)
        queue.async { [link, outbox] in outbox.send(over: link) }
        onChange()
        // A colour mode brings its own brightness and gains, so look again once it has settled.
        if code == VCP.colorPreset { refreshSoon(after: 1.5) }
    }

    func step(_ code: UInt8, up: Bool, fine: Bool) {
        let now = values[code] ?? VCPValue(current: 50, max: 100)
        if code == VCP.volume, now.current == 0, up, let level = volumeBeforeMute {
            set(code, to: level)
        } else {
            set(code, to: Level.step(now.current, max: now.max, up: up, fine: fine))
        }
    }

    // MARK: Mute. These Dells have no mute command; Dell's own software also sets the volume to zero.

    private var muted = false
    var isMuted: Bool { values[VCP.volume]?.current == 0 }
    private var volumeBeforeMute: Int? {
        let level = defaults.integer(forKey: "volumeBeforeMute")
        return muted && level > 0 ? level : nil
    }

    func toggleMute() {
        if isMuted {
            let level = defaults.integer(forKey: "volumeBeforeMute")
            set(VCP.volume, to: level > 0 ? level : 25)
        } else {
            muted = true
            set(VCP.volume, to: 0)
        }
    }

    // MARK: Reading settings

    func refreshSoon(after seconds: Double) {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async { self?.refresh() }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func refresh() {
        if refreshing { refreshAgain = true; return }
        refreshing = true
        let started = Date()
        let savedCapabilities = defaults.dictionary(forKey: "capabilities") as? [String: String] ?? [:]
        queue.async { [link, outbox] in
            guard link.connect() else {
                DispatchQueue.main.async { self.finish(.noMonitor) }
                return
            }
            let edid = link.bus?.edid
            DispatchQueue.main.async { self.found(edid) }

            var brightness = link.read(VCP.brightness)
            if brightness == .noAnswer, link.findWorkingStyle() { brightness = link.read(VCP.brightness) }
            guard brightness != .noAnswer else {
                DispatchQueue.main.async { self.finish(.onMac) }
                return
            }
            let answer = brightness
            DispatchQueue.main.async {
                if self.state == .onMac { self.values = [:] }
                self.state = .ready
                self.applyOnMac()
                self.received(VCP.brightness, answer, since: started)
            }
            for code in [VCP.volume, VCP.contrast, VCP.sharpness, VCP.colorPreset, VCP.input,
                         VCP.redGain, VCP.greenGain, VCP.blueGain] {
                outbox.send(over: link)   // a slider being dragged shouldn't wait for all of this
                let reply = link.read(code)
                DispatchQueue.main.async { self.received(code, reply, since: started) }
            }
            // The list of colour modes and inputs never changes, so ask for it once per model.
            let key = edid.map { "\($0.vendor)-\($0.product)" } ?? "unknown"
            let text = savedCapabilities[key] ?? link.capabilities()
            DispatchQueue.main.async {
                if let text {
                    self.defaults.set(savedCapabilities.merging([key: text]) { $1 }, forKey: "capabilities")
                    let supported = Capabilities.parse(text)
                    self.presets = supported[VCP.colorPreset] ?? []
                    self.inputs = supported[VCP.input] ?? []
                }
                self.finish(.ready)
            }
        }
    }

    private func found(_ edid: EDID?) {
        if edid != identity {
            values = [:]
            presets = []
            inputs = []
            muted = false
        }
        identity = edid
        name = edid?.name.map { $0.replacingOccurrences(of: "DELL", with: "Dell") } ?? "Monitor"
    }

    private func received(_ code: UInt8, _ reply: VCPReply, since started: Date) {
        // Don't let an answer that was already on its way undo what the person just changed.
        if let changed = changedAt[code], changed > started { return }
        switch reply {
        case .value(var value):
            // Dell keeps status flags in the upper byte of these.
            if [VCP.volume, VCP.input, VCP.colorPreset].contains(code) {
                value.current &= 0xFF
                value.max &= 0xFF
            }
            values[code] = value.max > 0 ? value : nil
            if code == VCP.volume, value.current > 0 {
                muted = false
                defaults.set(value.current, forKey: "volumeBeforeMute")
            }
        case .unsupported:
            values[code] = nil
        case .noAnswer:
            break
        }
        onChange()
    }

    private func finish(_ newState: State) {
        // A picture without a control line at all (some docks) can still be adjusted on the Mac.
        state = newState == .noMonitor && screen != nil ? .onMac : newState
        refreshing = false
        volumeProblem = nil
        applyOnMac()
        onRefreshed()
        if refreshAgain {
            refreshAgain = false
            refresh()
        }
    }

    // MARK: Adjusting on the Mac, when the monitor can't be reached

    /// On unless the person switched it off.
    private(set) lazy var wantsVolumeOnMac = defaults.object(forKey: "volumeOnMac") as? Bool ?? true
    private(set) var volumeProblem: String?
    private var shownState = State.searching
    private var shownProblem: String?

    func setVolumeOnMac(_ on: Bool) {
        wantsVolumeOnMac = on
        volumeProblem = nil
        defaults.set(on, forKey: "volumeOnMac")
        applyOnMac()
    }

    /// Brings the Mac's own adjustments in line with the current state. Safe to call at any time;
    /// called regularly, because macOS resets the picture after sleep and display changes.
    func applyOnMac() {
        let before = values
        let onMac = state == .onMac
        if onMac {
            let bright = savedOnMac(VCP.brightness), loud = savedOnMac(VCP.volume)
            values = [VCP.brightness: VCPValue(current: bright, max: 100)]
            if let screen { dimmer.apply(Dimming.factor(bright), to: screen.displayID) }

            if wantsVolumeOnMac, volumeProblem == nil, let audio = AudioOutput.current(), audio.isMonitor, !audio.macCanSetVolume {
                volume.gain = Gain.forLevel(loud)
                // Until macOS's permission is given, only silence arrives, and it takes a fresh start to notice
                // that it has been given. Once sound has come through, this never happens again.
                if volume.heardSound {
                    defaults.set(true, forKey: "volumeWorks")
                } else if !defaults.bool(forKey: "volumeWorks"), volume.secondsRunning > 10 {
                    volume.stop()
                }
                volumeProblem = volume.start(on: audio)
            } else {
                volume.stop()
            }
            if volume.isRunning { values[VCP.volume] = VCPValue(current: loud, max: 100) }
        } else {
            dimmer.restore()
            volume.stop()
        }
        if state != shownState || values != before || volumeProblem != shownProblem {
            shownState = state
            shownProblem = volumeProblem
            onChange()
        }
    }

    private func savedOnMac(_ code: UInt8) -> Int {
        defaults.object(forKey: "onMac-\(code)") as? Int ?? 100
    }

    func stopAdjustingOnMac() {
        dimmer.restore()
        volume.stop()
    }

    // MARK: Which screen is it?

    var screen: NSScreen? {
        let external = NSScreen.screens.filter { CGDisplayIsBuiltin($0.displayID) == 0 }
        guard let identity else { return external.first }
        return external.first {
            Int(CGDisplayVendorNumber($0.displayID)) == identity.vendor && Int(CGDisplayModelNumber($0.displayID)) == identity.product
        } ?? external.first
    }

    /// Brightness keys follow the pointer: over this monitor they control it, over the MacBook's
    /// own screen they keep doing what they always did. With the lid closed this monitor always gets them.
    var ownsBrightnessKeys: Bool {
        guard isPresent, let screen else { return false }
        if !NSScreen.screens.contains(where: { CGDisplayIsBuiltin($0.displayID) != 0 }) { return true }
        return NSMouseInRect(NSEvent.mouseLocation, screen.frame, false)
    }
}

/// Changes waiting to be sent. Only the newest value of each setting is kept.
private final class Outbox: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [UInt8: Int] = [:]

    func put(_ code: UInt8, _ value: Int) {
        lock.lock()
        waiting[code] = value
        lock.unlock()
    }

    private func take() -> (code: UInt8, value: Int)? {
        lock.lock()
        defer { lock.unlock() }
        guard let next = waiting.first else { return nil }
        waiting[next.key] = nil
        return (next.key, next.value)
    }

    func send(over link: MonitorLink) {
        while let next = take() {
            if !link.write(next.code, next.value), link.connect() { link.write(next.code, next.value) }
        }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
