import AppKit
import Layouts
import SnaplineUI

/// The layout window's choice of arrangement: small tiles, three to a row, each a little drawing of
/// what it does over its name; the chosen one is ringed in the accent colour, as `SLTilePicker`'s.
/// The tiles come from `choices`, so another mode is one more entry.
@MainActor
final class LayoutKindPicker: SLControl {
    struct Choice {
        var title: String
        /// Draws the tile's picture: the boxes it lays out, in `rect` (y-up), in `ink`.
        var glyph: @MainActor (CGContext, CGRect, CGColor) -> Void
    }

    let choices: [Choice]
    private(set) var selectedIndex: Int
    var onChange: ((Int) -> Void)?
    static let perRow = 3
    static let tileHeight: CGFloat = 46
    static let captionHeight: CGFloat = 18
    static let spacing: CGFloat = 8
    private var pressedIndex: Int?
    private var hoverIndex: Int?

    init(choices: [Choice], selected: Int = 0) {
        self.choices = choices
        selectedIndex = selected
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    var rows: Int { (choices.count + Self.perRow - 1) / Self.perRow }
    static func height(rows: Int) -> CGFloat { CGFloat(rows) * (tileHeight + captionHeight) + CGFloat(max(rows - 1, 0)) * spacing }

    func tileRect(_ i: Int) -> CGRect {
        let w = (bounds.width - CGFloat(Self.perRow - 1) * Self.spacing) / CGFloat(Self.perRow)
        let row = i / Self.perRow, col = i % Self.perRow
        return CGRect(x: (CGFloat(col) * (w + Self.spacing)).rounded(), y: CGFloat(row) * (Self.tileHeight + Self.captionHeight + Self.spacing),
                      width: w.rounded(), height: Self.tileHeight)
    }

    func index(at p: CGPoint) -> Int? {
        choices.indices.first { i in
            let r = tileRect(i)
            return CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height + Self.captionHeight).contains(p)
        }
    }

    func select(_ i: Int, fromUser: Bool) {
        guard choices.indices.contains(i) else { return }
        let changed = i != selectedIndex
        selectedIndex = i
        needsDisplay = true
        if changed { NSAccessibility.post(element: self, notification: .valueChanged) }
        if fromUser, changed { onChange?(i) }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressedIndex = index(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if let p = pressedIndex, p == index(at: convert(event.locationInWindow, from: nil)) { select(p, fromUser: true) }
        pressedIndex = nil
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.userInfo?["moves"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: ["moves": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        let i = index(at: convert(event.locationInWindow, from: nil))
        if i != hoverIndex { hoverIndex = i; needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hoverIndex = nil
        needsDisplay = true
    }

    // ← → choose the tile before or after.
    override var acceptsFirstResponder: Bool { isEnabled }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 126: select(max(selectedIndex - 1, 0), fromUser: true)
        case 124, 125: select(min(selectedIndex + 1, choices.count - 1), fromUser: true)
        default: super.keyDown(with: event)
        }
    }
    override var focusRingMaskBounds: NSRect { choices.indices.contains(selectedIndex) ? tileRect(selectedIndex) : .zero }
    override func drawFocusRingMask() {
        if choices.indices.contains(selectedIndex) { NSBezierPath(roundedRect: tileRect(selectedIndex), xRadius: 7, yRadius: 7).fill() }
    }

    // VoiceOver: a radio group, one radio button per tile.
    override var accessibilityKind: NSAccessibility.Role? { .radioGroup }
    override func accessibilityLabel() -> String? { "Layout" }
    override func accessibilityChildren() -> [Any]? {
        choices.indices.map { i in
            let r = tileRect(i)
            let frame = window.map { $0.convertToScreen(convert(CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height + Self.captionHeight), to: nil)) } ?? .zero
            let e = LayoutKindElement(press: { [weak self] in
                guard let self, isEnabled else { return false }
                select(i, fromUser: true)
                return true
            })
            e.setAccessibilityRole(.radioButton)
            e.setAccessibilityLabel(choices[i].title)
            e.setAccessibilityValue(NSNumber(value: i == selectedIndex))
            e.setAccessibilityEnabled(isEnabled)
            e.setAccessibilityFrame(frame)
            e.setAccessibilityParent(self)
            return e
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        for (i, choice) in choices.enumerated() {
            let r = tileRect(i)
            let selected = i == selectedIndex
            let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
            let fill: NSColor = pressedIndex == i ? SLTheme.controlPressed : selected ? SLTheme.accentSoft
                : hoverIndex == i ? SLTheme.controlHover : SLTheme.controlFill
            fill.setFill()
            path.fill()
            if selected {
                let ring = NSBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), xRadius: 6.25, yRadius: 6.25)
                ring.lineWidth = 1.5
                SLTheme.accent.setStroke()
                ring.stroke()
            }
            // The glyph is drawn y-up inside the tile.
            let ink = SLTheme.cgColor(selected ? SLTheme.accentInk : SLTheme.label, in: self)
            let box = CGRect(x: r.midX - 17, y: r.midY - 12, width: 34, height: 24)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: box.minY + box.maxY)
            ctx.scaleBy(x: 1, y: -1)
            choice.glyph(ctx, box, ink)
            ctx.restoreGState()
            let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.smallFont, .paragraphStyle: style,
                                                        .foregroundColor: selected ? SLTheme.label : SLTheme.info]
            (choice.title as NSString).draw(in: CGRect(x: r.minX, y: r.maxY + 3, width: r.width, height: Self.captionHeight - 3), withAttributes: attrs)
        }
    }

    // MARK: Glyphs

    /// The tile pictures, in a 34×24 box (y-up): rounded boxes in the ink, as the layout places images.
    static func glyph(for kind: LayoutKind) -> @MainActor (CGContext, CGRect, CGColor) -> Void {
        { ctx, b, ink in
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, alpha: CGFloat = 1, turn: CGFloat = 0) {
                // y measured from the top of the box, as the layouts are.
                let r = CGRect(x: b.minX + x, y: b.maxY - y - h, width: w, height: h)
                ctx.saveGState()
                if turn != 0 {
                    ctx.translateBy(x: r.midX, y: r.midY)
                    ctx.rotate(by: -turn * .pi / 180)
                    ctx.translateBy(x: -r.midX, y: -r.midY)
                }
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 2, cornerHeight: 2, transform: nil))
                ctx.setFillColor(ink.copy(alpha: alpha) ?? ink)
                ctx.fillPath()
                ctx.restoreGState()
            }
            switch kind {
            case .grid:
                for row in 0..<2 { for col in 0..<3 { box(CGFloat(col) * 12, CGFloat(row) * 13, 10, 11, alpha: 0.85) } }
            case .masonry:
                box(0, 0, 10, 14, alpha: 0.85); box(0, 16, 10, 8, alpha: 0.85)
                box(12, 0, 10, 8, alpha: 0.85); box(12, 10, 10, 14, alpha: 0.85)
                box(24, 0, 10, 11, alpha: 0.85); box(24, 13, 10, 11, alpha: 0.85)
            case .row:
                box(0, 5, 13, 14, alpha: 0.85); box(15, 5, 7, 14, alpha: 0.85); box(24, 5, 10, 14, alpha: 0.85)
            case .column:
                box(10, 0, 14, 7, alpha: 0.85); box(10, 9, 14, 9, alpha: 0.85); box(10, 20, 14, 4, alpha: 0.85)
            case .stack:
                box(14, 1, 15, 16, alpha: 0.35, turn: 10); box(10, 4, 15, 16, alpha: 0.55, turn: 5); box(6, 7, 15, 16, alpha: 0.9)
            }
        }
    }
}

/// One tile, for VoiceOver: pressing it picks it.
private final class LayoutKindElement: NSAccessibilityElement {
    private let pressItem: @MainActor @Sendable () -> Bool
    init(press: @escaping @MainActor @Sendable () -> Bool) {
        pressItem = press
        super.init()
    }
    // Accessibility calls come on the main thread.
    override func accessibilityPerformPress() -> Bool {
        let press = pressItem
        return MainActor.assumeIsolated { press() }
    }
}
