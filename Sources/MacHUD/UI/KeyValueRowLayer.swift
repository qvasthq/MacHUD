import AppKit
import QuartzCore

/// Pure CALayer compact key-value row for Temperatures, Fans, Network, Swap, Power, Thermal State, CPU Clusters.
final class KeyValueRowView: NSView {
    let metricID: HUDMetricID

    private let labelLayer = CATextLayer()
    private let valueLayer = CATextLayer()
    private var lastCacheKey: String = ""

    override var isFlipped: Bool { true }

    init(metricID: HUDMetricID) {
        self.metricID = metricID
        super.init(frame: NSRect(x: 0, y: 0, width: Theme.cardWidth, height: Theme.kvRowHeight))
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
        labelLayer.foregroundColor = Theme.textSecondary.cgColor
        labelLayer.string = metricID.displayName
        labelLayer.alignmentMode = .left
        labelLayer.truncationMode = .end
        root.addSublayer(labelLayer)

        valueLayer.contentsScale = scale
        valueLayer.font = Theme.smallValueFont
        valueLayer.fontSize = Theme.smallValueFont.pointSize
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

        let h = bounds.height > 0 ? bounds.height : Theme.kvRowHeight
        let pad = Theme.padX
        let labelW: CGFloat = 104
        let valX = pad + labelW + 6
        let valW = max(80, width - pad - valX)
        let y = floor((h - 16) / 2.0)

        labelLayer.frame = CGRect(x: pad, y: y, width: labelW, height: 17)
        valueLayer.frame = CGRect(x: valX, y: y, width: valW, height: 17)

        CATransaction.commit()
    }

    func update(cacheKey: String, attributedValue: NSAttributedString) {
        guard cacheKey != lastCacheKey else { return }
        lastCacheKey = cacheKey
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        valueLayer.string = attributedValue
        CATransaction.commit()
    }

    func update(plainText: String, color: NSColor) {
        let key = "\(plainText)#\(color.description)"
        guard key != lastCacheKey else { return }
        lastCacheKey = key
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        valueLayer.foregroundColor = color.cgColor
        valueLayer.string = plainText
        CATransaction.commit()
    }
}
