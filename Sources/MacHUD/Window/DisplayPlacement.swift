import AppKit

/// Pure multi-display placement geometry.
struct DisplayGeometry: Equatable {
    let frame: NSRect
    let visibleFrame: NSRect

    init(_ screen: NSScreen) {
        self.frame = screen.frame
        self.visibleFrame = screen.visibleFrame
    }

    static var current: [DisplayGeometry] {
        NSScreen.screens.map(DisplayGeometry.init)
    }
}

enum DisplayPlacement {
    static let defaultMargin: CGFloat = 20

    static func defaultFrame(size: NSSize) -> NSRect {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = visible.maxX - size.width - defaultMargin
        let y = visible.maxY - size.height - defaultMargin
        return clamp(NSRect(origin: NSPoint(x: x, y: y), size: size), into: visible)
    }

    static func restoreFrame(originX: Double?, originTopY: Double?, size: NSSize) -> NSRect {
        let displays = DisplayGeometry.current
        guard let x = originX, let topY = originTopY, !displays.isEmpty else {
            return defaultFrame(size: size)
        }
        let candidate = NSRect(x: x, y: topY - size.height, width: size.width, height: size.height)
        if let best = bestDisplay(containing: candidate, in: displays) {
            return clamp(candidate, into: best.visibleFrame)
        }
        return defaultFrame(size: size)
    }

    static func clampToBestScreen(_ frame: NSRect) -> NSRect {
        let displays = DisplayGeometry.current
        guard !displays.isEmpty else { return frame }
        if let best = bestDisplay(containing: frame, in: displays) {
            return clamp(frame, into: best.visibleFrame)
        }
        return clamp(frame, into: displays[0].visibleFrame)
    }

    private static func bestDisplay(containing frame: NSRect, in displays: [DisplayGeometry]) -> DisplayGeometry? {
        var best: (DisplayGeometry, CGFloat)?
        for d in displays {
            let inter = d.frame.intersection(frame)
            guard !inter.isNull else { continue }
            let area = inter.width * inter.height
            guard area > 0 else { continue }
            if best == nil || area > best!.1 { best = (d, area) }
        }
        return best?.0
    }

    private static func clamp(_ frame: NSRect, into bounds: NSRect) -> NSRect {
        var out = frame
        out.origin.x = min(max(frame.minX, bounds.minX), max(bounds.maxX - frame.width, bounds.minX))
        out.origin.y = min(max(frame.minY, bounds.minY), max(bounds.maxY - frame.height, bounds.minY))
        return NSRect(x: out.origin.x.rounded(), y: out.origin.y.rounded(), width: frame.width, height: frame.height)
    }
}
