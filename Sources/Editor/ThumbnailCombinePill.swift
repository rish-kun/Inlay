import AppKit
import Layouts
import SnaplineUI

/// "Combine N…": a small pill beside a fanned-out stack of two or more cards, made of the toast's
/// floating surface in the card's dark palette. It offers to lay the stack's captures out into one
/// image (`ThumbnailPanel.onCombine`). A pair of cards also gets "Compare", the same pill beside it,
/// for the Compare window (`ThumbnailPanel.onCompare`). They show only while the stack is fanned
/// out, go with it, and never take focus: like the cards, their windows are never key.
@MainActor
final class ThumbnailCombinePill: NSView {
    /// What the pill offers.
    enum Role { case combine, compare }
    private static var panels: [Role: NSPanel] = [:]
    private static func view(_ role: Role) -> ThumbnailCombinePill? { panels[role]?.contentView as? ThumbnailCombinePill }

    var onPress: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    private let surface = SLFloatingSurface(cornerRadius: ThumbnailCombinePill.height / 2, palette: .card)
    private let label = CATextLayer()
    private let glyph = CALayer()
    private(set) var isHovered = false
    private var isPressed = false
    private var count = 0
    private var role = Role.combine

    static let height: CGFloat = 30
    static let gap: CGFloat = 10
    static var font: NSFont { .systemFont(ofSize: 12, weight: .medium) }

    static func title(_ count: Int, role: Role = .combine) -> String { role == .compare ? "Compare" : "Combine \(count)…" }

    static func size(_ count: Int, role: Role = .combine) -> CGSize {
        let text = (title(count, role: role) as NSString).size(withAttributes: [.font: font])
        return CGSize(width: (ceil(text.width) + 14 + 16 + 6 + 14).rounded(), height: height)
    }

    /// Where the pill goes for a fanned-out `column` of cards: past its far end if there's room,
    /// else beside it (on the side with more room), level with its far end.
    static func place(size: CGSize, column: CGRect, up: Bool, visibleFrame vf: CGRect) -> CGRect {
        let area = vf.insetBy(dx: ThumbnailStackLayout.margin, dy: ThumbnailStackLayout.margin)
        let x = (column.midX - size.width / 2).rounded()
        if up, column.maxY + gap + size.height <= area.maxY {
            return CGRect(x: x, y: column.maxY + gap, width: size.width, height: size.height)
        }
        if !up, column.minY - gap - size.height >= area.minY {
            return CGRect(x: x, y: column.minY - gap - size.height, width: size.width, height: size.height)
        }
        let left = column.minX - area.minX >= area.maxX - column.maxX
        let y = up ? column.maxY - size.height : column.minY
        return CGRect(x: left ? column.minX - gap - size.width : column.maxX + gap, y: y, width: size.width, height: size.height)
    }

    /// Shows (or moves) the pill for `count` cards at `rect` (global, the pill itself), or hides it with nil.
    static func update(_ rect: CGRect?, count: Int, role: Role = .combine, onPress: @escaping () -> Void, onHover: @escaping (Bool) -> Void) {
        guard let rect else { hide(role); return }
        let m = SLFloatingSurface.shadowMargin
        let frame = rect.insetBy(dx: -m, dy: -m)
        let fresh = panels[role] == nil
        let p = panels[role] ?? makePanel()
        panels[role] = p
        guard let v = view(role) else { return }
        v.onPress = onPress
        v.onHover = onHover
        p.setFrame(frame, display: false)
        v.frame = CGRect(origin: .zero, size: frame.size)
        v.configure(count: count, role: role)
        if fresh {
            p.alphaValue = 1
            p.orderFrontRegardless()
            v.surface.appear(motion: !SLFloatingSurface.reduceMotion())
            NSAccessibility.post(element: v, notification: .created)
        }
    }

    /// Hides one pill, or (nil) both.
    static func hide(_ role: Role? = nil) {
        guard let role else { hide(.combine); hide(.compare); return }
        guard let p = panels[role], let v = view(role) else { return }
        panels[role] = nil
        if v.isHovered { v.onHover?(false) }
        v.onPress = nil
        v.onHover = nil
        v.surface.disappear(motion: !SLFloatingSurface.reduceMotion()) { p.orderOut(nil) }
    }

    #if SNAPLINE_SELFTEST
    /// Self-test: the pill's window, while it shows.
    static var windowForSelfTest: NSWindow? { panels[.combine] }
    static var compareWindowForSelfTest: NSWindow? { panels[.compare] }
    #endif

    /// The pill's rect on screen (for tests).
    static var frameOnScreen: CGRect? { frameOnScreen(.combine) }

    static func frameOnScreen(_ role: Role) -> CGRect? {
        panels[role].map { $0.frame.insetBy(dx: SLFloatingSurface.shadowMargin, dy: SLFloatingSurface.shadowMargin) }
    }

    private static func makePanel() -> NSPanel {
        let p = CombinePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .none
        p.appearance = NSAppearance(named: .darkAqua)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = ThumbnailCombinePill(frame: .zero)
        return p
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(surface.stage)
        label.contentsScale = 2
        label.font = Self.font
        label.fontSize = Self.font.pointSize
        label.foregroundColor = SLTheme.hudText.cgColor
        label.alignmentMode = .left
        surface.content.addSublayer(glyph)
        surface.content.addSublayer(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityHelp("Lays these captures out into one image")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func configure(count: Int, role: Role) {
        self.count = count
        self.role = role
        let m = SLFloatingSurface.shadowMargin
        let pill = bounds.insetBy(dx: m, dy: m)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.setFrame(pill, in: bounds, morphingFrom: nil)
        surface.applyColors(for: self)
        let scale = window?.backingScaleFactor ?? 2
        label.contentsScale = scale
        glyph.contentsScale = scale
        label.string = Self.title(count, role: role)
        let textH = ceil(Self.font.ascender - Self.font.descender)
        glyph.frame = CGRect(x: 14, y: (pill.height - 16) / 2, width: 16, height: 16)
        glyph.contents = Self.glyphImage(scale: scale, role: role)
        label.frame = CGRect(x: 14 + 16 + 6, y: ((pill.height - textH) / 2).rounded(), width: pill.width - 36 - 10, height: textH)
        updateFill()
        CATransaction.commit()
        setAccessibilityLabel(role == .compare ? "Compare these two captures" : "Combine \(count) captures into a layout")
        setAccessibilityHelp(role == .compare ? "Opens the pair in the Compare window, older as before" : "Lays these captures out into one image")
        setAccessibilityFrame(window.map { $0.convertToScreen(convert(pill, to: nil)) } ?? .zero)
    }

    /// The grid glyph (Compare: the slider's), in the card's light ink.
    private static func glyphImage(scale: CGFloat, role: Role) -> CGImage? {
        let px = Int(16 * scale)
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let ink = SLTheme.hudText.cgColor
        // Masonry's glyph, scaled into 16 pt: the feature in miniature.
        ctx.scaleBy(x: 16 / 34, y: 16 / 34)
        ctx.translateBy(x: 0, y: 5)
        let draw = role == .compare ? CompareSidebar.glyph(for: .slider) : LayoutKindPicker.glyph(for: .masonry)
        draw(ctx, CGRect(x: 0, y: 0, width: 34, height: 24), ink)
        return ctx.makeImage()
    }

    private func updateFill() {
        let base = SLTheme.thumbnailBackground
        let fill = isPressed ? base.blended(withFraction: 0.18, of: .white) : isHovered ? base.blended(withFraction: 0.1, of: .white) : base
        surface.content.backgroundColor = fill?.cgColor ?? base.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        let m = SLFloatingSurface.shadowMargin
        addTrackingArea(NSTrackingArea(rect: bounds.insetBy(dx: m, dy: m), options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let m = SLFloatingSurface.shadowMargin
        return bounds.insetBy(dx: m, dy: m).contains(convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateFill()
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateFill()
        onHover?(false)
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        updateFill()
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.insetBy(dx: SLFloatingSurface.shadowMargin, dy: SLFloatingSurface.shadowMargin)
            .contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        updateFill()
        if inside { onPress?() }
    }

    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}

/// Never key, as the cards' windows: the app underneath keeps the keyboard.
private final class CombinePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
