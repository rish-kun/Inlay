import AppKit
import Annotations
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
    /// The look this picker was made with: the layout types' captioned tiles (the statics above),
    /// or the Devices scenes' smaller ones, four to a row with their names as tooltips.
    let perRow: Int
    let tileHeight: CGFloat
    let captionHeight: CGFloat
    let spacing: CGFloat
    /// The glyph's box inside a tile.
    let glyphSize: CGSize
    /// What VoiceOver calls the group.
    let name: String
    private var pressedIndex: Int?
    private var hoverIndex: Int?

    init(choices: [Choice], selected: Int = 0, name: String = "Layout", perRow: Int = LayoutKindPicker.perRow,
         tileHeight: CGFloat = LayoutKindPicker.tileHeight, captionHeight: CGFloat = LayoutKindPicker.captionHeight,
         spacing: CGFloat = LayoutKindPicker.spacing, glyphSize: CGSize = CGSize(width: 34, height: 24)) {
        self.choices = choices
        selectedIndex = selected
        self.name = name
        self.perRow = perRow
        self.tileHeight = tileHeight
        self.captionHeight = captionHeight
        self.spacing = spacing
        self.glyphSize = glyphSize
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    var rows: Int { (choices.count + perRow - 1) / perRow }
    static func height(rows: Int) -> CGFloat { CGFloat(rows) * (tileHeight + captionHeight) + CGFloat(max(rows - 1, 0)) * spacing }
    /// The height every row of tiles takes.
    var fittingHeight: CGFloat { CGFloat(rows) * (tileHeight + captionHeight) + CGFloat(max(rows - 1, 0)) * spacing }

    func tileRect(_ i: Int) -> CGRect {
        let w = (bounds.width - CGFloat(perRow - 1) * spacing) / CGFloat(perRow)
        let row = i / perRow, col = i % perRow
        return CGRect(x: (CGFloat(col) * (w + spacing)).rounded(), y: CGFloat(row) * (tileHeight + captionHeight + spacing),
                      width: w.rounded(), height: tileHeight)
    }

    func index(at p: CGPoint) -> Int? {
        choices.indices.first { i in
            let r = tileRect(i)
            return CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height + captionHeight).contains(p)
        }
    }

    override func layout() {
        super.layout()
        // Tiles without a caption name themselves in a tooltip.
        removeAllToolTips()
        if captionHeight == 0 { for (i, c) in choices.enumerated() { addToolTip(tileRect(i), owner: c.title as NSString, userData: nil) } }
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
    override func accessibilityLabel() -> String? { name }
    override func accessibilityChildren() -> [Any]? {
        choices.indices.map { i in
            let r = tileRect(i)
            let frame = window.map { $0.convertToScreen(convert(CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height + captionHeight), to: nil)) } ?? .zero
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
            let box = CGRect(x: (r.midX - glyphSize.width / 2).rounded(), y: (r.midY - glyphSize.height / 2).rounded(),
                             width: glyphSize.width, height: glyphSize.height)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: box.minY + box.maxY)
            ctx.scaleBy(x: 1, y: -1)
            choice.glyph(ctx, box, ink)
            ctx.restoreGState()
            let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.smallFont, .paragraphStyle: style,
                                                        .foregroundColor: selected ? SLTheme.label : SLTheme.info]
            if captionHeight > 0 {
                (choice.title as NSString).draw(in: CGRect(x: r.minX, y: r.maxY + 3, width: r.width, height: captionHeight - 3), withAttributes: attrs)
            }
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

// MARK: Device glyphs

extension LayoutKindPicker {
    /// The Devices tile: a laptop with a phone in front of its corner.
    static func devicesGlyph() -> @MainActor (CGContext, CGRect, CGColor) -> Void {
        { ctx, b, ink in
            DeviceGlyph.draw([.laptop(cx: 15, bottom: 21, width: 25), .phone(cx: 28.5, bottom: 23.5, height: 14)], in: b, ink: ink, ctx: ctx)
        }
    }

    /// A scene's tile, in a 40×24 box: the devices as the preset places them, the front ones cut
    /// out of the ones behind so each reads as its own object.
    static func sceneGlyph(_ preset: DeviceScene.Preset) -> @MainActor (CGContext, CGRect, CGColor) -> Void {
        { ctx, b, ink in
            let shapes: [DeviceGlyph]
            switch preset {
            case .auto:
                // Auto is a choice, not an arrangement: its name stands in for a picture.
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor(cgColor: ink) ?? .labelColor]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Auto", attributes: attrs))
                let w = CTLineGetTypographicBounds(line, nil, nil, nil)
                ctx.textPosition = CGPoint(x: (b.midX - w / 2).rounded(), y: b.midY - 4)
                CTLineDraw(line, ctx)
                return
            case .single: shapes = [.laptop(cx: 20, bottom: 21, width: 28)]
            case .laptopPhone: shapes = [.laptop(cx: 17, bottom: 21, width: 28), .phone(cx: 32, bottom: 23.5, height: 14)]
            case .tabletPhone: shapes = [.tablet(cx: 17, bottom: 22, height: 21), .phone(cx: 28, bottom: 23.5, height: 14)]
            case .laptopTabletPhone:
                shapes = [.laptop(cx: 20, bottom: 19, width: 26), .tablet(cx: 7.5, bottom: 23.5, height: 13), .phone(cx: 33, bottom: 23.5, height: 12)]
            case .sideBySide: shapes = [.phone(cx: 8, bottom: 21.5, height: 19), .phone(cx: 20, bottom: 21.5, height: 19), .phone(cx: 32, bottom: 21.5, height: 19)]
            case .staircase: shapes = [.phone(cx: 10, bottom: 17.5, height: 17), .phone(cx: 19.5, bottom: 20.5, height: 17), .phone(cx: 29, bottom: 23.5, height: 17)]
            case .rise: shapes = [.phone(cx: 13.5, bottom: 34, height: 30), .phone(cx: 26.5, bottom: 37, height: 30)]
            }
            // Rise crops its devices at the bottom edge, as the scene does.
            ctx.saveGState()
            ctx.clip(to: b)
            DeviceGlyph.draw(shapes, in: b, ink: ink, ctx: ctx)
            ctx.restoreGState()
        }
    }
}

/// A device drawn small: its body in the ink, its screen a lighter well. Measured from the top of
/// the glyph box, as the layout glyphs are.
enum DeviceGlyph {
    case laptop(cx: CGFloat, bottom: CGFloat, width: CGFloat)
    case phone(cx: CGFloat, bottom: CGFloat, height: CGFloat)
    case tablet(cx: CGFloat, bottom: CGFloat, height: CGFloat)

    /// Back to front: each one after the first is cut out of what's behind it by a thin gap.
    static func draw(_ shapes: [DeviceGlyph], in b: CGRect, ink: CGColor, ctx: CGContext) {
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: b.minX + x, y: b.maxY - y - h, width: w, height: h) }
        ctx.saveGState()
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        for (i, shape) in shapes.enumerated() {
            let body: CGPath, screen: CGPath
            switch shape {
            case .laptop(let cx, let bottom, let w):
                let h = (w * 0.64).rounded(), base: CGFloat = 1.8
                let lid = rect(cx - w / 2, bottom - base - h, w, h)
                let foot = rect(cx - w * 0.6, bottom - base, w * 1.2, base)
                let path = CGMutablePath()
                path.addPath(CGPath(roundedRect: lid, cornerWidth: 2, cornerHeight: 2, transform: nil))
                path.addPath(CGPath(roundedRect: foot, cornerWidth: 0.9, cornerHeight: 0.9, transform: nil))
                body = path
                screen = CGPath(roundedRect: lid.insetBy(dx: 1.6, dy: 1.6), cornerWidth: 0.8, cornerHeight: 0.8, transform: nil)
            case .phone(let cx, let bottom, let h), .tablet(let cx, let bottom, let h):
                let phone = if case .phone = shape { true } else { false }
                let w = (h * (phone ? 0.5 : 0.74)).rounded()
                let r = rect(cx - w / 2, bottom - h, w, h)
                let corner = phone ? w * 0.26 : 2.4
                body = CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil)
                let bezel: CGFloat = phone ? 1.2 : 1.5
                screen = CGPath(roundedRect: r.insetBy(dx: bezel, dy: bezel), cornerWidth: max(corner - bezel, 0.5), cornerHeight: max(corner - bezel, 0.5), transform: nil)
            }
            if i > 0 {
                ctx.setBlendMode(.destinationOut)
                ctx.addPath(body)
                ctx.setLineWidth(3)
                ctx.setLineJoin(.round)
                ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                ctx.drawPath(using: .fillStroke)
            }
            ctx.setBlendMode(.normal)
            ctx.addPath(body)
            ctx.setFillColor(ink.copy(alpha: 0.9) ?? ink)
            ctx.fillPath()
            // The screen: a well through the body, so the shape reads as a device, not a block.
            ctx.setBlendMode(.destinationOut)
            ctx.addPath(screen)
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.62))
            ctx.fillPath()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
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
