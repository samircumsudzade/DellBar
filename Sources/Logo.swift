import AppKit

/// The menu bar version of the app's logo: a level, like the sliders in Control Center.
enum Logo {
    static func menuBar() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let tube = NSBezierPath(roundedRect: NSRect(x: 5, y: 1.75, width: 8, height: 14.5), xRadius: 4, yRadius: 4)
            tube.lineWidth = 1.5
            tube.stroke()

            let level = NSBezierPath()
            level.move(to: NSPoint(x: 5, y: 9.4))
            level.line(to: NSPoint(x: 5, y: 5.75))
            level.appendArc(withCenter: NSPoint(x: 9, y: 5.75), radius: 4, startAngle: 180, endAngle: 360)
            level.line(to: NSPoint(x: 13, y: 9.4))
            level.close()
            level.fill()
            return true
        }
        image.isTemplate = true   // macOS picks black or white to suit the menu bar
        image.accessibilityDescription = "DellBar"
        return image
    }
}
