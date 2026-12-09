import AppKit

/// Design tokens for Snapline's UI. Colours resolve per appearance (light/dark).
public enum SLTheme {
    // MARK: Colours
    //
    // Neutral macOS greys with a barely perceptible warmth, so the app sits with its icon; the
    // system accent for selection; the icon's green only as a small brand touch (`brand`).
    // See docs/superpowers/specs/2026-12-09-snapline-theme.md, Revision 1. Translucent neutrals
    // go through `warmBlack(_:)` (light) and `cream(_:)` (dark), not `NSColor(white:alpha:)`.

    // Surfaces

    /// Settings body and other plain window backgrounds.
    public static let windowBackground = dynamic(light: rgb(0xF6F5F3), dark: rgb(0x2A2A29))
    /// Title bars, the editor toolbar, the Settings header, onboarding and the Accessibility prompt.
    public static let barBackground = dynamic(light: rgb(0xEDECEA), dark: rgb(0x333332))
    /// Anything floating: the toast, options panel, popovers, menus, mode bar, size pill, HUDs, pin pills.
    public static let surfaceRaised = dynamic(light: rgb(0xFCFCFA), dark: rgb(0x2F2F2E))
    /// Text fields, pop-up buttons, path fields and secondary buttons.
    public static let fieldBackground = dynamic(light: rgb(0xFFFFFF), dark: rgb(0x3F3F3E))
    /// Unchecked checkboxes and radio buttons.
    public static let toggleOff = dynamic(light: rgb(0xFFFFFF), dark: rgb(0x454544))
    /// Behind the image in the editor.
    public static let canvasBackground = dynamic(light: rgb(0xDBDAD8), dark: rgb(0x242423))
    /// Checkerboard behind transparent pixels (neutral: it sits right next to the user's image).
    public static let checkerLight = dynamic(light: rgb(0xFFFFFF), dark: rgb(0x535353))
    public static let checkerDark = dynamic(light: rgb(0xE4E4E4), dark: rgb(0x484848))
    /// The post-capture card (charcoal in both appearances) and the well behind its image.
    public static let thumbnailBackground = rgb(0x2F2F2E)
    public static let thumbnailWell = black(0.3)
    /// The loupe's label strip and tooltips.
    public static let hudBackground = rgb(0x1C1C1B, alpha: 0.9)
    /// The toast pill. Solid, so a message reads the same over any screen content.
    public static var toastBackground: NSColor { surfaceRaised }
    public static var popoverBackground: NSColor { surfaceRaised }

    // Text

    /// Toolbar icons and primary text.
    public static let label = dynamic(light: rgb(0x282828), dark: rgb(0xE6E6E6))
    /// Secondary info text (captions, hints): 4.5:1 on bars and fields.
    public static let info = dynamic(light: rgb(0x6B6B6B), dark: rgb(0xAAAAAA))
    /// Unselected Settings tabs.
    public static let tabInactive = dynamic(light: rgb(0x6E6E6E), dark: rgb(0x9A9A9A))
    /// Text on always-dark surfaces (the card, tooltips, the loupe strip).
    public static let hudText = rgb(0xF2F2F2)
    /// Content on a solid `accent` tile.
    public static let onAccent = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    // Lines and neutral states

    public static let separator = dynamic(light: warmBlack(0.12), dark: cream(0.12))
    /// Lines between toolbar groups, key caps, swatch edges.
    public static let toolbarDivider = dynamic(light: warmBlack(0.18), dark: cream(0.20))
    /// The one-device-pixel edge of every floating surface.
    public static let surfaceHairline = dynamic(light: warmBlack(0.10), dark: cream(0.16))
    public static var toastBorder: NSColor { surfaceHairline }
    /// Fields, pop-up buttons and secondary buttons (dark mode relies on the fill).
    public static let fieldEdge = dynamic(light: warmBlack(0.16), dark: .clear)
    /// An unchecked checkbox or radio button's outline.
    public static let toggleEdge = dynamic(light: warmBlack(0.22), dark: cream(0.20))
    /// Every hairline and edge under Increase Contrast.
    public static let contrastBorder = dynamic(light: warmBlack(0.55), dark: cream(0.55))
    public static let controlFill = dynamic(light: warmBlack(0.06), dark: cream(0.08))
    public static let controlHover = dynamic(light: warmBlack(0.08), dark: cream(0.08))
    public static let controlPressed = dynamic(light: warmBlack(0.17), dark: cream(0.20))
    /// The selected tool's rounded backing in the editor toolbar (neutral, as Shottr's).
    public static let toolSelected = dynamic(light: warmBlack(0.11), dark: rgb(0x4C4C4B))
    /// The selected Settings tab's backing.
    public static let tabSelected = dynamic(light: warmBlack(0.09), dark: rgb(0x545453))
    /// A slider's empty track.
    public static let sliderTrack = dynamic(light: warmBlack(0.18), dark: cream(0.20))
    /// A slider knob: a raised piece, lighter than the panel it sits on.
    public static let sliderKnob = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    /// A slider knob's hairline edge: a white knob on a light panel needs one; on a dark one it shows by itself.
    public static let sliderKnobEdge = dynamic(light: warmBlack(0.22), dark: .clear)
    public static let selectionShadow = dynamic(light: warmBlack(0.18), dark: black(0.40))

    // Shadows (colour with its opacity folded in)

    /// A raised tile's contact shadow: offset 1 pt down, blur 2 pt (`drawRaisedTile`).
    public static let tileShadow = dynamic(light: warmBlack(0.22), dark: black(0.48))
    /// A floating surface's ambient shadow: 5 pt down, blur radius 14 pt.
    public static let floatingAmbientShadow = dynamic(light: warmBlack(0.20), dark: black(0.50))
    /// A floating surface's contact shadow: 1 pt down, blur radius 1.5 pt.
    public static let floatingContactShadow = dynamic(light: warmBlack(0.14), dark: black(0.40))

    // Selection: the system accent colour (blue by default), the user's own choice.

    /// Solid selected tiles (options-panel segments), checkboxes, radios, slider fills, the
    /// primary button, the menu highlight.
    public static var accent: NSColor { .controlAccentColor }
    public static let accentHover = NSColor(name: nil) { _ in
        let a = NSColor.controlAccentColor
        return a.blended(withFraction: 0.1, of: .white) ?? a
    }
    public static let accentPressed = NSColor(name: nil) { _ in
        let a = NSColor.controlAccentColor
        return a.blended(withFraction: 0.2, of: .black) ?? a
    }
    /// A tinted selected backing (mode-bar chip, a recording shortcut field); pair it with `accentInk`.
    public static let accentSoft = NSColor(name: nil) {
        NSColor.controlAccentColor.withAlphaComponent($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.30 : 0.18)
    }
    /// Accent-coloured icons and labels on neutral or tinted surfaces (the selected Settings tab).
    public static var accentInk: NSColor { .controlAccentColor }
    /// Keyboard focus rings.
    public static var focusRing: NSColor { .keyboardFocusIndicatorColor }
    /// Chrome drawn straight over image content (selection outline, window-pick highlight, scroll frame).
    public static var accentOnImage: NSColor { .controlAccentColor }
    /// Deprecated name of `accent`, kept while call sites move.
    public static var controlAccent: NSColor { accent }

    // Brand: the app icon's forest green. A small touch where the app's identity shows (the
    // onboarding mark); never for selection or large areas.

    public static let brand = dynamic(light: rgb(0x3B6B42), dark: rgb(0x4E8A58))
    /// Green text or icons on neutral surfaces (6.3:1 light, 8:1 dark on the window).
    public static let brandInk = dynamic(light: rgb(0x33633B), dark: rgb(0x84C290))

    // Status marks: done, a caution, a failure; `info` is the neutral one.

    /// Done: the brand green's brighter sibling.
    public static let statusSuccess = dynamic(light: rgb(0x2F8A4C), dark: rgb(0x5FBF78))
    /// For marks only; a warning sentence uses `label`.
    public static let statusWarning = dynamic(light: rgb(0xC97A00), dark: rgb(0xFFB224))
    /// Error marks and error text (Shottr's red stays only as the first annotation colour).
    public static let statusError = dynamic(light: rgb(0xB93827), dark: rgb(0xF27A6A))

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

    /// Warm black `#2B2418` at `alpha`: the ink behind translucent neutrals in light mode (at chrome
    /// alphas its warmth is barely perceptible).
    public static func warmBlack(_ alpha: CGFloat) -> NSColor { rgb(0x2B2418, alpha: alpha) }
    /// Cream `#F3EEE3` at `alpha`: the ink behind translucent neutrals in dark mode.
    public static func cream(_ alpha: CGFloat) -> NSColor { rgb(0xF3EEE3, alpha: alpha) }
    static func black(_ alpha: CGFloat) -> NSColor { NSColor(srgbRed: 0, green: 0, blue: 0, alpha: alpha) }

    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }

    /// A `CGColor` for `color` as it looks in `view`'s current appearance.
    @MainActor public static func cgColor(_ color: NSColor, in view: NSView) -> CGColor {
        var out = color.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance { out = color.cgColor }
        return out
    }

    /// Draws `path` as a raised tile (a selected chip or segment, a primary button): a flat fill,
    /// a warm contact shadow below and a faint highlight along the top edge. `compact` halves the
    /// shadow for a control with under 3 pt of room below the shape; `flat` (pressed tiles, and
    /// shapes under 20 pt) draws the fill alone.
    public static func drawRaisedTile(_ path: NSBezierPath, fill: NSColor, compact: Bool = false, flat: Bool = false) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let fillAlpha = fill.usingColorSpace(.sRGB)?.alphaComponent ?? 1
        ctx.saveGState()
        if !flat {
            // Shadow offsets are in base space (y up) whatever the view's flip, so down is negative.
            let scale: CGFloat = compact ? 0.5 : 1
            let shadow = tileShadow.cgColor
            ctx.setShadow(offset: CGSize(width: 0, height: -scale), blur: 2 * scale,
                          color: shadow.copy(alpha: shadow.alpha * fillAlpha) ?? shadow)
        }
        fill.setFill()
        path.fill()
        ctx.restoreGState()
        guard !flat else { return }
        // The top highlight: the part of the shape not covered by itself moved 1 pt down, i.e. a
        // 1 pt band along the top edge only.
        let down: CGFloat = NSGraphicsContext.current?.isFlipped == true ? 1 : -1
        let moved = path.copy() as! NSBezierPath
        moved.transform(using: AffineTransform(translationByX: 0, byY: down))
        let band = NSBezierPath(rect: path.bounds.insetBy(dx: -2, dy: -2))
        band.append(moved)
        band.windingRule = .evenOdd
        ctx.saveGState()
        path.addClip()
        band.addClip()
        NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16 * fillAlpha).setFill()
        path.bounds.insetBy(dx: -1, dy: -1).fill()
        ctx.restoreGState()
    }

    /// `color` as an edge: under Increase Contrast every hairline and control edge becomes `contrastBorder`.
    @MainActor public static func edge(_ color: NSColor) -> NSColor {
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? contrastBorder : color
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
