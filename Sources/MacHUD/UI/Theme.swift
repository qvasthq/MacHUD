import AppKit

enum Theme {
    // Layout constants
    static let cardWidth: CGFloat = 348
    static let cornerRadius: CGFloat = 15
    static let padX: CGFloat = 16
    static let headerHeight: CGFloat = 56
    static let barRowHeight: CGFloat = 29
    static let kvRowHeight: CGFloat = 25
    static let dividerHeight: CGFloat = 13
    static let footerHeight: CGFloat = 34

    // Colors — Refined Dark Frosted Glass palette
    static let textPrimary   = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.96)
    static let textSecondary = NSColor(srgbRed: 0.68, green: 0.72, blue: 0.78, alpha: 0.90)
    static let textMuted     = NSColor(srgbRed: 0.52, green: 0.56, blue: 0.63, alpha: 0.82)
    static let divider       = NSColor(white: 1.0, alpha: 0.09)
    static let border        = NSColor(white: 1.0, alpha: 0.14)
    static let borderActive  = NSColor(srgbRed: 0.38, green: 0.71, blue: 1.00, alpha: 0.70)
    static let buttonFill    = NSColor(white: 1.0, alpha: 0.09)
    static let buttonHover   = NSColor(white: 1.0, alpha: 0.16)
    static let accentBlue    = NSColor(srgbRed: 0.38, green: 0.71, blue: 1.00, alpha: 1.0)
    static let accentBlueDim = NSColor(srgbRed: 0.38, green: 0.71, blue: 1.00, alpha: 0.22)

    // Semantic metric colors
    static let cpuColor      = NSColor(srgbRed: 0.32, green: 0.87, blue: 0.54, alpha: 1.0) // Mint
    static let cpuTrack      = NSColor(srgbRed: 0.32, green: 0.87, blue: 0.54, alpha: 0.17)
    static let gpuColor      = NSColor(srgbRed: 0.98, green: 0.58, blue: 0.32, alpha: 1.0) // Coral-Amber
    static let gpuTrack      = NSColor(srgbRed: 0.98, green: 0.58, blue: 0.32, alpha: 0.17)
    static let memColor      = NSColor(srgbRed: 0.53, green: 0.56, blue: 0.98, alpha: 1.0) // Soft Violet
    static let memTrack      = NSColor(srgbRed: 0.53, green: 0.56, blue: 0.98, alpha: 0.19)
    static let coolCyan      = NSColor(srgbRed: 0.49, green: 0.83, blue: 0.99, alpha: 1.0) // Temp/Fan
    static let warmAmber     = NSColor(srgbRed: 0.98, green: 0.75, blue: 0.25, alpha: 1.0)
    static let hotRed        = NSColor(srgbRed: 0.97, green: 0.44, blue: 0.44, alpha: 1.0)
    static let netMint       = NSColor(srgbRed: 0.53, green: 0.94, blue: 0.67, alpha: 1.0)

    // Fonts
    static let titleFont      = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
    static let chipFont       = NSFont.systemFont(ofSize: 14.0, weight: .medium)
    static let subtitleFont   = NSFont.systemFont(ofSize: 11.0, weight: .regular)
    static let labelFont      = NSFont.systemFont(ofSize: 13.0, weight: .medium)
    static let sectionFont    = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
    static let valueFont      = NSFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .semibold)
    static let smallValueFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)

    static func tempColor(_ celsius: Float) -> NSColor {
        if celsius >= 90 { return hotRed }
        if celsius >= 75 { return warmAmber }
        return coolCyan
    }

    static func thermalStateColor(_ state: ProcessInfo.ThermalState) -> NSColor {
        switch state {
        case .nominal:  return cpuColor
        case .fair:     return warmAmber
        case .serious:  return gpuColor
        case .critical: return hotRed
        @unknown default: return textSecondary
        }
    }
}
