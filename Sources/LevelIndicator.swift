import AppKit

/// The brief on-screen bar after a key press, shown on the monitor being changed.
@MainActor
final class LevelIndicator {
    private let window: NSPanel
    private let icon = NSImageView()
    private let bar = Bar()
    private var hide: DispatchWorkItem?

    private final class Bar: NSView {
        var fraction = 0.0 { didSet { needsDisplay = true } }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
            guard fraction > 0 else { return }
            NSColor.labelColor.setFill()
            let filled = NSRect(x: 0, y: 0, width: max(bounds.height, bounds.width * CGFloat(fraction)), height: bounds.height)
            NSBezierPath(roundedRect: filled, xRadius: 3, yRadius: 3).fill()
        }
    }

    init() {
        let size = NSSize(width: 260, height: 52)
        window = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .hudWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 16
        background.layer?.masksToBounds = true

        icon.frame = NSRect(x: 16, y: 14, width: 24, height: 24)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        icon.contentTintColor = .labelColor
        bar.frame = NSRect(x: 54, y: 23, width: size.width - 74, height: 6)
        background.addSubview(icon)
        background.addSubview(bar)
        window.contentView = background
    }

    func show(symbol: String, value: VCPValue, on screen: NSScreen?) {
        guard let screen = screen ?? NSScreen.main else { return }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        bar.fraction = value.max > 0 ? Double(value.current) / Double(value.max) : 0

        let area = screen.visibleFrame
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.minY + 90))
        window.alphaValue = 1
        window.orderFrontRegardless()

        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            DispatchQueue.main.async { self?.window.orderOut(nil) }
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }
}
