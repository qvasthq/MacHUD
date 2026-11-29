import AppKit

/// Non-activating borderless NSPanel supporting Floating Overlay and Desktop-Pinned modes,
/// plus Option-hold temporary override when Click-Through is enabled.
final class HUDPanel: NSPanel {
    var onPositionCommitted: ((NSRect) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var onOptionOverrideChanged: ((Bool) -> Void)?

    private var configuredWindowMode: HUDWindowMode = .floating
    private var configuredClickThrough = false
    private var isCustomizing = false
    private var optionHeld = false
    private var dragStartScreenPoint: NSPoint?
    private var dragStartOrigin: NSPoint?

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        animationBehavior = .none
        isRestorable = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        isMovable = true
        title = "MacHUD"
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func applyWindowMode(_ mode: HUDWindowMode) {
        configuredWindowMode = mode
        refreshWindowBehavior()
    }

    func applyClickThrough(_ enabled: Bool) {
        configuredClickThrough = enabled
        updateMouseTransparency()
    }

    func setCustomizing(_ active: Bool) {
        guard isCustomizing != active else { return }
        isCustomizing = active
        refreshWindowBehavior()
        updateMouseTransparency()
    }

    func setOptionKeyHeld(_ held: Bool) {
        guard optionHeld != held else { return }
        optionHeld = held
        if configuredClickThrough && !isCustomizing {
            updateMouseTransparency()
            onOptionOverrideChanged?(held)
        }
    }

    private func refreshWindowBehavior() {
        let effectiveMode: HUDWindowMode = isCustomizing ? .floating : configuredWindowMode
        switch effectiveMode {
        case .floating:
            level = .floating
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        case .desktop:
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            level = NSWindow.Level(rawValue: desktopLevel)
            collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
        orderFrontRegardless()
    }

    private func updateMouseTransparency() {
        ignoresMouseEvents = !isCustomizing && configuredClickThrough && !optionHeld
    }

    /// Resizes the panel while keeping its top edge anchored so expanding/collapsing feels natural.
    func resizeKeepingTopEdge(to newSize: NSSize) {
        let oldFrame = frame
        let newOriginY = oldFrame.maxY - newSize.height
        let target = DisplayPlacement.clampToBestScreen(
            NSRect(x: oldFrame.minX, y: newOriginY, width: newSize.width, height: newSize.height)
        )
        setFrame(target, display: true, animate: false)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown:
            onRightClick?(event)
            return
        case .leftMouseDown:
            if shouldAllowWindowDrag(for: event) {
                dragStartScreenPoint = NSEvent.mouseLocation
                dragStartOrigin = frame.origin
            } else {
                dragStartScreenPoint = nil
                dragStartOrigin = nil
            }
        case .leftMouseDragged:
            if let startPt = dragStartScreenPoint, let startOrigin = dragStartOrigin {
                let cur = NSEvent.mouseLocation
                let nextOrigin = NSPoint(
                    x: (startOrigin.x + (cur.x - startPt.x)).rounded(),
                    y: (startOrigin.y + (cur.y - startPt.y)).rounded()
                )
                setFrameOrigin(nextOrigin)
                return
            }
        case .leftMouseUp:
            if dragStartScreenPoint != nil {
                dragStartScreenPoint = nil
                dragStartOrigin = nil
                let clamped = DisplayPlacement.clampToBestScreen(frame)
                if clamped != frame {
                    setFrameOrigin(clamped.origin)
                }
                onPositionCommitted?(frame)
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    private func shouldAllowWindowDrag(for event: NSEvent) -> Bool {
        guard let contentView else { return true }
        // NSView.hitTest(_:) expects a point in its superview's (unflipped window) coordinates.
        guard let hit = contentView.hitTest(event.locationInWindow) else { return true }
        // Don't hijack clicks on interactive controls, buttons, or Customize rows
        var cur: NSView? = hit
        while let v = cur {
            if v.identifier?.rawValue.hasPrefix("interactive.") == true {
                return false
            }
            if let ctrl = v as? NSControl {
                // Static NSTextField labels (e.g. header title/subtitle) must allow window dragging
                if let tf = ctrl as? NSTextField, !tf.isEditable, !tf.isSelectable {
                    // fall through
                } else {
                    return false
                }
            }
            cur = v.superview
        }
        return true
    }
}
