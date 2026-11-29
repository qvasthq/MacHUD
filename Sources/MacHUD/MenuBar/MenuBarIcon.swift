import AppKit

/// Crisp 18x18 vector template icon for the macOS Menu Bar (rounded chip frame + telemetry pulse).
enum MenuBarIcon {
    static func makeTemplateImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()

            // Minimal rounded chip outline
            let frameRect = NSRect(x: 2.25, y: 2.75, width: 13.5, height: 12.5)
            let framePath = NSBezierPath(roundedRect: frameRect, xRadius: 3.0, yRadius: 3.0)
            framePath.lineWidth = 1.35
            framePath.stroke()

            // Crisp telemetry pulse wave across the center
            let pulse = NSBezierPath()
            pulse.move(to: NSPoint(x: 3.2, y: 9.0))
            pulse.line(to: NSPoint(x: 5.8, y: 9.0))
            pulse.line(to: NSPoint(x: 7.3, y: 12.6))
            pulse.line(to: NSPoint(x: 9.2, y: 5.4))
            pulse.line(to: NSPoint(x: 10.9, y: 10.8))
            pulse.line(to: NSPoint(x: 12.2, y: 9.0))
            pulse.line(to: NSPoint(x: 14.8, y: 9.0))
            pulse.lineWidth = 1.35
            pulse.lineCapStyle = .round
            pulse.lineJoinStyle = .round
            pulse.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }
}
