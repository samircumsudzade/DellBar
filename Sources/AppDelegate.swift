import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let monitor = MonitorController()
    private let keys = MediaKeys()
    private let indicator = LevelIndicator()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem?
    private var panel: PanelController?
    private var retriesLeft = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Logo.menuBar()
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item

        let panel = PanelController(monitor: monitor)
        self.panel = panel
        popover.contentViewController = panel
        panel.onResize = { [weak self] size in self?.popover.contentSize = size }
        popover.behavior = .transient
        popover.delegate = self

        AudioOutput.onChange { [weak self] in
            MainActor.assumeIsolated { self?.soundMoved() }
        }
        monitor.onChange = { [weak self] in self?.monitorChanged() }
        monitor.onRefreshed = { [weak self] in self?.monitorRefreshed() }
        keys.onKey = { [weak self] key, pressed, isRepeat, fine in
            self?.handle(key, pressed: pressed, isRepeat: isRepeat, fine: fine) ?? false
        }

        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displaysChanged), name: name, object: nil)
        }

        displaysChanged()

        if !MediaKeys.isAllowed, !UserDefaults.standard.bool(forKey: "askedForKeys") {
            UserDefaults.standard.set(true, forKey: "askedForKeys")
            MediaKeys.askForPermission()
        }
        checkPermission()
        // macOS doesn't announce when the permission is switched on or off, or when it resets the picture.
        Timer.scheduledTimer(timeInterval: 2, target: self, selector: #selector(lookAgain), userInfo: nil, repeats: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stopAdjustingOnMac()
    }

    func popoverDidClose(_ notification: Notification) {
        panel?.collapse()
    }

    @objc private func lookAgain() {
        checkPermission()
        if monitor.state == .onMac { monitor.applyOnMac() }
    }

    private func soundMoved() {
        if monitor.state == .onMac { monitor.applyOnMac() }
        if popover.isShown { panel?.update() }
    }

    private func checkPermission() {
        let allowed = MediaKeys.isAllowed
        guard allowed != keys.isRunning else { return }
        if allowed { keys.start() } else { keys.stop() }
        if popover.isShown { panel?.update() }
    }

    // MARK: Monitor

    @objc private func displaysChanged() {
        // A monitor needs a moment after waking or plugging in before it answers.
        retriesLeft = 3
        monitor.refreshSoon(after: 1.5)
    }

    private func monitorChanged() {
        statusItem?.button?.appearsDisabled = !monitor.isPresent
        if popover.isShown { panel?.update() }
    }

    private func monitorRefreshed() {
        switch monitor.state {
        case .ready:
            retriesLeft = 0
        case .onMac, .noMonitor:
            if retriesLeft > 0, monitor.screen != nil {
                retriesLeft -= 1
                monitor.refreshSoon(after: 4)
            }
        case .searching:
            break
        }
    }

    @objc private func togglePanel() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem?.button, let panel else { return }
        _ = panel.view   // make sure it is loaded before filling it in
        panel.update()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApplication.shared.activate(ignoringOtherApps: true)
        // Pick up anything changed with the joystick since last time.
        monitor.refresh()
    }

    // MARK: Keys

    private func handle(_ key: MediaKeys.Key, pressed: Bool, isRepeat: Bool, fine: Bool) -> Bool {
        switch key {
        case .brightnessUp, .brightnessDown:
            guard monitor.ownsBrightnessKeys else { return false }
            if pressed {
                monitor.step(VCP.brightness, up: key == .brightnessUp, fine: fine)
                show(VCP.brightness, "sun.max.fill")
            }
        case .volumeUp, .volumeDown, .mute:
            // Only when sound goes to the monitor, where the Mac can't change the volume itself.
            guard monitor.values[VCP.volume] != nil, monitor.isPresent, let audio = AudioOutput.current(), audio.isMonitor, !audio.macCanSetVolume else {
                return false
            }
            if pressed {
                if key != .mute {
                    monitor.step(VCP.volume, up: key == .volumeUp, fine: fine)
                } else if !isRepeat {
                    monitor.toggleMute()
                }
                show(VCP.volume, monitor.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }
        }
        return true
    }

    private func show(_ code: UInt8, _ symbol: String) {
        guard let value = monitor.values[code] else { return }
        indicator.show(symbol: symbol, value: value, on: monitor.screen)
    }
}
