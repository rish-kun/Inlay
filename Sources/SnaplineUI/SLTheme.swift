import AppKit

/// Design tokens for Snapline's Shottr-style UI. Colours resolve per appearance (light/dark);
/// the dark values were measured from Shottr's own windows.
public enum SLTheme {
    // MARK: Colours

    /// Shottr's red (`clrMain`): selection outlines and errors.
    public static let accent = rgb(0xFF0C01)
    /// Checkboxes, radio buttons, the selected Settings tab and focus rings follow the
    /// system accent colour, as in Shottr's preferences.
    public static var controlAccent: NSColor { .controlAccentColor }
    /// Toolbar icons and primary text.
    public static let label = dynamic(light: rgb(0x282828), dark: rgb(0xE6E6E6))
    /// Secondary info text (captions, hints).
    public static let info = dynamic(light: rgb(0x747474), dark: rgb(0xA2A2A2))
    /// Unselected Settings tabs.
    public static let tabInactive = dynamic(light: rgb(0x6E6E6E), dark: rgb(0x9A9A9B))
    /// Title bars and the Settings header.
    public static let barBackground = dynamic(light: rgb(0xECECEC), dark: rgb(0x323236))
    /// Settings body and other plain window backgrounds.
    public static let windowBackground = dynamic(light: rgb(0xF5F5F5), dark: rgb(0x29292C))
    public static let canvasBackground = dynamic(light: rgb(0xDADADA), dark: rgb(0x232325))
    /// Checkerboard behind transparent pixels.
    public static let checkerLight = dynamic(light: rgb(0xFFFFFF), dark: rgb(0x535353))
    public static let checkerDark = dynamic(light: rgb(0xE4E4E4), dark: rgb(0x484848))
    public static let controlFill = dynamic(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.08))
    public static let controlHover = dynamic(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.08))
    public static let controlPressed = dynamic(light: NSColor(white: 0, alpha: 0.17), dark: NSColor(white: 1, alpha: 0.2))
    /// The selected tool's rounded backing in the editor toolbar.
    public static let toolSelected = dynamic(light: NSColor(white: 0, alpha: 0.11), dark: rgb(0x4C4C4F))
    /// The selected Settings tab's backing.
    public static let tabSelected = dynamic(light: NSColor(white: 0, alpha: 0.09), dark: rgb(0x545459))
    public static let selectionShadow = dynamic(light: NSColor(white: 0, alpha: 0.18), dark: NSColor(white: 0, alpha: 0.4))
    public static let separator = dynamic(light: NSColor(white: 0, alpha: 0.12), dark: rgb(0x444447))
    /// Thin dividers between toolbar buttons.
    public static let toolbarDivider = dynamic(light: NSColor(white: 0, alpha: 0.18), dark: rgb(0x59595C))
    public static let popoverBackground = dynamic(light: rgb(0xFAFAFA), dark: rgb(0x2E2E31))
    /// Text fields, pop-up buttons and path fields.
    public static let fieldBackground = dynamic(light: NSColor(white: 1, alpha: 1), dark: rgb(0x3E3E40))
    /// Unchecked checkboxes and radio buttons.
    public static let toggleOff = dynamic(light: NSColor(white: 1, alpha: 1), dark: rgb(0x444447))
    /// A slider's empty track: visibly darker than the light panels (white vanished on them).
    public static let sliderTrack = dynamic(light: NSColor(white: 0, alpha: 0.16), dark: rgb(0x48484B))
    /// A slider knob's hairline edge: a white knob on a light panel needs one; on a dark one it shows by itself.
    public static let sliderKnobEdge = dynamic(light: NSColor(white: 0, alpha: 0.22), dark: .clear)
    /// Floating cards (scroll-capture HUD, pins).
    public static let cardBackground = NSColor(srgbRed: 0.247, green: 0.259, blue: 0.275, alpha: 0.97)
    public static let cardBorder = NSColor(white: 1, alpha: 0.3)
    /// The post-capture thumbnail card (as dark as Shottr's), its hairline, and the well behind its image.
    public static let thumbnailBackground = rgb(0x31333B)
    public static let thumbnailBorder = NSColor(white: 1, alpha: 0.24)
    public static let thumbnailWell = NSColor(white: 0, alpha: 0.3)
    public static let hudBackground = NSColor(white: 0.08, alpha: 0.88)
    public static let hudText = NSColor(white: 0.95, alpha: 1)
    /// The toast pill and its hairline. Solid, so a message reads the same over any screen content.
    public static let toastBackground = dynamic(light: rgb(0xFDFDFD), dark: rgb(0x2E2E31))
    public static let toastBorder = dynamic(light: NSColor(white: 0, alpha: 0.1), dark: NSColor(white: 1, alpha: 0.17))
    /// Status marks: done, a caution, and (with `accent`) a failure; `info` is the neutral one.
    public static let statusSuccess = dynamic(light: rgb(0x23A550), dark: rgb(0x34D164))
    public static let statusWarning = dynamic(light: rgb(0xE38B00), dark: rgb(0xFFB224))

    // MARK: Metrics

    public static let controlHeight: CGFloat = 24
    public static let segmentWidth: CGFloat = 30
    /// The editor's top bar, as tall as Shottr's.
    public static let titleBarHeight: CGFloat = 52
    public static let cornerRadius: CGFloat = 6
    public static let iconSize: CGFloat = 16
    /// Editor toolbar buttons (Shottr's 32 pt pitch), their selection chip and their icons.
    public static let toolbarItemWidth: CGFloat = 32
    public static let toolbarChipSide: CGFloat = 30
    public static let toolbarIconSize: CGFloat = 18

    // MARK: Fonts

    public static var bodyFont: NSFont { .systemFont(ofSize: 13) }
    public static var infoFont: NSFont { .monospacedDigitSystemFont(ofSize: 11, weight: .regular) }
    public static var titleFont: NSFont { .systemFont(ofSize: 13, weight: .semibold) }
    public static var smallFont: NSFont { .systemFont(ofSize: 11) }
    /// The top line of the toolbar's two-line readouts.
    public static var valueFont: NSFont { .monospacedDigitSystemFont(ofSize: 12, weight: .medium) }
    /// Toast messages.
    public static var hudFont: NSFont { .systemFont(ofSize: 13, weight: .medium) }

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

    /// A checkerboard pattern colour (`square` points per cell) for `view`'s appearance.
    @MainActor public static func checkerboard(square: CGFloat = 8, in view: NSView) -> CGColor {
        let light = cgColor(checkerLight, in: view), dark = cgColor(checkerDark, in: view)
        let side = square * 2
        let tile = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(light)
            ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            ctx.setFillColor(dark)
            ctx.fill(CGRect(x: 0, y: 0, width: square, height: square))
            ctx.fill(CGRect(x: square, y: square, width: square, height: square))
            return true
        }
        return NSColor(patternImage: tile).cgColor
    }
}
