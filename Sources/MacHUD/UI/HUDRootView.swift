import AppKit
import QuartzCore

/// Main frosted glass container view hosting the header, live CALayer metric rows,
/// expand/collapse pill chevron, and the inline Customize drawer.
final class HUDRootView: NSVisualEffectView {
    var onToggleExpanded: (() -> Void)?
    var onConfigChanged: ((MacHUDConfig) -> Void)?
    var onPreferredSizeChanged: ((NSSize) -> Void)?
    var onCustomizingChanged: ((Bool) -> Void)?

    private let hardware: HardwareSummary
    private var config: MacHUDConfig
    private var isCustomizing = false
    private var lastSample: TelemetrySample?

    private let tintLayer = CALayer()
    private let borderLayer = CALayer()
    private let headerDivider = CALayer()

    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let gearButton = FrostedIconButton(symbolName: "gearshape")
    private let chevronButton = FrostedChevronButton()

    private let metricsContainer = FlippedView()
    private var metricRows: [HUDMetricID: MetricRowView] = [:]
    private var kvRows: [HUDMetricID: KeyValueRowView] = [:]
    private var groupDivider: NSView?
    private var customizeView: CustomizeView?

    override var isFlipped: Bool { true }

    init(hardware: HardwareSummary, config: MacHUDConfig) {
        self.hardware = hardware
        self.config = config
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.cardWidth, height: 260))
        setupVisualEffect()
        setupHeader()
        setupFooter()
        rebuildMetricRows()
    }

    required init?(coder: NSCoder) { nil }

    private func setupVisualEffect() {
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = Theme.cornerRadius
        layer?.masksToBounds = true

        // Obsidian glass tint layer modulated by config.opacity
        tintLayer.cornerRadius = Theme.cornerRadius
        layer?.addSublayer(tintLayer)

        borderLayer.cornerRadius = Theme.cornerRadius
        borderLayer.borderWidth = 1.0
        borderLayer.borderColor = Theme.border.cgColor
        borderLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(borderLayer)

        applyOpacity(config.opacity)
    }

    private func setupHeader() {
        let titleAttr = NSMutableAttributedString(
            string: "MacHUD",
            attributes: [.font: Theme.titleFont, .foregroundColor: Theme.textPrimary]
        )
        titleAttr.append(NSAttributedString(
            string: " · ",
            attributes: [.font: Theme.chipFont, .foregroundColor: Theme.textMuted]
        ))
        titleAttr.append(NSAttributedString(
            string: hardware.chipName,
            attributes: [.font: Theme.chipFont, .foregroundColor: Theme.textPrimary]
        ))
        titleLabel.attributedStringValue = titleAttr
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        subtitleLabel.stringValue = hardware.topologyLine
        subtitleLabel.font = Theme.subtitleFont
        subtitleLabel.textColor = Theme.textMuted
        addSubview(subtitleLabel)

        gearButton.onClick = { [weak self] in self?.toggleCustomize() }
        addSubview(gearButton)

        headerDivider.backgroundColor = Theme.divider.cgColor
        layer?.addSublayer(headerDivider)

        addSubview(metricsContainer)
    }

    private func setupFooter() {
        chevronButton.onClick = { [weak self] in self?.onToggleExpanded?() }
        addSubview(chevronButton)
    }

    func applyOpacity(_ opacity: Double) {
        let alpha = CGFloat(min(max(opacity, 0.55), 0.98)) * 0.72
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.backgroundColor = NSColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: alpha).cgColor
        CATransaction.commit()
    }

    func setOptionHighlight(_ active: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.borderColor = (active ? Theme.borderActive : Theme.border).cgColor
        borderLayer.borderWidth = active ? 1.5 : 1.0
        CATransaction.commit()
    }

    func updateConfig(_ newConfig: MacHUDConfig) {
        self.config = newConfig
        applyOpacity(newConfig.opacity)
        chevronButton.isExpanded = newConfig.isExpanded
        if !isCustomizing {
            rebuildMetricRows()
            if let lastSample { render(sample: lastSample) }
        }
        onPreferredSizeChanged?(preferredSize())
    }

    func toggleCustomize() {
        isCustomizing.toggle()
        gearButton.isActive = isCustomizing

        if isCustomizing {
            metricsContainer.isHidden = true
            chevronButton.isHidden = true
            if customizeView == nil {
                let cv = CustomizeView(config: config)
                cv.onConfigChanged = { [weak self] updated in
                    guard let self else { return }
                    self.config = updated
                    self.applyOpacity(updated.opacity)
                    self.onConfigChanged?(updated)
                }
                cv.onDone = { [weak self] in
                    self?.toggleCustomize()
                }
                addSubview(cv)
                customizeView = cv
            } else {
                customizeView?.load(config: config)
                customizeView?.isHidden = false
            }
        } else {
            customizeView?.isHidden = true
            metricsContainer.isHidden = false
            chevronButton.isHidden = false
            rebuildMetricRows()
            if let lastSample { render(sample: lastSample) }
        }

        layout()
        onCustomizingChanged?(isCustomizing)
        onPreferredSizeChanged?(preferredSize())
    }

    func preferredSize() -> NSSize {
        if isCustomizing {
            return NSSize(width: Theme.cardWidth, height: Theme.headerHeight + CustomizeView.preferredHeight)
        }
        return NSSize(width: Theme.cardWidth, height: Theme.headerHeight + metricsHeight() + Theme.footerHeight)
    }

    private func metricsHeight() -> CGFloat {
        let metrics = config.activeMetrics
        var h: CGFloat = 10 // top padding
        var sawBar = false
        var addedDivider = false
        for m in metrics {
            if m.isPrimaryBarRow {
                sawBar = true
                h += Theme.barRowHeight
            } else {
                if sawBar && !addedDivider {
                    h += Theme.dividerHeight
                    addedDivider = true
                }
                h += Theme.kvRowHeight
            }
        }
        h += 6 // bottom padding before footer
        return h
    }

    private func rebuildMetricRows() {
        metricsContainer.subviews.forEach { $0.removeFromSuperview() }
        metricRows.removeAll()
        kvRows.removeAll()
        groupDivider = nil

        let metrics = config.activeMetrics
        var y: CGFloat = 10
        var sawBar = false
        var addedDivider = false

        for m in metrics {
            if m.isPrimaryBarRow {
                sawBar = true
                let row = MetricRowView(metricID: m)
                row.frame = NSRect(x: 0, y: y, width: Theme.cardWidth, height: Theme.barRowHeight)
                metricsContainer.addSubview(row)
                metricRows[m] = row
                y += Theme.barRowHeight
            } else {
                if sawBar && !addedDivider {
                    let div = NSView(frame: NSRect(x: Theme.padX, y: y + 6, width: Theme.cardWidth - Theme.padX * 2, height: 1))
                    div.wantsLayer = true
                    div.layer?.backgroundColor = Theme.divider.cgColor
                    metricsContainer.addSubview(div)
                    groupDivider = div
                    y += Theme.dividerHeight
                    addedDivider = true
                }
                let row = KeyValueRowView(metricID: m)
                row.frame = NSRect(x: 0, y: y, width: Theme.cardWidth, height: Theme.kvRowHeight)
                metricsContainer.addSubview(row)
                kvRows[m] = row
                y += Theme.kvRowHeight
            }
        }
        chevronButton.isExpanded = config.isExpanded
        layout()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        tintLayer.frame = bounds
        borderLayer.frame = bounds
        headerDivider.frame = CGRect(x: Theme.padX, y: Theme.headerHeight - 1, width: bounds.width - Theme.padX * 2, height: 1)

        titleLabel.frame = NSRect(x: Theme.padX, y: 12, width: bounds.width - Theme.padX * 2 - 36, height: 19)
        subtitleLabel.frame = NSRect(x: Theme.padX, y: 33, width: bounds.width - Theme.padX * 2 - 36, height: 15)
        gearButton.frame = NSRect(x: bounds.width - Theme.padX - 28, y: 14, width: 28, height: 28)

        if isCustomizing, let cv = customizeView {
            cv.frame = NSRect(x: 0, y: Theme.headerHeight, width: bounds.width, height: CustomizeView.preferredHeight)
        } else {
            let mh = metricsHeight()
            metricsContainer.frame = NSRect(x: 0, y: Theme.headerHeight, width: bounds.width, height: mh)
            let pillW: CGFloat = 38
            let pillH: CGFloat = 18
            chevronButton.frame = NSRect(
                x: floor((bounds.width - pillW) / 2.0),
                y: Theme.headerHeight + mh + floor((Theme.footerHeight - pillH) / 2.0) - 2,
                width: pillW,
                height: pillH
            )
        }

        CATransaction.commit()
    }

    func render(sample: TelemetrySample) {
        lastSample = sample
        guard !isCustomizing else { return }

        let s = sample.raw

        if let cpuRow = metricRows[.cpu] {
            let pct = Int(s.cpu_total.rounded())
            cpuRow.update(fraction: CGFloat(s.cpu_total) / 100.0, valueText: "\(pct)%", history: sample.cpuHistory)
        }

        if let gpuRow = metricRows[.gpu] {
            let pct = Int(s.gpu_util.rounded())
            gpuRow.update(fraction: CGFloat(s.gpu_util) / 100.0, valueText: "\(pct)%", history: sample.gpuHistory)
        }

        if let memRow = metricRows[.memory] {
            let usedGB = Double(s.mem_used) / 1_073_741_824.0
            let totalGB = max(1.0, Double(s.mem_total) / 1_073_741_824.0)
            let frac = CGFloat(usedGB / totalGB)
            let totalStr = totalGB.truncatingRemainder(dividingBy: 1.0) < 0.05
                ? String(format: "%.0f", totalGB)
                : String(format: "%.1f", totalGB)
            let txt = String(format: "%.1f / %@ GB", usedGB, totalStr)
            memRow.update(fraction: frac, valueText: txt)
        }

        if let tempRow = kvRows[.temperatures] {
            let hasCpu = !s.cpu_temp_c.isNaN
            let hasGpu = !s.gpu_temp_c.isNaN
            if hasCpu || hasGpu {
                let cpuInt = hasCpu ? Int(s.cpu_temp_c.rounded()) : -1
                let gpuInt = hasGpu ? Int(s.gpu_temp_c.rounded()) : -1
                let key = "t:\(cpuInt):\(gpuInt)"
                let attr = NSMutableAttributedString()
                if hasCpu {
                    attr.append(NSAttributedString(string: "CPU ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                    attr.append(NSAttributedString(string: "\(cpuInt)°C", attributes: [.font: Theme.valueFont, .foregroundColor: Theme.tempColor(s.cpu_temp_c)]))
                }
                if hasCpu && hasGpu {
                    attr.append(NSAttributedString(string: "   ", attributes: [.font: Theme.smallValueFont]))
                }
                if hasGpu {
                    attr.append(NSAttributedString(string: "GPU ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                    attr.append(NSAttributedString(string: "\(gpuInt)°C", attributes: [.font: Theme.valueFont, .foregroundColor: Theme.tempColor(s.gpu_temp_c)]))
                }
                tempRow.update(cacheKey: key, attributedValue: attr)
            } else {
                tempRow.update(plainText: "N/A", color: Theme.textMuted)
            }
        }

        if let fanRow = kvRows[.fans] {
            if s.fan_count <= 0 {
                fanRow.update(plainText: "Fanless", color: Theme.textMuted)
            } else if s.fan_count == 1 {
                let rpm = Int(s.fan_rpm.0.rounded())
                fanRow.update(plainText: "\(rpm) RPM", color: Theme.coolCyan)
            } else {
                let r0 = Int(s.fan_rpm.0.rounded())
                let r1 = Int(s.fan_rpm.1.rounded())
                fanRow.update(plainText: "\(r0) · \(r1) RPM", color: Theme.coolCyan)
            }
        }

        if let netRow = kvRows[.network] {
            let down = formatRate(s.net_in_bps)
            let up = formatRate(s.net_out_bps)
            netRow.update(plainText: "↓ \(down)   ↑ \(up)", color: Theme.netMint)
        }

        if let swapRow = kvRows[.swap] {
            let usedGB = Double(s.swap_used) / 1_073_741_824.0
            let totalGB = Double(s.swap_total) / 1_073_741_824.0
            let txt = totalGB < 0.01 ? "0.0 GB" : String(format: "%.2f / %.1f GB", usedGB, totalGB)
            swapRow.update(plainText: txt, color: usedGB > 2.0 ? Theme.warmAmber : Theme.textPrimary)
        }

        if let pwrRow = kvRows[.power] {
            let hasSys = !s.system_power_w.isNaN
            let hasComp = !s.compute_power_w.isNaN
            if hasSys && hasComp {
                let sysStr = String(format: "%.1fW", s.system_power_w)
                let compStr = String(format: "%.1fW", s.compute_power_w)
                let key = "p:\(sysStr):\(compStr)"
                let attr = NSMutableAttributedString()
                attr.append(NSAttributedString(string: "Sys ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                attr.append(NSAttributedString(string: sysStr, attributes: [.font: Theme.valueFont, .foregroundColor: Theme.textPrimary]))
                attr.append(NSAttributedString(string: "  SoC ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                attr.append(NSAttributedString(string: compStr, attributes: [.font: Theme.valueFont, .foregroundColor: Theme.gpuColor]))
                pwrRow.update(cacheKey: key, attributedValue: attr)
            } else if hasSys {
                pwrRow.update(plainText: String(format: "%.1f W", s.system_power_w), color: Theme.textPrimary)
            } else {
                pwrRow.update(plainText: "N/A", color: Theme.textMuted)
            }
        }

        if let thermalRow = kvRows[.thermalState] {
            let name: String
            switch sample.thermalState {
            case .nominal:  name = "Nominal"
            case .fair:     name = "Fair"
            case .serious:  name = "Serious"
            case .critical: name = "Critical"
            @unknown default: name = "Unknown"
            }
            thermalRow.update(plainText: name, color: Theme.thermalStateColor(sample.thermalState))
        }

        if let clusterRow = kvRows[.cpuClusters] {
            let e = Int(s.cpu_e_cluster.rounded())
            let p = Int(s.cpu_p_cluster.rounded())
            if hardware.sCores > 0 {
                let sc = Int(s.cpu_s_cluster.rounded())
                let key = "c:\(sc):\(p):\(e)"
                let attr = NSMutableAttributedString()
                attr.append(NSAttributedString(string: "S ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                attr.append(NSAttributedString(string: "\(sc)%", attributes: [.font: Theme.valueFont, .foregroundColor: Theme.gpuColor]))
                attr.append(NSAttributedString(string: "  P ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                attr.append(NSAttributedString(string: "\(p)%", attributes: [.font: Theme.valueFont, .foregroundColor: Theme.coolCyan]))
                attr.append(NSAttributedString(string: "  E ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                attr.append(NSAttributedString(string: "\(e)%", attributes: [.font: Theme.valueFont, .foregroundColor: Theme.cpuColor]))
                clusterRow.update(cacheKey: key, attributedValue: attr)
            } else {
                let key = "c:\(p):\(e)"
                let attr = NSMutableAttributedString()
                attr.append(NSAttributedString(string: "P ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                attr.append(NSAttributedString(string: "\(p)%", attributes: [.font: Theme.valueFont, .foregroundColor: Theme.coolCyan]))
                attr.append(NSAttributedString(string: "  E ", attributes: [.font: Theme.smallValueFont, .foregroundColor: Theme.textMuted]))
                attr.append(NSAttributedString(string: "\(e)%", attributes: [.font: Theme.valueFont, .foregroundColor: Theme.cpuColor]))
                clusterRow.update(cacheKey: key, attributedValue: attr)
            }
        }
    }

    private func formatRate(_ bps: Double) -> String {
        if bps < 1024 {
            return String(format: "%.0f B/s", max(0, bps))
        } else if bps < 1024 * 1024 {
            return String(format: "%.1f KB/s", bps / 1024.0)
        } else if bps < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB/s", bps / (1024.0 * 1024.0))
        } else {
            return String(format: "%.2f GB/s", bps / (1024.0 * 1024.0 * 1024.0))
        }
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Frosted rounded-square icon button (used for Settings gear in Header).
final class FrostedIconButton: NSView {
    var onClick: (() -> Void)?
    var isActive: Bool = false { didSet { needsDisplay = true } }

    private let symbolName: String
    private var isHovered = false
    private var isPressed = false

    init(symbolName: String) {
        self.symbolName = symbolName
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier("interactive.gearButton")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        if isActive {
            Theme.accentBlue.withAlphaComponent(isPressed ? 0.72 : 0.88).setFill()
            path.fill()
        } else {
            let fill = isPressed ? Theme.buttonHover : (isHovered ? Theme.buttonHover : Theme.buttonFill)
            fill.setFill()
            path.fill()
            NSColor(white: 1.0, alpha: isPressed ? 0.24 : 0.14).setStroke()
            path.lineWidth = 0.8
            path.stroke()
        }

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Customize") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            let styled = img.withSymbolConfiguration(cfg) ?? img
            let tint = isActive ? NSColor(calibratedWhite: 0.06, alpha: 0.95) : Theme.textSecondary
            let tinted = styled.tinted(with: tint)
            let sz = NSSize(width: 15, height: 15)
            tinted.draw(in: NSRect(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2, width: sz.width, height: sz.height))
        }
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

/// Frosted pill chevron button at the bottom of the HUD card.
final class FrostedChevronButton: NSView {
    var onClick: (() -> Void)?
    var isExpanded: Bool = false { didSet { needsDisplay = true } }
    private var isHovered = false
    private var isPressed = false

    init() {
        super.init(frame: .zero)
        self.identifier = NSUserInterfaceItemIdentifier("interactive.chevronButton")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
        (isPressed || isHovered ? Theme.buttonHover : Theme.buttonFill).setFill()
        path.fill()
        NSColor(white: 1.0, alpha: isPressed ? 0.25 : 0.15).setStroke()
        path.lineWidth = 0.8
        path.stroke()

        // Crisp chevron path
        let cx = bounds.midX
        let cy = bounds.midY
        let chev = NSBezierPath()
        if isExpanded {
            chev.move(to: NSPoint(x: cx - 4.2, y: cy - 1.8))
            chev.line(to: NSPoint(x: cx, y: cy + 2.2))
            chev.line(to: NSPoint(x: cx + 4.2, y: cy - 1.8))
        } else {
            chev.move(to: NSPoint(x: cx - 4.2, y: cy + 1.8))
            chev.line(to: NSPoint(x: cx, y: cy - 2.2))
            chev.line(to: NSPoint(x: cx + 4.2, y: cy + 1.8))
        }
        chev.lineWidth = 1.6
        chev.lineCapStyle = .round
        chev.lineJoinStyle = .round
        Theme.textPrimary.withAlphaComponent(0.88).setStroke()
        chev.stroke()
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

private extension NSImage {
    func tinted(with color: NSColor) -> NSImage {
        let copy = self.copy() as! NSImage
        copy.lockFocus()
        color.set()
        NSRect(origin: .zero, size: copy.size).fill(using: .sourceAtop)
        copy.unlockFocus()
        copy.isTemplate = false
        return copy
    }
}
