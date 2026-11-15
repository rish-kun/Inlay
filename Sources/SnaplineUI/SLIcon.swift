import AppKit

/// Snapline's icon set: vector paths drawn on a 20×20 design grid (y down), returned as
/// fill-only paths so they render crisply at any size. No SF Symbols, no bitmaps.
public enum SLIcon: CaseIterable, Sendable {
    case select, arrow, text, rectangle, freehand, oval, line, crop
    case copy, save, pin, drag, document, close, edit, gear, keyboard, upload
    case lineSolid, lineDashed, fillNone, fillTranslucent, fillOpaque
    case chevronDown, chevronUpDown, check, menuBar

    private static let grid: CGFloat = 20
    private static let stroke: CGFloat = 1.5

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
        case .select:
            poly([(4, 2.5), (4, 14.2), (7, 11.5), (9.2, 16.2), (11.1, 15.3), (8.9, 10.7), (12.9, 10.5)], into: s)
            line([(15.5, 13), (15.5, 18)]); line([(13, 15.5), (18, 15.5)])
        case .arrow:
            line([(4, 16), (13.2, 6.8)])
            poly([(16.5, 3.5), (8.8, 5.6), (14.4, 11.2)], into: f)
        case .text:
            line([(4.5, 4.5), (15.5, 4.5)]); line([(10, 4.5), (10, 16)])
        case .rectangle:
            rrect(3.5, 5, 13, 10, 1.5, into: s)
        case .freehand, .edit:
            poly([(3.5, 16.5), (4.4, 12.8), (13, 4.2), (15.8, 7), (7.2, 15.6)], into: s)
            line([(11.3, 5.9), (14.1, 8.7)])
        case .oval:
            s.addEllipse(in: CGRect(x: 3.2, y: 3.2, width: 13.6, height: 13.6))
        case .line:
            line([(4, 16), (16, 4)])
        case .crop:
            line([(6, 2.5), (6, 14), (17.5, 14)]); line([(2.5, 6), (14, 6), (14, 17.5)])
        case .copy:
            rrect(7, 3, 10, 11, 2, into: s); rrect(3, 6.5, 10, 11, 2, into: s)
        case .save:
            rrect(3.5, 3.5, 13, 13, 3, into: s)
            line([(7, 16.5), (7, 12.2), (13, 12.2), (13, 16.5)])
        case .upload:
            line([(3.5, 12.5), (3.5, 16.5), (16.5, 16.5), (16.5, 12.5)])
            line([(10, 12.5), (10, 3.5)]); line([(6.5, 7), (10, 3.5), (13.5, 7)])
        case .pin:
            // A push-pin tilted 45° with the needle to the lower left.
            let pin = CGMutablePath()
            pin.move(to: CGPoint(x: 6.5, y: 2.5)); pin.addLine(to: CGPoint(x: 13.5, y: 2.5))
            pin.move(to: CGPoint(x: 8, y: 2.5)); pin.addLine(to: CGPoint(x: 8, y: 7.5))
            pin.addLine(to: CGPoint(x: 5, y: 11)); pin.addLine(to: CGPoint(x: 15, y: 11))
            pin.addLine(to: CGPoint(x: 12, y: 7.5)); pin.addLine(to: CGPoint(x: 12, y: 2.5))
            pin.move(to: CGPoint(x: 10, y: 11)); pin.addLine(to: CGPoint(x: 10, y: 17.5))
            let t = CGAffineTransform(translationX: 8.5, y: 11.5).rotated(by: .pi / 4).translatedBy(x: -10, y: -10.5)
            s.addPath(pin, transform: t)
        case .drag:
            line([(10, 3), (10, 17)]); line([(3, 10), (17, 10)])
            line([(7.8, 5.2), (10, 3), (12.2, 5.2)]); line([(7.8, 14.8), (10, 17), (12.2, 14.8)])
            line([(5.2, 7.8), (3, 10), (5.2, 12.2)]); line([(14.8, 7.8), (17, 10), (14.8, 12.2)])
        case .close:
            line([(5.5, 5.5), (14.5, 14.5)]); line([(14.5, 5.5), (5.5, 14.5)])
        case .document:
            line([(5.5, 2.5), (11.5, 2.5), (14.5, 5.5), (14.5, 17.5), (5.5, 17.5), (5.5, 2.5)])
            line([(11.5, 2.5), (11.5, 5.5), (14.5, 5.5)])
        case .gear:
            var pts: [(CGFloat, CGFloat)] = []
            for i in 0..<8 {
                let c = CGFloat(i) * .pi / 4
                for (deg, r) in [(-17.0, 6.0), (-9.0, 8.3), (9.0, 8.3), (17.0, 6.0)] as [(CGFloat, CGFloat)] {
                    let a = c + deg * .pi / 180
                    pts.append((10 + cos(a) * r, 10 + sin(a) * r))
                }
            }
            poly(pts, into: s)
            s.addEllipse(in: CGRect(x: 7.3, y: 7.3, width: 5.4, height: 5.4))
        case .keyboard:
            // Shottr's hotkeys tab: a key cap with the Option symbol.
            rrect(2.5, 3.5, 15, 13, 2.5, into: s)
            line([(5.8, 7.8), (8.2, 7.8), (11.6, 12.4), (14.2, 12.4)]); line([(11.4, 7.8), (14.2, 7.8)])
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
        case .chevronUpDown:
            line([(6.5, 8), (10, 4.5), (13.5, 8)]); line([(6.5, 12), (10, 15.5), (13.5, 12)])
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
