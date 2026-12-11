import AppKit
import SnaplineUI

/// The recording controls' icons, drawn like `SLIcon` (a 20×20 grid, y down, filled paths) so they
/// sit beside the kit's own: record, pause, play, stop, trim and show in Finder.
public enum RecordingGlyph: Sendable, CaseIterable {
    case record, pause, play, stop, trim, reveal

    public func path(in rect: CGRect) -> CGPath {
        let s = CGMutablePath(), f = CGMutablePath()
        func line(_ pts: [(CGFloat, CGFloat)]) {
            s.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
            for p in pts.dropFirst() { s.addLine(to: CGPoint(x: p.0, y: p.1)) }
        }
        switch self {
        case .record:
            // A ring round a dot: the menu bar's "recording" mark and the Record mode.
            s.addEllipse(in: CGRect(x: 2.75, y: 2.75, width: 14.5, height: 14.5))
            f.addEllipse(in: CGRect(x: 6.2, y: 6.2, width: 7.6, height: 7.6))
        case .pause:
            f.addRoundedRect(in: CGRect(x: 5, y: 4, width: 3.4, height: 12), cornerWidth: 1.1, cornerHeight: 1.1)
            f.addRoundedRect(in: CGRect(x: 11.6, y: 4, width: 3.4, height: 12), cornerWidth: 1.1, cornerHeight: 1.1)
        case .play:
            let tri = CGMutablePath()
            tri.move(to: CGPoint(x: 6, y: 3.8))
            tri.addLine(to: CGPoint(x: 16, y: 10))
            tri.addLine(to: CGPoint(x: 6, y: 16.2))
            tri.closeSubpath()
            f.addPath(tri.copy(strokingWithWidth: 1.6, lineCap: .round, lineJoin: .round, miterLimit: 4))
            f.addPath(tri)
        case .stop:
            f.addRoundedRect(in: CGRect(x: 4.5, y: 4.5, width: 11, height: 11), cornerWidth: 2.4, cornerHeight: 2.4)
        case .trim:
            // A clip held between two trim handles, as a timeline shows it.
            s.addRoundedRect(in: CGRect(x: 2.75, y: 6.75, width: 14.5, height: 6.5), cornerWidth: 1.6, cornerHeight: 1.6)
            f.addRoundedRect(in: CGRect(x: 5, y: 3.5, width: 2.4, height: 13), cornerWidth: 1.2, cornerHeight: 1.2)
            f.addRoundedRect(in: CGRect(x: 12.6, y: 3.5, width: 2.4, height: 13), cornerWidth: 1.2, cornerHeight: 1.2)
        case .reveal:
            // A folder.
            line([(2.75, 15.5), (2.75, 4.75), (7.5, 4.75), (9.2, 6.6), (17.25, 6.6), (17.25, 15.5), (2.75, 15.5)])
            line([(2.75, 9.2), (17.25, 9.2)])
        }
        let combined = CGMutablePath()
        combined.addPath(s.copy(strokingWithWidth: 1.5, lineCap: .round, lineJoin: .round, miterLimit: 4))
        combined.addPath(f)
        let k = min(rect.width, rect.height) / 20
        var t = CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: rect.midX - 10 * k, ty: rect.midY + 10 * k)
        return combined.copy(using: &t) ?? combined
    }

    public func draw(in rect: CGRect, color: NSColor, context ctx: CGContext) {
        ctx.saveGState()
        ctx.addPath(path(in: rect))
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    public func image(pointSize: CGFloat, color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: pointSize, height: pointSize), flipped: false) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            self.draw(in: r, color: color, context: ctx)
            return true
        }
    }
}

/// A square icon button for either glyph set: clear until hovered, as `SLIconButton`.
public final class RecordingButton: SLControl {
    public enum Icon: Sendable, Equatable {
        case glyph(RecordingGlyph)
        case kit(SLIcon)
    }

    public var icon: Icon { didSet { needsDisplay = true } }
    public var tint: NSColor? { didSet { needsDisplay = true } }
    public var side: CGFloat
    public var iconSide: CGFloat
    /// The hover and press fills (the card is dark in both appearances, so it brings its own).
    public var hoverFill: NSColor?
    public var pressFill: NSColor?
    /// Rounded like the surface it sits on.
    public var cornerRadius: CGFloat = SLTheme.cornerRadius

    public init(_ icon: Icon, label: String, side: CGFloat = 26, iconSide: CGFloat = 18) {
        self.icon = icon
        self.side = side
        self.iconSide = iconSide
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        toolTip = label
        setAccessibilityLabel(label)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }
    public override var accessibilityKind: NSAccessibility.Role? { .button }

    public override func draw(_ dirtyRect: NSRect) {
        let fill: NSColor? = !isEnabled ? nil : isPressed ? (pressFill ?? SLTheme.controlPressed) : isHovered ? (hoverFill ?? SLTheme.controlHover) : nil
        if let fill {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let color = (tint ?? SLTheme.label).withAlphaComponent(isEnabled ? 1 : 0.35)
        let r = CGRect(x: bounds.midX - iconSide / 2, y: bounds.midY - iconSide / 2, width: iconSide, height: iconSide)
        switch icon {
        case .glyph(let g): g.draw(in: r, color: color, context: ctx)
        case .kit(let k): k.draw(in: r, color: color, context: ctx)
        }
    }
}
