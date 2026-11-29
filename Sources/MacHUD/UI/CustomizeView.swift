import AppKit

/// Inline Customize panel toggled by the gear button:
/// - Collapsed Mode checkboxes + drag-to-reorder handles
/// - Expanded Mode checkboxes + drag-to-reorder handles
/// - Mode [Floating | Desktop], Click-through toggle, Interval [1s | 2s | 5s], Opacity slider, Done button
final class CustomizeView: NSView {
    var onConfigChanged: ((MacHUDConfig) -> Void)?
    var onDone: (() -> Void)?

    private var config: MacHUDConfig

    private let collapsedListView: ReorderableMetricListView
    private let expandedListView: ReorderableMetricListView
    private let modeControl: NSSegmentedControl
    private let clickThroughSwitch: NSSwitch
    private let intervalControl: NSSegmentedControl
    private let opacitySlider: NSSlider
    private let opacityLabel: NSTextField
    private let clickHintLabel: NSTextField
    private let doneButton: PillAccentButton

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static let rowHeight: CGFloat = 23
    static let preferredHeight: CGFloat = {
        let listH = CGFloat(HUDMetricID.allCases.count) * rowHeight
        // Collapsed header (24) + list + divider (12) + Expanded header (24) + list + divider (12) + controls (86) + done (48)
        return 10 + 22 + listH + 12 + 22 + listH + 12 + 86 + 48
    }()

    init(config: MacHUDConfig) {
        self.config = config
        self.collapsedListView = ReorderableMetricListView(
            order: config.collapsedOrder,
            enabled: config.collapsedEnabled
        )
        self.expandedListView = ReorderableMetricListView(
            order: config.expandedOrder,
            enabled: config.expandedEnabled
        )

        self.modeControl = NSSegmentedControl(labels: ["Floating", "Desktop"], trackingMode: .selectOne, target: nil, action: nil)
        self.clickThroughSwitch = NSSwitch()
        self.intervalControl = NSSegmentedControl(labels: ["1s", "2s", "5s"], trackingMode: .selectOne, target: nil, action: nil)
        self.opacitySlider = NSSlider(value: config.opacity, minValue: 0.55, maxValue: 0.98, target: nil, action: nil)
        self.opacityLabel = NSTextField(labelWithString: "\(Int((config.opacity * 100).rounded()))%")
        self.clickHintLabel = NSTextField(labelWithString: "Hold ⌥ Option to move or click when Click-through is on")
        self.doneButton = PillAccentButton(title: "Done")

        super.init(frame: NSRect(x: 0, y: 0, width: Theme.cardWidth, height: Self.preferredHeight))
        self.identifier = NSUserInterfaceItemIdentifier("interactive.customize")
        setupUI()
        syncFromConfig()
    }

    required init?(coder: NSCoder) { nil }

    func load(config: MacHUDConfig) {
        self.config = config
        collapsedListView.reload(order: config.collapsedOrder, enabled: config.collapsedEnabled)
        expandedListView.reload(order: config.expandedOrder, enabled: config.expandedEnabled)
        syncFromConfig()
    }

    private func setupUI() {
        let pad = Theme.padX
        let contentW = Theme.cardWidth - pad * 2
        var y: CGFloat = 10

        // Collapsed Mode
        let colHeader = makeSectionHeader("COLLAPSED MODE", frame: NSRect(x: pad, y: y, width: contentW, height: 18))
        addSubview(colHeader)
        y += 22

        let listH = CGFloat(HUDMetricID.allCases.count) * Self.rowHeight
        collapsedListView.frame = NSRect(x: 0, y: y, width: Theme.cardWidth, height: listH)
        collapsedListView.onChanged = { [weak self] order, enabled in
            guard let self else { return }
            self.config.collapsedOrder = order
            self.config.collapsedEnabled = enabled
            self.onConfigChanged?(self.config)
        }
        addSubview(collapsedListView)
        y += listH + 6

        addSubview(makeDivider(y: y))
        y += 10

        // Expanded Mode
        let expHeader = makeSectionHeader("EXPANDED MODE", frame: NSRect(x: pad, y: y, width: contentW, height: 18))
        addSubview(expHeader)
        y += 22

        expandedListView.frame = NSRect(x: 0, y: y, width: Theme.cardWidth, height: listH)
        expandedListView.onChanged = { [weak self] order, enabled in
            guard let self else { return }
            self.config.expandedOrder = order
            self.config.expandedEnabled = enabled
            self.onConfigChanged?(self.config)
        }
        addSubview(expandedListView)
        y += listH + 6

        addSubview(makeDivider(y: y))
        y += 12

        // Controls Row 1: Mode + Click-through
        let modeLbl = makeControlLabel("Mode", frame: NSRect(x: pad, y: y + 3, width: 40, height: 18))
        addSubview(modeLbl)

        modeControl.segmentStyle = .rounded
        modeControl.controlSize = .small
        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        modeControl.frame = NSRect(x: pad + 42, y: y, width: 126, height: 22)
        addSubview(modeControl)

        let ctLbl = makeControlLabel("Click-through", frame: NSRect(x: Theme.cardWidth - pad - 122, y: y + 3, width: 82, height: 18))
        ctLbl.alignment = .right
        addSubview(ctLbl)

        clickThroughSwitch.controlSize = .mini
        clickThroughSwitch.target = self
        clickThroughSwitch.action = #selector(clickThroughChanged)
        clickThroughSwitch.frame = NSRect(x: Theme.cardWidth - pad - 34, y: y + 2, width: 34, height: 18)
        addSubview(clickThroughSwitch)
        y += 30

        // Controls Row 2: Interval + Opacity
        let intLbl = makeControlLabel("Refresh", frame: NSRect(x: pad, y: y + 3, width: 48, height: 18))
        addSubview(intLbl)

        intervalControl.segmentStyle = .rounded
        intervalControl.controlSize = .small
        intervalControl.target = self
        intervalControl.action = #selector(intervalChanged)
        intervalControl.frame = NSRect(x: pad + 50, y: y, width: 102, height: 22)
        addSubview(intervalControl)

        let opLbl = makeControlLabel("Glass", frame: NSRect(x: pad + 162, y: y + 3, width: 36, height: 18))
        opLbl.alignment = .right
        addSubview(opLbl)

        opacitySlider.controlSize = .mini
        opacitySlider.isContinuous = true
        opacitySlider.target = self
        opacitySlider.action = #selector(opacityChanged)
        opacitySlider.frame = NSRect(x: pad + 204, y: y + 4, width: 76, height: 15)
        addSubview(opacitySlider)

        opacityLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        opacityLabel.textColor = Theme.textSecondary
        opacityLabel.alignment = .right
        opacityLabel.frame = NSRect(x: Theme.cardWidth - pad - 34, y: y + 3, width: 34, height: 16)
        addSubview(opacityLabel)
        y += 26

        // Hint line
        clickHintLabel.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        clickHintLabel.textColor = Theme.textMuted
        clickHintLabel.alignment = .center
        clickHintLabel.frame = NSRect(x: pad, y: y, width: contentW, height: 14)
        addSubview(clickHintLabel)
        y += 20

        // Done Button
        doneButton.frame = NSRect(x: pad, y: y, width: contentW, height: 32)
        doneButton.onClick = { [weak self] in self?.onDone?() }
        addSubview(doneButton)
    }

    private func syncFromConfig() {
        modeControl.selectedSegment = config.windowMode == .floating ? 0 : 1
        clickThroughSwitch.state = config.clickThrough ? .on : .off
        switch config.intervalSeconds {
        case 1: intervalControl.selectedSegment = 0
        case 5: intervalControl.selectedSegment = 2
        default: intervalControl.selectedSegment = 1
        }
        opacitySlider.doubleValue = config.opacity
        opacityLabel.stringValue = "\(Int((config.opacity * 100).rounded()))%"
        clickHintLabel.alphaValue = config.clickThrough ? 1.0 : 0.45
    }

    @objc private func modeChanged() {
        config.windowMode = modeControl.selectedSegment == 0 ? .floating : .desktop
        onConfigChanged?(config)
    }

    @objc private func clickThroughChanged() {
        config.clickThrough = (clickThroughSwitch.state == .on)
        clickHintLabel.alphaValue = config.clickThrough ? 1.0 : 0.45
        onConfigChanged?(config)
    }

    @objc private func intervalChanged() {
        let map = [1, 2, 5]
        let idx = min(max(intervalControl.selectedSegment, 0), 2)
        config.intervalSeconds = map[idx]
        onConfigChanged?(config)
    }

    @objc private func opacityChanged() {
        config.opacity = opacitySlider.doubleValue
        opacityLabel.stringValue = "\(Int((config.opacity * 100).rounded()))%"
        onConfigChanged?(config)
    }

    private func makeSectionHeader(_ title: String, frame: NSRect) -> NSTextField {
        let tf = NSTextField(labelWithString: title)
        tf.font = Theme.sectionFont
        tf.textColor = Theme.textMuted
        tf.frame = frame
        return tf
    }

    private func makeControlLabel(_ title: String, frame: NSRect) -> NSTextField {
        let tf = NSTextField(labelWithString: title)
        tf.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        tf.textColor = Theme.textSecondary
        tf.frame = frame
        return tf
    }

    private func makeDivider(y: CGFloat) -> NSView {
        let v = NSView(frame: NSRect(x: Theme.padX, y: y, width: Theme.cardWidth - Theme.padX * 2, height: 1))
        v.wantsLayer = true
        v.layer?.backgroundColor = Theme.divider.cgColor
        return v
    }
}

/// Custom lightweight view supporting checkbox toggle AND drag-to-reorder via `≡` handles.
final class ReorderableMetricListView: NSView {
    var onChanged: (([HUDMetricID], Set<HUDMetricID>) -> Void)?

    private var order: [HUDMetricID]
    private var enabled: Set<HUDMetricID>

    private var draggingIndex: Int?
    private var insertIndex: Int?
    private var dragY: CGFloat = 0

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(order: [HUDMetricID], enabled: Set<HUDMetricID>) {
        self.order = order
        self.enabled = enabled
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier("interactive.reorderList")
    }

    required init?(coder: NSCoder) { nil }

    func reload(order: [HUDMetricID], enabled: Set<HUDMetricID>) {
        self.order = order
        self.enabled = enabled
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rowH = CustomizeView.rowHeight
        let pad = Theme.padX

        for (idx, metric) in order.enumerated() {
            let y = CGFloat(idx) * rowH
            let isDragged = (draggingIndex == idx)
            let isOn = enabled.contains(metric)

            if isDragged {
                Theme.accentBlueDim.setFill()
                NSBezierPath(roundedRect: NSRect(x: pad - 4, y: y + 1, width: bounds.width - (pad - 4) * 2, height: rowH - 2), xRadius: 5, yRadius: 5).fill()
            }

            // Rounded checkbox (14x14)
            let cbRect = NSRect(x: pad, y: y + (rowH - 14) / 2.0, width: 14, height: 14)
            let cbPath = NSBezierPath(roundedRect: cbRect, xRadius: 3.5, yRadius: 3.5)
            if isOn {
                Theme.accentBlue.setFill()
                cbPath.fill()
                // Crisp checkmark
                let check = NSBezierPath()
                check.move(to: NSPoint(x: cbRect.minX + 3.2, y: cbRect.minY + 7.2))
                check.line(to: NSPoint(x: cbRect.minX + 6.0, y: cbRect.minY + 10.0))
                check.line(to: NSPoint(x: cbRect.minX + 10.8, y: cbRect.minY + 4.3))
                check.lineWidth = 1.7
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                NSColor(calibratedWhite: 0.08, alpha: 0.95).setStroke()
                check.stroke()
            } else {
                NSColor(white: 1.0, alpha: 0.06).setFill()
                cbPath.fill()
                NSColor(white: 1.0, alpha: 0.28).setStroke()
                cbPath.lineWidth = 1.0
                cbPath.stroke()
            }

            // Label
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: isOn ? .medium : .regular),
                .foregroundColor: isOn ? Theme.textPrimary : Theme.textMuted
            ]
            let label = metric.displayName as NSString
            label.draw(at: NSPoint(x: pad + 22, y: y + 3.5), withAttributes: attrs)

            // Drag handle (3 subtle horizontal lines on right)
            let hx = bounds.width - pad - 14
            let hy = y + rowH / 2.0
            NSColor(white: 1.0, alpha: isDragged ? 0.75 : 0.28).setStroke()
            for offset: CGFloat in [-3.5, 0, 3.5] {
                let line = NSBezierPath()
                line.move(to: NSPoint(x: hx, y: hy + offset))
                line.line(to: NSPoint(x: hx + 13, y: hy + offset))
                line.lineWidth = 1.15
                line.lineCapStyle = .round
                line.stroke()
            }
        }

        // Insertion indicator line while dragging
        if let ins = insertIndex, draggingIndex != nil {
            let lineY = CGFloat(ins) * rowH
            Theme.accentBlue.setFill()
            NSBezierPath(roundedRect: NSRect(x: pad, y: lineY - 1, width: bounds.width - pad * 2, height: 2), xRadius: 1, yRadius: 1).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / CustomizeView.rowHeight)
        guard idx >= 0 && idx < order.count else { return }

        // Clicking right 40pt drag handle starts reorder; clicking anywhere else toggles checkbox
        if pt.x >= bounds.width - Theme.padX - 36 {
            draggingIndex = idx
            insertIndex = idx
            dragY = pt.y
            needsDisplay = true
        } else {
            let m = order[idx]
            if enabled.contains(m) {
                // Keep at least 1 metric enabled
                if enabled.count > 1 { enabled.remove(m) }
            } else {
                enabled.insert(m)
            }
            needsDisplay = true
            onChanged?(order, enabled)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard draggingIndex != nil else { return }
        let pt = convert(event.locationInWindow, from: nil)
        dragY = pt.y
        let raw = Int((pt.y / CustomizeView.rowHeight).rounded())
        insertIndex = min(max(raw, 0), order.count)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let src = draggingIndex, let dst = insertIndex else { return }
        draggingIndex = nil
        insertIndex = nil

        if dst != src && dst != src + 1 {
            let item = order.remove(at: src)
            let target = dst > src ? dst - 1 : dst
            order.insert(item, at: min(max(target, 0), order.count))
            onChanged?(order, enabled)
        }
        needsDisplay = true
    }
}

/// Clean rounded accent button for "Done" in Customize view.
final class PillAccentButton: NSView {
    var onClick: (() -> Void)?
    private let title: String
    private var isHovered = false
    private var isPressed = false

    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier("interactive.doneButton")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9)
        let alpha: CGFloat = isPressed ? 0.78 : (isHovered ? 1.0 : 0.92)
        Theme.accentBlue.withAlphaComponent(alpha).setFill()
        path.fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor(calibratedWhite: 0.06, alpha: 0.95)
        ]
        let str = title as NSString
        let sz = str.size(withAttributes: attrs)
        str.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2), withAttributes: attrs)
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent)  { isHovered = false; isPressed = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent)    { isPressed = true; needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        needsDisplay = true
        if inside { onClick?() }
    }
}
