import AppKit
import SnaplineUI

/// What an all-in-one capture takes, chosen on its mode bar.
public enum CaptureMode: String, CaseIterable, Sendable {
    case area, window, fullscreen, scrolling, text
    /// A screen recording of the area drawn (AppShell's RecordingController).
    case record

    public var title: String {
        switch self {
        case .area: "Area"
        case .window: "Window"
        case .fullscreen: "Fullscreen"
        case .scrolling: "Scrolling"
        case .text: "Text"
        case .record: "Record"
        }
    }

    /// The selection the overlay runs for this mode: an area for Area, Scrolling and Text.
    var interaction: OverlayMode {
        switch self {
        case .area, .scrolling, .text, .record: .area
        case .window: .window
        case .fullscreen: .fullscreen
        }
    }
}

/// The self-timer's settings, in the order the bar's timer button steps through them.
public enum CaptureTimer: Int, CaseIterable, Sendable {
    case off = 0, three = 3, five = 5, ten = 10

    public var next: CaptureTimer {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    var title: String { self == .off ? "Off" : "\(rawValue)s" }
}

/// What the bar shows: the mode, the timer, and whether there's a previous area to recall.
public struct ModeBarState: Equatable, Sendable {
    public var mode: CaptureMode
    public var timer: CaptureTimer
    public var canRecall: Bool

    public init(mode: CaptureMode = .area, timer: CaptureTimer = .off, canRecall: Bool = false) {
        self.mode = mode
        self.timer = timer
        self.canRecall = canRecall
    }
}

/// One of the bar's buttons.
public enum ModeBarItem: Equatable, Hashable, Sendable {
    case mode(CaptureMode)
    case timer
    case recall
}

/// What a key typed over the all-in-one overlay does to the bar.
public enum ModeBarKeys {
    /// 1–6 on the number row or keypad pick a mode by its place on the bar (by key position, so
    /// they work on AZERTY's unshifted row too); T steps the timer; R recalls the previous area.
    /// Letters go by what they type (`SLKeys.letter`). W, A, S, D, L and Z stay the overlay's own.
    public static func item(keyCode: UInt16, letter: Character?) -> ModeBarItem? {
        let modes = CaptureMode.allCases
        if let i = numberRow.firstIndex(of: keyCode) ?? keypad.firstIndex(of: keyCode), i < modes.count { return .mode(modes[i]) }
        switch letter {
        case "t": return .timer
        case "r": return .recall
        default: return nil
        }
    }

    /// The bar's state after `item` is chosen.
    public static func apply(_ item: ModeBarItem, to s: ModeBarState) -> ModeBarState {
        var s = s
        switch item {
        case .mode(let m): s.mode = m
        case .timer: s.timer = s.timer.next
        case .recall: if s.canRecall, !s.mode.isAreaLike { s.mode = .area }
        }
        return s
    }

    /// Key codes of 1…6 on the number row, and on the keypad.
    static let numberRow: [UInt16] = [18, 19, 20, 21, 23, 22]
    static let keypad: [UInt16] = [83, 84, 85, 86, 87, 88]
}

extension CaptureMode {
    /// Drawn as an area selection, so a recalled area keeps the mode.
    var isAreaLike: Bool { interaction == .area }
}

/// The bar's geometry, in points with the origin at the bar's bottom left.
public struct ModeBarLayout: Equatable, Sendable {
    public var size: CGSize
    public var items: [(item: ModeBarItem, frame: CGRect)]
    /// Where the hairline between the modes and the timer goes (x).
    public var dividers: [CGFloat]

    public static let height: CGFloat = 46
    static let inset: CGFloat = 6
    static let chipHeight: CGFloat = 34
    static let iconSide: CGFloat = 16
    static let gapIconLabel: CGFloat = 6
    static let gapLabelKey: CGFloat = 7
    static let keySide: CGFloat = 15
    static let chipPadding: CGFloat = 10
    static let itemGap: CGFloat = 2
    static let groupGap: CGFloat = 13

    public static func == (a: ModeBarLayout, b: ModeBarLayout) -> Bool {
        a.size == b.size && a.dividers == b.dividers && a.items.map(\.item) == b.items.map(\.item) && a.items.map(\.frame) == b.items.map(\.frame)
    }

    /// `labelWidth`: a title's width in the bar's font. Modes show their key (1–6); the timer and
    /// Previous Area show theirs (T, R) the same way.
    public init(state: ModeBarState, labelWidth: (String) -> CGFloat) {
        var x = Self.inset
        var items: [(ModeBarItem, CGRect)] = []
        var dividers: [CGFloat] = []
        func add(_ item: ModeBarItem, _ title: String) {
            let w = (Self.chipPadding + Self.iconSide + Self.gapIconLabel + labelWidth(title).rounded(.up) + Self.gapLabelKey
                     + Self.keySide + Self.chipPadding - 2).rounded(.up)
            items.append((item, CGRect(x: x, y: Self.inset, width: w, height: Self.chipHeight)))
            x += w + Self.itemGap
        }
        for m in CaptureMode.allCases { add(.mode(m), m.title) }
        x += Self.groupGap - Self.itemGap
        dividers.append((x - Self.groupGap / 2).rounded())
        add(.timer, Self.timerTitle(state.timer))
        if state.canRecall { add(.recall, Self.recallTitle) }
        size = CGSize(width: x - Self.itemGap + Self.inset, height: Self.height)
        self.items = items
        self.dividers = dividers
    }

    static func timerTitle(_ t: CaptureTimer) -> String { t == .off ? "Timer" : t.title }
    static let recallTitle = "Previous"

    public func item(at p: CGPoint) -> ModeBarItem? {
        items.first { $0.frame.contains(p) }?.item
    }

    public func frame(of item: ModeBarItem) -> CGRect? {
        items.first { $0.item == item }?.frame
    }

    /// The bar's frame on a display: centred, `bottom` points above the display's bottom edge
    /// (clear of the Dock), on whole points.
    public static func frame(size: CGSize, in bounds: CGRect, bottom: CGFloat) -> CGRect {
        CGRect(x: (bounds.midX - size.width / 2).rounded(), y: (bounds.minY + bottom).rounded(), width: size.width, height: size.height)
    }
}

/// Draws the bar for a state into a bitmap at the display's scale: drawn once per change of mode,
/// timer, hover or press (never per pointer move), and shown through a layer's contents.
@MainActor
enum ModeBarRenderer {
    struct Look: Equatable {
        var state: ModeBarState
        var hovered: ModeBarItem?
        var pressed: ModeBarItem?
        var dark: Bool
        var scale: CGFloat
    }

    static var font: NSFont { .systemFont(ofSize: 12.5, weight: .medium) }
    static var keyFont: NSFont { .monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold) }
    /// The toast's corners; the chips inside sit concentric with them.
    static let cornerRadius: CGFloat = SLCaptureSurface.cornerRadius
    static let chipRadius: CGFloat = SLCaptureSurface.cornerRadius - ModeBarLayout.inset

    static func layout(_ state: ModeBarState) -> ModeBarLayout {
        ModeBarLayout(state: state) { width(of: $0, font: font) }
    }

    static func width(of s: String, font: NSFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    struct Palette {
        var text, secondary, chipSelected, chipHover, chipPressed, keyStroke, accent, divider: CGColor
    }

    /// The kit's colours as they are in the light or dark appearance.
    static func palette(dark: Bool) -> Palette {
        let c = { (color: NSColor) in SLCaptureSurface.resolve(color, dark: dark) }
        // Hover sits well under the selected chip, so the chosen mode never looks ambiguous.
        let hover = c(SLTheme.controlHover).copy(alpha: c(SLTheme.controlHover).alpha * 0.6) ?? c(SLTheme.controlHover)
        // The chosen mode is a tint (a wide, labelled choice): a soft accent chip with an accent icon.
        return Palette(text: c(SLTheme.label), secondary: c(SLTheme.info), chipSelected: c(SLTheme.accentSoft), chipHover: hover,
                       chipPressed: c(SLTheme.controlPressed), keyStroke: c(SLTheme.toolbarDivider), accent: c(SLTheme.accentInk),
                       divider: c(SLTheme.separator))
    }

    /// The bar's buttons (chips, icons, titles, key caps) on a clear bitmap; the surface under them is a layer.
    static func render(_ look: Look) -> CGImage? {
        let layout = layout(look.state)
        let s = look.scale
        let w = Int((layout.size.width * s).rounded(.up)), h = Int((layout.size.height * s).rounded(.up))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.scaleBy(x: s, y: s)
        let p = palette(dark: look.dark)
        let bounds = CGRect(origin: .zero, size: layout.size)
        let hair = 1 / s
        for x in layout.dividers {
            ctx.setFillColor(p.divider)
            ctx.fill(CGRect(x: x, y: ((bounds.height - 18) / 2).rounded(), width: hair, height: 18))
        }
        for (item, frame) in layout.items {
            let selected: Bool = switch item {
            case .mode(let m): m == look.state.mode
            case .timer: look.state.timer != .off
            case .recall: false
            }
            let chip = look.pressed == item ? p.chipPressed : selected ? p.chipSelected : look.hovered == item ? p.chipHover : nil
            if let chip {
                ctx.addPath(CGPath(roundedRect: frame, cornerWidth: chipRadius, cornerHeight: chipRadius, transform: nil))
                ctx.setFillColor(chip)
                ctx.fillPath()
            }
            let (title, key) = labels(item, state: look.state)
            let ink = selected || look.hovered == item ? p.text : p.secondary
            var x = frame.minX + ModeBarLayout.chipPadding
            let icon = CGRect(x: x, y: frame.midY - ModeBarLayout.iconSide / 2, width: ModeBarLayout.iconSide, height: ModeBarLayout.iconSide)
            // A tint alone is faint, so the accent-coloured icon is what carries "chosen" (and "timer set").
            ModeBarIcon.draw(item, in: icon, color: selected ? p.accent : ink, context: ctx)
            x += ModeBarLayout.iconSide + ModeBarLayout.gapIconLabel
            x += drawText(title, font: font, color: ink, x: x, midY: frame.midY, ctx: ctx, scale: s)
            x += ModeBarLayout.gapLabelKey
            // The key that picks it, as a small key cap.
            let cap = CGRect(x: (x * s).rounded() / s, y: (frame.midY - ModeBarLayout.keySide / 2).rounded(),
                             width: ModeBarLayout.keySide, height: ModeBarLayout.keySide)
            ctx.addPath(CGPath(roundedRect: cap.insetBy(dx: hair / 2, dy: hair / 2), cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.setStrokeColor(p.keyStroke)
            ctx.setLineWidth(hair)
            ctx.strokePath()
            let kw = width(of: key, font: keyFont)
            _ = drawText(key, font: keyFont, color: p.secondary, x: cap.midX - kw / 2, midY: cap.midY, ctx: ctx, scale: s)
        }
        return ctx.makeImage()
    }

    static func labels(_ item: ModeBarItem, state: ModeBarState) -> (String, String) {
        switch item {
        case .mode(let m): (m.title, "\(CaptureMode.allCases.firstIndex(of: m)! + 1)")
        case .timer: (ModeBarLayout.timerTitle(state.timer), "T")
        case .recall: (ModeBarLayout.recallTitle, "R")
        }
    }

    /// Draws `text` with its baseline placed to centre its cap height on `midY`, snapped to the pixel grid; returns its width.
    private static func drawText(_ text: String, font: NSFont, color: CGColor, x: CGFloat, midY: CGFloat, ctx: CGContext, scale s: CGFloat) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let baseline = ((midY - font.capHeight / 2) * s).rounded() / s
        ctx.textPosition = CGPoint(x: (x * s).rounded() / s, y: baseline)
        CTLineDraw(line, ctx)
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}

/// The bar's icons: strokes on a 16 pt grid (y down), drawn 1.4 pt wide with round ends, in the
/// spirit of `SLIcon`.
@MainActor
enum ModeBarIcon {
    static func draw(_ item: ModeBarItem, in r: CGRect, color: CGColor, context ctx: CGContext) {
        let strokes = CGMutablePath(), fills = CGMutablePath()
        func line(_ pts: [(CGFloat, CGFloat)]) {
            strokes.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
            for p in pts.dropFirst() { strokes.addLine(to: CGPoint(x: p.0, y: p.1)) }
        }
        func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat) {
            strokes.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerWidth: rad, cornerHeight: rad)
        }
        switch item {
        case .mode(.area):
            // A selection's corners with a crosshair in the middle.
            line([(1.5, 5), (1.5, 1.5), (5, 1.5)]); line([(11, 1.5), (14.5, 1.5), (14.5, 5)])
            line([(14.5, 11), (14.5, 14.5), (11, 14.5)]); line([(5, 14.5), (1.5, 14.5), (1.5, 11)])
            line([(8, 5.5), (8, 10.5)]); line([(5.5, 8), (10.5, 8)])
        case .mode(.window):
            rrect(1.5, 2.5, 13, 11, 2.2)
            line([(1.5, 5.8), (14.5, 5.8)])
            fills.addEllipse(in: CGRect(x: 3.3, y: 3.4, width: 1.6, height: 1.6))
            fills.addEllipse(in: CGRect(x: 5.6, y: 3.4, width: 1.6, height: 1.6))
        case .mode(.fullscreen):
            rrect(1.5, 2, 13, 9.5, 1.8)
            line([(6, 14.5), (10, 14.5)]); line([(8, 11.5), (8, 14.5)])
        case .mode(.scrolling):
            rrect(3, 1.5, 10, 13, 2)
            line([(8, 4.5), (8, 11)]); line([(5.6, 8.8), (8, 11.2), (10.4, 8.8)])
        case .mode(.text):
            line([(1.5, 4.5), (1.5, 1.5), (4.5, 1.5)]); line([(11.5, 1.5), (14.5, 1.5), (14.5, 4.5)])
            line([(14.5, 11.5), (14.5, 14.5), (11.5, 14.5)]); line([(4.5, 14.5), (1.5, 14.5), (1.5, 11.5)])
            line([(5, 5), (11, 5)]); line([(8, 5), (8, 11.5)])
        case .mode(.record):
            // A ring round a dot, as the menu bar shows while recording.
            strokes.addEllipse(in: CGRect(x: 1.8, y: 1.8, width: 12.4, height: 12.4))
            fills.addEllipse(in: CGRect(x: 4.9, y: 4.9, width: 6.2, height: 6.2))
        case .timer:
            strokes.addEllipse(in: CGRect(x: 2, y: 3, width: 12, height: 12))
            line([(8, 9), (8, 6)]); line([(6.3, 1.2), (9.7, 1.2)]); line([(12.4, 3.6), (13.4, 2.6)])
        case .recall:
            // A counter-clockwise arrow around a small selection.
            strokes.addArc(center: CGPoint(x: 8, y: 8), radius: 6, startAngle: -.pi * 0.62, endAngle: .pi * 0.95, clockwise: false)
            line([(1.6, 3.2), (2.4, 6.3), (5.4, 5.3)])
            rrect(6.2, 6.2, 3.6, 3.6, 0.8)
        }
        let combined = CGMutablePath()
        combined.addPath(strokes.copy(strokingWithWidth: 1.4, lineCap: .round, lineJoin: .round, miterLimit: 4))
        combined.addPath(fills)
        let k = min(r.width, r.height) / 16
        var t = CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: r.minX, ty: r.minY + 16 * k)
        guard let placed = combined.copy(using: &t) else { return }
        ctx.saveGState()
        ctx.addPath(placed)
        ctx.setFillColor(color)
        ctx.fillPath()
        ctx.restoreGState()
    }
}

/// The bar on one display, hidden until an all-in-one capture shows it: the floating surface
/// (the toast's), with the rendered buttons over it. Renders only when what it shows changes.
@MainActor
final class ModeBarLayer {
    let surface = SLCaptureSurfaceLayer(cornerRadius: ModeBarRenderer.cornerRadius)
    var layer: CALayer { surface.layer }
    private let buttons = CALayer()
    private(set) var look: ModeBarRenderer.Look?
    private(set) var layout: ModeBarLayout?

    init() {
        surface.layer.isHidden = true
        buttons.contentsGravity = .resize
        buttons.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
        surface.body.addSublayer(buttons)
    }

    /// Shows the bar for `look`, its bottom `bottom` points above the display's (`bounds`).
    func show(_ look: ModeBarRenderer.Look, bounds: CGRect, bottom: CGFloat, motion: Bool) {
        if look != self.look {
            let l = ModeBarRenderer.layout(look.state)
            buttons.contents = ModeBarRenderer.render(look)
            buttons.contentsScale = look.scale
            if look.dark != self.look?.dark || look.scale != self.look?.scale { surface.apply(dark: look.dark, scale: look.scale) }
            layout = l
            self.look = look
        }
        guard let layout else { return }
        let frame = ModeBarLayout.frame(size: layout.size, in: bounds, bottom: bottom)
        let appearing = surface.layer.isHidden
        // A new width (the timer's title) morphs as the toast does; coming up, it is placed at once.
        surface.setFrame(frame, morph: !appearing && motion)
        buttons.frame = CGRect(origin: .zero, size: frame.size)
        if appearing {
            surface.layer.isHidden = false
            surface.appear(motion: motion)
        }
    }

    func hide() {
        guard !surface.layer.isHidden else { return }
        surface.settle()
        surface.layer.isHidden = true
    }

    /// Drops the bitmap (an overlay run is over).
    func reset() {
        hide()
        buttons.contents = nil
        look = nil
        layout = nil
    }

    /// The item at `p` (display-local points), if the bar is up and `p` is on it.
    func item(at p: CGPoint) -> ModeBarItem? {
        guard contains(p), let layout else { return nil }
        let f = surface.frame
        return layout.item(at: CGPoint(x: p.x - f.minX, y: p.y - f.minY))
    }

    func contains(_ p: CGPoint) -> Bool { !surface.layer.isHidden && surface.frame.contains(p) }

    /// The buttons as they show, for VoiceOver (display-local points); nil while the bar is down.
    var accessibilityItems: ModeBarAccessibility.Snapshot? {
        guard !surface.layer.isHidden, let layout, let state = look?.state else { return nil }
        let o = surface.frame.origin
        return ModeBarAccessibility.Snapshot(state: state, items: layout.items.map { ($0.item, $0.frame.offsetBy(dx: o.x, dy: o.y)) })
    }
}
