import AppKit
import ServiceManagement

/// The panel under the menu bar icon.
@MainActor
final class PanelController: NSViewController {
    private let monitor: MonitorController
    private let width: CGFloat = 300
    private var layout = ""
    private var infoShown = false
    private var rows: [UInt8: SliderRow] = [:]
    private var presetMenu: NSPopUpButton?
    private var inputMenu: NSPopUpButton?
    private let stack = NSStackView()
    /// Called with the size the panel needs, whenever its contents change.
    var onResize: (NSSize) -> Void = { _ in }

    init(monitor: MonitorController) {
        self.monitor = monitor
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.widthAnchor.constraint(equalToConstant: width),
        ])
        view = root
    }

    /// Call when settings change. Rebuilds only if different controls are needed, so a drag is never interrupted.
    func update() {
        guard isViewLoaded else { return }
        let audio = AudioOutput.current()
        let customColor = monitor.values[VCP.colorPreset]?.current == VCP.customColorPreset
        let wanted = "\(monitor.state) \(monitor.name) \(monitor.values.keys.sorted()) \(monitor.presets) \(monitor.inputs) "
            + "\(customColor) \(MediaKeys.isAllowed) \(audio?.isMonitor ?? false) \(audio?.name ?? "") "
            + "\(monitor.wantsVolumeOnMac) \(monitor.volumeProblem ?? "") \(infoShown)"
        if wanted != layout {
            layout = wanted
            rebuild(audio: audio, customColor: customColor)
        }
        for (code, row) in rows {
            if let value = monitor.values[code] { row.show(value) }
        }
        rows[VCP.volume]?.symbol = monitor.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        select(monitor.values[VCP.colorPreset]?.current, in: presetMenu)
        select(monitor.values[VCP.input]?.current, in: inputMenu)
    }

    // MARK: Building

    private func rebuild(audio: AudioOutput?, customColor: Bool) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rows = [:]
        presetMenu = nil
        inputMenu = nil

        let title = NSTextField(labelWithString: monitor.isPresent ? monitor.name : "DellBar")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        add(title)

        if monitor.state == .searching { add(note("Looking for the monitor…")) }
        if monitor.state == .noMonitor { add(note("No external monitor connected.")) }

        if monitor.isPresent {
            addSlider(VCP.brightness, "sun.max.fill", "Brightness")
            addSlider(VCP.volume, "speaker.wave.2.fill", "Volume") { [monitor] in monitor.toggleMute() }
            addSlider(VCP.contrast, "circle.lefthalf.filled", "Contrast")
            addSlider(VCP.sharpness, "triangle", "Sharpness")

            if !monitor.presets.isEmpty, monitor.values[VCP.colorPreset] != nil {
                presetMenu = addMenu("Color mode", monitor.presets.map { ($0, Names.preset($0)) }, #selector(presetChosen))
            }
            if customColor {
                addSlider(VCP.redGain, "r.circle", "Red")
                addSlider(VCP.greenGain, "g.circle", "Green")
                addSlider(VCP.blueGain, "b.circle", "Blue")
            }
            if monitor.inputs.count > 1, monitor.values[VCP.input] != nil {
                inputMenu = addMenu("Input", monitor.inputs.map { ($0, Names.input($0)) }, #selector(inputChosen))
            }
        }

        if infoShown { add(note(infoText(audio))) }

        let needsAttention = !MediaKeys.isAllowed || monitor.volumeProblem != nil
        let info = iconButton(needsAttention ? "exclamationmark.circle" : "info.circle", "Info", #selector(toggleInfo))
        if needsAttention { info.contentTintColor = .systemOrange }
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        add(row([info, space, iconButton("ellipsis.circle", "Options", #selector(openMenu))]), fill: true)

        // Add the height up from the parts. Asking the panel itself gives back its old, larger height after something is hidden.
        let parts = stack.arrangedSubviews.map { $0.fittingSize.height }
        let gaps = stack.spacing * CGFloat(max(parts.count - 1, 0))
        let size = NSSize(width: width, height: (parts.reduce(0, +) + gaps + stack.edgeInsets.top + stack.edgeInsets.bottom).rounded(.up))
        preferredContentSize = size
        onResize(size)
    }

    private func add(_ item: NSView, fill: Bool = false) {
        stack.addArrangedSubview(item)
        if fill { item.widthAnchor.constraint(equalToConstant: width - 32).isActive = true }
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.distribution = .fill
        return row
    }

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.isSelectable = false
        label.preferredMaxLayoutWidth = width - 32
        return label
    }

    private func infoText(_ audio: AudioOutput?) -> String {
        var parts: [String] = []
        switch monitor.state {
        case .searching, .noMonitor:
            break
        case .ready:
            parts.append("DellBar is changing the monitor's own settings.")
        case .onMac:
            parts.append("The monitor isn't answering, so DellBar adjusts brightness and volume on the Mac. Check that Others → DDC/CI is on in the monitor's menu. If it is, your HDMI converter probably blocks commands.")
            parts.append("Set the monitor's own brightness and volume to 100 once, with its joystick. After that these sliders do it all, and you can leave the buttons alone.")
        }
        if monitor.isPresent, let audio, !audio.isMonitor {
            parts.append("Volume here is for sound that plays through the monitor. Right now your Mac is using \(audio.name).")
        } else if let problem = monitor.volumeProblem {
            parts.append(problem)
        } else if monitor.state == .onMac, monitor.wantsVolumeOnMac {
            parts.append("No sound? Allow DellBar under Privacy & Security → Screen & System Audio Recording. It only changes the loudness and records nothing.")
        }
        if !MediaKeys.isAllowed {
            parts.append("To use the keyboard's brightness and volume keys, allow DellBar under Privacy & Security → Accessibility.")
        }
        return parts.isEmpty ? "DellBar controls your Dell monitor's brightness and volume." : parts.joined(separator: "\n\n")
    }

    private func iconButton(_ symbol: String, _ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: "", target: self, action: action)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = title
        button.setAccessibilityLabel(title)
        return button
    }

    private func addSlider(_ code: UInt8, _ symbol: String, _ title: String, onIcon: (() -> Void)? = nil) {
        guard monitor.values[code] != nil else { return }
        let row = SliderRow(symbol: symbol, title: title, onIcon: onIcon) { [monitor] value in monitor.set(code, to: value) }
        rows[code] = row
        add(row, fill: true)
    }

    private func addMenu(_ title: String, _ choices: [(Int, String)], _ action: Selector) -> NSPopUpButton {
        let menu = NSPopUpButton(frame: .zero, pullsDown: false)
        for (value, name) in choices {
            menu.addItem(withTitle: name)
            menu.lastItem?.tag = value
        }
        menu.target = self
        menu.action = action
        menu.setAccessibilityLabel(title)
        let label = NSTextField(labelWithString: title)
        label.setContentHuggingPriority(.init(1), for: .horizontal)
        add(row([label, menu]), fill: true)
        return menu
    }

    private func select(_ value: Int?, in menu: NSPopUpButton?) {
        guard let menu else { return }
        if let value, menu.selectItem(withTag: value) { return }
        menu.select(nil)
    }

    // MARK: Actions

    @objc private func presetChosen(_ sender: NSPopUpButton) {
        monitor.set(VCP.colorPreset, to: sender.selectedTag())
    }

    @objc private func inputChosen(_ sender: NSPopUpButton) {
        let chosen = sender.selectedTag()
        guard chosen != monitor.values[VCP.input]?.current else { return }
        let alert = NSAlert()
        alert.messageText = "Switch the monitor to \(Names.input(chosen))?"
        alert.informativeText = "It will stop showing your Mac. If you can't switch back from here, use the joystick on the back of the monitor."
        alert.addButton(withTitle: "Switch")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            monitor.set(VCP.input, to: chosen)
        }
        update()
    }

    @objc private func toggleInfo() {
        infoShown.toggle()
        update()
    }

    /// Call when the panel closes, so that it opens small again.
    func collapse() { infoShown = false }

    @objc private func openMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(option("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled))
        if monitor.state == .onMac {
            menu.addItem(option("Control Volume on the Mac", #selector(toggleVolumeOnMac), on: monitor.wantsVolumeOnMac))
        }
        if !MediaKeys.isAllowed {
            menu.addItem(option("Allow Keyboard Keys…", #selector(allowKeys)))
        }
        menu.addItem(.separator())
        menu.addItem(option("Quit DellBar", #selector(quitApp)))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 6), in: sender)
    }

    private func option(_ title: String, _ action: Selector, on: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        return item
    }

    @objc private func toggleVolumeOnMac() {
        monitor.setVolumeOnMac(!monitor.wantsVolumeOnMac)
        update()
    }

    @objc private func allowKeys() {
        MediaKeys.askForPermission()
    }

    @objc private func toggleLogin() {
        let login = SMAppService.mainApp
        do {
            if login.status == .enabled { try login.unregister() } else { try login.register() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change the login setting"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

/// An icon, a slider and a number.
@MainActor
private final class SliderRow: NSStackView {
    private let iconButton: NSButton
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let number = NSTextField(labelWithString: "")
    private let title: String
    private let onIcon: (() -> Void)?
    private let onMove: (Int) -> Void

    var symbol: String { didSet { if symbol != oldValue { updateIcon() } } }

    init(symbol: String, title: String, onIcon: (() -> Void)?, onMove: @escaping (Int) -> Void) {
        self.symbol = symbol
        self.title = title
        self.onIcon = onIcon
        self.onMove = onMove
        iconButton = NSButton(title: "", target: nil, action: nil)
        super.init(frame: .zero)

        iconButton.isBordered = false
        iconButton.imagePosition = .imageOnly
        iconButton.target = self
        iconButton.action = #selector(iconClicked)
        iconButton.toolTip = onIcon == nil ? title : "Mute"
        iconButton.setAccessibilityLabel(onIcon == nil ? title : "Mute")
        iconButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        updateIcon()

        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.toolTip = title
        slider.setAccessibilityLabel(title)

        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        number.textColor = .secondaryLabelColor
        number.alignment = .right
        number.widthAnchor.constraint(equalToConstant: 28).isActive = true

        orientation = .horizontal
        distribution = .fill
        spacing = 8
        [iconButton, slider, number].forEach { addArrangedSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ value: VCPValue) {
        slider.maxValue = Double(value.max)
        if slider.integerValue != value.current { slider.integerValue = value.current }
        number.stringValue = "\(value.current)"
    }

    private func updateIcon() {
        iconButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
    }

    @objc private func sliderMoved() { onMove(slider.integerValue) }
    @objc private func iconClicked() { onIcon?() }
}
