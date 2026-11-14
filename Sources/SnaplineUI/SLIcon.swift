import AppKit

/// Snapline's icon set: vector paths drawn on a 20×20 design grid (y down), returned as
/// fill-only paths so they render crisply at any size. No SF Symbols, no bitmaps.
public enum SLIcon: CaseIterable, Sendable {
    case arrow, text, rectangle, freehand, oval, line, crop
    case copy, save, pin, drag, close, edit, gear, keyboard, upload
    case lineSolid, lineDashed, fillNone, fillTranslucent, fillOpaque
    case chevronDown, check, menuBar

    private static let grid: CGFloat = 20
    private static let stroke: CGFloat = 1.6

    /// The icon scaled into `rect` (centred, aspect kept), in y-up view coordinates.
    public func path(in rect: CGRect) -> CGPath {
        let (strokes, fills) = design()
        let combined = CGMutablePath()
        combined.addPath(strokes.copy(strokingWithWidth: Self.stroke, lineCap: .round, lineJoin: .round, miterLimit: 4))
        combined.addPath(fills)
        let s = min(rect.width, rect.height) / Self.grid
        let dx = rect.minX + (rect.width - Self.grid * s) / 2
        let dy = rect.minY + (rect.height - Self.grid * s) / 2
        // Flip the y-down design grid into y-up view space.
        var t = CGAffineTransform(a: s, b: 0, c: 0, d: -s, tx: dx, ty: dy + Self.grid * s)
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

    // MARK: Designs (20×20, y down)

    private func design() -> (strokes: CGMutablePath, fills: CGMutablePath) {
        let s = CGMutablePath(), f = CGMutablePath()
        func line(_ pts: [(CGFloat, CGFloat)]) {
            s.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
            for p in pts.dropFirst() { s.addLine(to: CGPoint(x: p.0, y: p.1)) }
        }
        func poly(_ pts: [(CGFloat, CGFloat)], into p: CGMutablePath) {
            p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
            for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
            p.closeSubpath()
        }
        func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, into p: CGMutablePath) {
            p.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r)
        }
        switch self {
        case .arrow:
            line([(4, 16), (13.2, 6.8)])
            poly([(16.5, 3.5), (8.8, 5.6), (14.4, 11.2)], into: f)
        case .text:
            line([(4.5, 4.5), (15.5, 4.5)]); line([(10, 4.5), (10, 16)])
        case .rectangle:
            rrect(3.5, 5, 13, 10, 1.5, into: s)
        case .freehand:
            s.move(to: CGPoint(x: 3, y: 13))
            s.addCurve(to: CGPoint(x: 10.5, y: 10), control1: CGPoint(x: 5, y: 3.5), control2: CGPoint(x: 8, y: 17.5))
            s.addCurve(to: CGPoint(x: 17, y: 7), control1: CGPoint(x: 13, y: 3), control2: CGPoint(x: 15, y: 14))
        case .oval:
            s.addEllipse(in: CGRect(x: 3.5, y: 4.5, width: 13, height: 11))
        case .line:
            line([(4, 16), (16, 4)])
        case .crop:
            line([(6, 2.5), (6, 14), (17.5, 14)]); line([(2.5, 6), (14, 6), (14, 17.5)])
        case .copy:
            rrect(7, 3, 10, 11, 2, into: s); rrect(3, 6.5, 10, 11, 2, into: s)
        case .save:
            line([(3.5, 12.5), (3.5, 16.5), (16.5, 16.5), (16.5, 12.5)])
            line([(10, 3.5), (10, 12.5)]); line([(6.5, 9), (10, 12.5), (13.5, 9)])
        case .upload:
            line([(3.5, 12.5), (3.5, 16.5), (16.5, 16.5), (16.5, 12.5)])
            line([(10, 12.5), (10, 3.5)]); line([(6.5, 7), (10, 3.5), (13.5, 7)])
        case .pin:
            s.addEllipse(in: CGRect(x: 6.5, y: 3, width: 7, height: 7))
            line([(10, 10), (10, 17)])
        case .drag:
            line([(10, 3), (10, 17)]); line([(3, 10), (17, 10)])
            line([(7.8, 5.2), (10, 3), (12.2, 5.2)]); line([(7.8, 14.8), (10, 17), (12.2, 14.8)])
            line([(5.2, 7.8), (3, 10), (5.2, 12.2)]); line([(14.8, 7.8), (17, 10), (14.8, 12.2)])
        case .close:
            line([(5.5, 5.5), (14.5, 14.5)]); line([(14.5, 5.5), (5.5, 14.5)])
        case .edit:
            line([(4, 16), (4.8, 12.6), (12.8, 4.6), (15.4, 7.2), (7.4, 15.2), (4, 16)])
        case .gear:
            s.addEllipse(in: CGRect(x: 4.5, y: 4.5, width: 11, height: 11))
            s.addEllipse(in: CGRect(x: 8, y: 8, width: 4, height: 4))
            for i in 0..<8 {
                let a = CGFloat(i) * .pi / 4
                line([(10 + cos(a) * 5.5, 10 + sin(a) * 5.5), (10 + cos(a) * 8, 10 + sin(a) * 8)])
            }
        case .keyboard:
            rrect(2.5, 5, 15, 10, 2, into: s)
            for (x, y) in [(5.5, 8), (8.5, 8), (11.5, 8), (14.5, 8)] as [(CGFloat, CGFloat)] {
                f.addEllipse(in: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6))
            }
            line([(6.5, 11.8), (13.5, 11.8)])
        case .lineSolid:
            line([(3, 10), (17, 10)])
        case .lineDashed:
            line([(3, 10), (5.5, 10)]); line([(8.75, 10), (11.25, 10)]); line([(14.5, 10), (17, 10)])
        case .fillNone:
            rrect(4, 4, 12, 12, 1.5, into: s)
        case .fillTranslucent:
            rrect(4, 4, 12, 12, 1.5, into: s)
            poly([(4.8, 4.8), (10, 4.8), (10, 15.2), (4.8, 15.2)], into: f)
        case .fillOpaque:
            rrect(3.2, 3.2, 13.6, 13.6, 2, into: f)
        case .chevronDown:
            line([(6, 8), (10, 12), (14, 8)])
        case .check:
            line([(5, 10.5), (8.5, 14), (15, 6)])
        case .menuBar:
            line([(3, 7), (3, 3), (7, 3)]); line([(13, 3), (17, 3), (17, 7)])
            line([(17, 13), (17, 17), (13, 17)]); line([(7, 17), (3, 17), (3, 13)])
            f.addEllipse(in: CGRect(x: 7.5, y: 7.5, width: 5, height: 5))
        }
        return (s, f)
    }
}
