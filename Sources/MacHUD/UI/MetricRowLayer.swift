import AppKit
import QuartzCore

/// Pure CALayer metric row for CPU, GPU, and Memory (label + capsule bar + optional sparkline + tabular value).
final class MetricRowView: NSView {
    let metricID: HUDMetricID

    private let labelLayer = CATextLayer()
    private let trackLayer = CALayer()
    private let fillLayer = CALayer()
    private let sparkFillLayer = CAShapeLayer()
    private let sparkLineLayer = CAShapeLayer()
    private let valueLayer = CATextLayer()

    private let accentColor: NSColor
    private let trackColor: NSColor
    private let hasSparkline: Bool

    private var lastValueString: String = ""
    private var lastFraction: CGFloat = -1
    private var sparkRect: CGRect = .zero

    override var isFlipped: Bool { true }

    init(metricID: HUDMetricID) {
        self.metricID = metricID
        self.hasSparkline = metricID.hasSparkline
        switch metricID {
        case .cpu:
            self.accentColor = Theme.cpuColor
            self.trackColor = Theme.cpuTrack
        case .gpu:
            self.accentColor = Theme.gpuColor
            self.trackColor = Theme.gpuTrack
        default:
            self.accentColor = Theme.memColor
            self.trackColor = Theme.memTrack
        }
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.cardWidth, height: Theme.barRowHeight))
        wantsLayer = true
        setupLayers()
    }

    required init?(coder: NSCoder) { nil }

    private func setupLayers() {
        guard let root = layer else { return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0

        labelLayer.contentsScale = scale
        labelLayer.font = Theme.labelFont
        labelLayer.fontSize = Theme.labelFont.pointSize
        labelLayer.foregroundColor = Theme.textPrimary.cgColor
        labelLayer.string = metricID.displayName
        labelLayer.alignmentMode = .left
        labelLayer.truncationMode = .end
        root.addSublayer(labelLayer)

        trackLayer.backgroundColor = trackColor.cgColor
        trackLayer.cornerRadius = 4.0
        root.addSublayer(trackLayer)

        fillLayer.backgroundColor = accentColor.cgColor
        fillLayer.cornerRadius = 4.0
        trackLayer.addSublayer(fillLayer)

        if hasSparkline {
            sparkFillLayer.fillColor = accentColor.withAlphaComponent(0.16).cgColor
            sparkFillLayer.strokeColor = nil
            root.addSublayer(sparkFillLayer)

            sparkLineLayer.fillColor = nil
            sparkLineLayer.strokeColor = accentColor.cgColor
            sparkLineLayer.lineWidth = 1.4
            sparkLineLayer.lineCap = .round
            sparkLineLayer.lineJoin = .round
            root.addSublayer(sparkLineLayer)
        }

        valueLayer.contentsScale = scale
        valueLayer.font = Theme.valueFont
        valueLayer.fontSize = Theme.valueFont.pointSize
        valueLayer.foregroundColor = Theme.textPrimary.cgColor
        valueLayer.alignmentMode = .right
        valueLayer.string = "--"
        root.addSublayer(valueLayer)

        layoutSublayers(width: Theme.cardWidth)
    }

    override func layout() {
        super.layout()
        layoutSublayers(width: bounds.width)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        labelLayer.contentsScale = scale
        valueLayer.contentsScale = scale
    }

    private func layoutSublayers(width: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let h = bounds.height > 0 ? bounds.height : Theme.barRowHeight
        let pad = Theme.padX
        let labelW: CGFloat = 62
        let barX = pad + labelW + 6
        let barH: CGFloat = 8
        let barY = floor((h - barH) / 2.0)

        labelLayer.frame = CGRect(x: pad, y: floor((h - 17) / 2.0), width: labelW, height: 18)

        if hasSparkline {
            let valW: CGFloat = 46
            let sparkW: CGFloat = 66
            let sparkGap: CGFloat = 12
            let valX = width - pad - valW
            let sparkX = valX - 6 - sparkW
            let barW = max(60, sparkX - sparkGap - barX)

            trackLayer.frame = CGRect(x: barX, y: barY, width: barW, height: barH)
            sparkRect = CGRect(x: sparkX, y: floor((h - 16) / 2.0), width: sparkW, height: 16)
            sparkFillLayer.frame = sparkRect
            sparkLineLayer.frame = sparkRect
            valueLayer.frame = CGRect(x: valX, y: floor((h - 17) / 2.0), width: valW, height: 18)
        } else {
            let valW: CGFloat = 96
            let valX = width - pad - valW
            let barW = max(70, valX - 12 - barX)

            trackLayer.frame = CGRect(x: barX, y: barY, width: barW, height: barH)
            valueLayer.frame = CGRect(x: valX, y: floor((h - 17) / 2.0), width: valW, height: 18)
        }

        if lastFraction >= 0 {
            updateFillFrame(fraction: lastFraction)
        }
        CATransaction.commit()
    }

    private func updateFillFrame(fraction: CGFloat) {
        let maxW = trackLayer.bounds.width
        let clamped = min(max(fraction, 0), 1)
        let w: CGFloat = clamped <= 0.002 ? 0 : max(8.0, (maxW * clamped).rounded())
        fillLayer.isHidden = (w <= 0)
        fillLayer.frame = CGRect(x: 0, y: 0, width: min(w, maxW), height: trackLayer.bounds.height)
    }

    func update(fraction: CGFloat, valueText: String, history: [Float]? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let clamped = min(max(fraction, 0), 1)
        if abs(clamped - lastFraction) > 0.004 || lastFraction < 0 {
            lastFraction = clamped
            updateFillFrame(fraction: clamped)
        }

        if valueText != lastValueString {
            lastValueString = valueText
            valueLayer.string = valueText
        }

        if hasSparkline, let history, !history.isEmpty, sparkRect.width > 4 {
            updateSparkline(history: history)
        }

        CATransaction.commit()
    }

    private func updateSparkline(history: [Float]) {
        let w = sparkRect.width
        let h = sparkRect.height
        let maxPoints = 40
        var slice = history.count > maxPoints ? Array(history.suffix(maxPoints)) : history
        if slice.count == 1 {
            slice = [slice[0], slice[0]]
        }
        let n = slice.count
        guard n >= 2 else { return }

        // Dynamic headroom so low idle loads (3–15%) still show legible gentle ripples
        let peakVal = slice.max() ?? 0
        let scaleMax = CGFloat(max(25.0, min(100.0, Double(peakVal) * 1.35)))

        let linePath = CGMutablePath()
        let fillPath = CGMutablePath()

        let stepX = w / CGFloat(max(n - 1, 1))
        for i in 0..<n {
            let x = CGFloat(i) * stepX
            let norm = min(max(CGFloat(slice[i]) / scaleMax, 0), 1)
            let y = h - 1.5 - norm * (h - 3.0)
            if i == 0 {
                linePath.move(to: CGPoint(x: x, y: y))
                fillPath.move(to: CGPoint(x: x, y: h))
                fillPath.addLine(to: CGPoint(x: x, y: y))
            } else {
                linePath.addLine(to: CGPoint(x: x, y: y))
                fillPath.addLine(to: CGPoint(x: x, y: y))
            }
        }
        fillPath.addLine(to: CGPoint(x: CGFloat(n - 1) * stepX, y: h))
        fillPath.closeSubpath()

        sparkLineLayer.path = linePath
        sparkFillLayer.path = fillPath
    }
}
