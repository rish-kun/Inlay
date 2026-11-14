import AppKit

/// Design tokens for Snapline's Shottr-style UI. Colours resolve per appearance (light/dark).
public enum SLTheme {
    // MARK: Colours

    /// Shottr's red (`clrMain`).
    public static let accent = rgb(0xFF0C01)
    /// Toolbar labels and icons.
    public static let label = dynamic(light: rgb(0x282828), dark: rgb(0xD0D0D0))
    /// Secondary info text (hex value, size, zoom).
    public static let info = dynamic(light: rgb(0x747474), dark: rgb(0xA2A2A2))
    public static let barBackground = dynamic(light: rgb(0xECECEC), dark: rgb(0x2A2A2A))
    public static let canvasBackground = dynamic(light: rgb(0xDADADA), dark: rgb(0x1E1E1E))
    public static let controlFill = dynamic(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.08))
    public static let controlHover = dynamic(light: NSColor(white: 0, alpha: 0.10), dark: NSColor(white: 1, alpha: 0.14))
    public static let controlPressed = dynamic(light: NSColor(white: 0, alpha: 0.17), dark: NSColor(white: 1, alpha: 0.22))
    public static let selectionFill = dynamic(light: NSColor(white: 1, alpha: 1), dark: NSColor(white: 1, alpha: 0.24))
    public static let selectionShadow = dynamic(light: NSColor(white: 0, alpha: 0.18), dark: NSColor(white: 0, alpha: 0.4))
    public static let separator = dynamic(light: NSColor(white: 0, alpha: 0.12), dark: NSColor(white: 1, alpha: 0.12))
    public static let popoverBackground = dynamic(light: rgb(0xFAFAFA), dark: rgb(0x2E2E2E))
    public static let fieldBackground = dynamic(light: NSColor(white: 1, alpha: 1), dark: NSColor(white: 1, alpha: 0.07))
    public static let hudBackground = NSColor(white: 0.08, alpha: 0.88)
    public static let hudText = NSColor(white: 0.95, alpha: 1)

    // MARK: Metrics

    public static let controlHeight: CGFloat = 24
    public static let segmentWidth: CGFloat = 30
    public static let bottomBarHeight: CGFloat = 48
    public static let titleBarHeight: CGFloat = 38
    public static let cornerRadius: CGFloat = 6
    public static let iconSize: CGFloat = 16

    // MARK: Fonts

    public static var bodyFont: NSFont { .systemFont(ofSize: 12) }
    public static var infoFont: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .regular) }
    public static var titleFont: NSFont { .systemFont(ofSize: 13, weight: .semibold) }
    public static var smallFont: NSFont { .systemFont(ofSize: 11) }

    // MARK: Helpers

    static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    /// A `CGColor` for `color` as it looks in `view`'s current appearance.
    @MainActor public static func cgColor(_ color: NSColor, in view: NSView) -> CGColor {
        var out = color.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance { out = color.cgColor }
        return out
    }
}
