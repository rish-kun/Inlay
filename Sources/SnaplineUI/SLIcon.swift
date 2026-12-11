import AppKit

/// Inlay's icon set: vector paths drawn on a 20×20 design grid (y down), returned as
/// fill-only paths so they render crisply at any size. No SF Symbols, no bitmaps.
public enum SLIcon: CaseIterable, Sendable {
    case select, arrow, text, rectangle, freehand, oval, line, crop
    case copy, save, pin, drag, document, close, edit, gear, keyboard, upload
    case lineSolid, lineDashed, fillNone, fillTranslucent, fillOpaque
    case chevronDown, chevronLeft, chevronUpDown, check, menuBar
    case ruler, backdrop, magnifier, addCapture, blur, highlighter, spotlight, counter, pasteImage, ocr
    case arrowCurved, arrowDouble, arrowHand, fillHandDrawn, textPlain, textBackground, textOutline
    case pixelate, erase, blurText, pixelateText, eraseText, shapeRect, shapeOval, randomize, reverse, unitsPx, unitsPt, advanced
    case more, returnKey
    /// The magnifier's options: lens shape, how a callout ties to its detail, and its finish.
    case lensCircle, lensRounded, connectorNone, connectorLines, connectorCone, finishRing, finishGlass
    /// Image ▸ Effects: a disc of halftone dots, full at one side and fading to nothing at the other.
    case effects
    /// Redact Sensitive Info: a line of text with one word blacked out, and a spark for "found for you".
    case redact
    /// Settings' Capture tab: a selection's corners round a crosshair.
    case capture
    /// The backgrounds' pictures: the desktop picture (a display on its stand), and photos from the web.
    case desktop, globe
    /// Status marks for toasts: solid badges with the glyph cut out, and a spinner's arc.
    case statusSuccess, statusInfo, statusWarning, statusError, spinner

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
        case .chevronLeft:
            line([(12, 5), (7, 10), (12, 15)])
        case .chevronUpDown:
            line([(6.5, 8), (10, 4.5), (13.5, 8)]); line([(6.5, 12), (10, 15.5), (13.5, 12)])
        case .check:
            line([(5, 10.5), (8.5, 14), (15, 6)])
        case .menuBar:
            // The app icon in one colour: four rounded crop corners, the L block, and the small
            // square in its notch. Laid out in pixels of the 18 pt status item (k = 20/18 grid
            // units each) so the outer edges land on whole pixels at 1x and 2x.
            let k: CGFloat = 20 / 18
            func px(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            let corner = CGMutablePath()
            for (x, y, dx, dy) in [(1.75, 1.75, 1.0, 1.0), (16.25, 1.75, -1, 1), (16.25, 16.25, -1, -1), (1.75, 16.25, 1, -1)]
                as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                corner.move(to: px(x, y + dy * 3.5))
                corner.addArc(tangent1End: px(x, y), tangent2End: px(x + dx * 3.5, y), radius: 1.2 * k)
                corner.addLine(to: px(x + dx * 3.5, y))
            }
            f.addPath(corner.copy(strokingWithWidth: 1.5 * k, lineCap: .round, lineJoin: .round, miterLimit: 4))
            // The L: 4…12 px with the quadrant past 8 px cut away; the square sits 2 px clear of it.
            let corners: [(CGFloat, CGFloat, CGFloat)] = [(12, 4, 1.4), (12, 8, 1.4), (8, 8, 0.8), (8, 12, 1.4), (4, 12, 1.4), (4, 4, 1.4)]
            f.move(to: px(5.4, 4))
            for (i, c) in corners.enumerated() {
                let next = corners[(i + 1) % corners.count]
                f.addArc(tangent1End: px(c.0, c.1), tangent2End: px(next.0, next.1), radius: c.2 * k)
            }
            f.closeSubpath()
            rrect(10 * k, 10 * k, 4 * k, 4 * k, 1.1 * k, into: f)
        case .ruler:
            // Shottr's ruler: "12" over a bracket with ticks.
            line([(2.5, 11), (2.5, 16.5), (17.5, 16.5), (17.5, 11)])
            line([(6.25, 16.5), (6.25, 14)]); line([(10, 16.5), (10, 12.5)]); line([(13.75, 16.5), (13.75, 14)])
            glyphs("12", size: 8, center: CGPoint(x: 10, y: 6), into: f)
        case .backdrop:
            rrect(2.5, 2.5, 15, 15, 3.5, into: s)
            rrect(6, 6.5, 8, 7, 1.5, into: s)
        case .magnifier:
            s.addEllipse(in: CGRect(x: 3, y: 3, width: 10.5, height: 10.5))
            line([(12, 12), (17, 17)])
            line([(8.25, 6), (8.25, 10.5)]); line([(6, 8.25), (10.5, 8.25)])
        case .addCapture:
            for (a, b) in [((3, 3), (6, 3)), ((8.5, 3), (11.5, 3)), ((14, 3), (17, 3)), ((17, 3), (17, 6)), ((17, 8.5), (17, 11.5)),
                           ((17, 14), (17, 17)), ((14, 17), (17, 17)), ((8.5, 17), (11.5, 17)), ((3, 17), (6, 17)),
                           ((3, 14), (3, 17)), ((3, 8.5), (3, 11.5)), ((3, 3), (3, 6))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                line([a, b])
            }
            line([(10, 7), (10, 13)]); line([(7, 10), (13, 10)])
        case .blur:
            // A drop: a point at the top joined by tangents to a circle.
            s.move(to: CGPoint(x: 10, y: 2.5))
            s.addLine(to: CGPoint(x: 14.33, y: 10))
            s.addArc(center: CGPoint(x: 10, y: 12.5), radius: 5, startAngle: -.pi / 6, endAngle: .pi * 7 / 6, clockwise: false)
            s.closeSubpath()
        case .highlighter:
            let m = CGMutablePath()
            m.addRoundedRect(in: CGRect(x: 7, y: 1.5, width: 6, height: 10), cornerWidth: 1, cornerHeight: 1)
            m.move(to: CGPoint(x: 7, y: 11.5)); m.addLine(to: CGPoint(x: 8.5, y: 15.5))
            m.addLine(to: CGPoint(x: 11.5, y: 15.5)); m.addLine(to: CGPoint(x: 13, y: 11.5))
            let t = CGAffineTransform(translationX: 11.5, y: 8).rotated(by: .pi / 4).translatedBy(x: -10, y: -8.5)
            s.addPath(m, transform: t)
            line([(2.5, 17.5), (8, 17.5)])
        case .spotlight:
            for i in 0..<4 {
                let a = CGFloat(i) * 4
                line([(3 + a, 2.5), (5 + a, 2.5)]); line([(3 + a, 17.5), (5 + a, 17.5)])
                line([(2.5, 3 + a), (2.5, 5 + a)]); line([(17.5, 3 + a), (17.5, 5 + a)])
            }
            s.addEllipse(in: CGRect(x: 6, y: 6, width: 8, height: 8))
        case .counter:
            s.addEllipse(in: CGRect(x: 2.75, y: 2.75, width: 14.5, height: 14.5))
            line([(8.4, 7.4), (10.4, 6), (10.4, 14)])
        case .pasteImage:
            rrect(2.5, 4, 15, 12, 2, into: s)
            line([(5, 13.5), (8.5, 9.5), (11, 12), (12.6, 10.5), (15, 13.5)])
            f.addEllipse(in: CGRect(x: 11.8, y: 6.2, width: 2.6, height: 2.6))
        case .ocr:
            line([(2.5, 6.5), (2.5, 2.5), (6.5, 2.5)]); line([(13.5, 2.5), (17.5, 2.5), (17.5, 6.5)])
            line([(17.5, 13.5), (17.5, 17.5), (13.5, 17.5)]); line([(6.5, 17.5), (2.5, 17.5), (2.5, 13.5)])
            glyphs("a", size: 11, center: CGPoint(x: 10, y: 9.6), into: f)
        case .arrowCurved:
            s.move(to: CGPoint(x: 4, y: 16.5))
            s.addQuadCurve(to: CGPoint(x: 12.5, y: 5.5), control: CGPoint(x: 4.5, y: 6))
            poly([(16.5, 5.5), (12, 2.8), (12, 8.2)], into: f)
        case .arrowDouble:
            line([(6.8, 13.2), (13.2, 6.8)])
            poly([(16.5, 3.5), (9.6, 5.4), (14.6, 10.4)], into: f)
            poly([(3.5, 16.5), (10.4, 14.6), (5.4, 9.6)], into: f)
        case .arrowHand:
            s.move(to: CGPoint(x: 4, y: 16))
            s.addCurve(to: CGPoint(x: 15, y: 5), control1: CGPoint(x: 9, y: 14), control2: CGPoint(x: 8.5, y: 9))
            line([(9.8, 4.8), (15, 5), (14.6, 10.2)])
        case .fillHandDrawn:
            line([(4, 4.6), (16.2, 4), (15.6, 16), (4.4, 15.6), (4, 4.6)])
            line([(4.8, 3.8), (15.4, 4.9), (16.1, 15.4), (3.8, 16.2)])
        case .textPlain:
            line([(5, 16), (10, 4), (15, 16)]); line([(7, 12), (13, 12)])
        case .textBackground:
            rrect(2.5, 3, 15, 14, 3, into: s)
            line([(6.5, 14), (10, 6), (13.5, 14)]); line([(7.9, 11), (12.1, 11)])
        case .textOutline:
            let a = CGMutablePath()
            a.move(to: CGPoint(x: 5, y: 16)); a.addLine(to: CGPoint(x: 10, y: 4)); a.addLine(to: CGPoint(x: 15, y: 16))
            a.move(to: CGPoint(x: 7, y: 12)); a.addLine(to: CGPoint(x: 13, y: 12))
            s.addPath(a.copy(strokingWithWidth: 3.2, lineCap: .round, lineJoin: .round, miterLimit: 4))
        case .pixelate:
            rrect(3, 3, 14, 14, 2, into: s)
            for y in 0..<3 { for x in 0..<3 where (x + y) % 2 == 0 {
                f.addRect(CGRect(x: 4.5 + CGFloat(x) * 3.7, y: 4.5 + CGFloat(y) * 3.7, width: 3.6, height: 3.6))
            } }
        case .erase:
            let m = CGMutablePath()
            m.addRoundedRect(in: CGRect(x: 4, y: 7, width: 12, height: 6.5), cornerWidth: 1.2, cornerHeight: 1.2)
            m.move(to: CGPoint(x: 9, y: 7)); m.addLine(to: CGPoint(x: 9, y: 13.5))
            let t = CGAffineTransform(translationX: 10, y: 9).rotated(by: -.pi / 4).translatedBy(x: -10, y: -10.25)
            s.addPath(m, transform: t)
            line([(3, 17.5), (17, 17.5)])
        case .blurText:
            // Lines of text with a small drop (the blur icon) over the middle word.
            line([(3, 4.5), (17, 4.5)]); line([(3, 10), (6, 10)]); line([(14, 10), (17, 10)]); line([(3, 15.5), (12, 15.5)])
            let d = CGMutablePath()
            d.move(to: CGPoint(x: 10, y: 2.5))
            d.addLine(to: CGPoint(x: 14.33, y: 10))
            d.addArc(center: CGPoint(x: 10, y: 12.5), radius: 5, startAngle: -.pi / 6, endAngle: .pi * 7 / 6, clockwise: false)
            d.closeSubpath()
            s.addPath(d, transform: CGAffineTransform(translationX: 10, y: 6.1).scaledBy(x: 0.5, y: 0.5).translatedBy(x: -10, y: -2.5))
        case .pixelateText:
            line([(3, 4.5), (17, 4.5)]); line([(3, 15.5), (12, 15.5)])
            for x in 0..<4 { f.addRect(CGRect(x: 3 + CGFloat(x) * 3.6, y: CGFloat(x % 2 == 0 ? 7.6 : 9.4), width: 3.4, height: 3.4)) }
        case .eraseText:
            line([(3, 4.5), (17, 4.5)]); line([(3, 10), (6.5, 10)]); line([(14, 10), (17, 10)]); line([(3, 15.5), (17, 15.5)])
            rrect(8, 7.5, 4.5, 5, 1, into: s)
        case .shapeRect:
            rrect(3.5, 5, 13, 10, 1.5, into: s)
        case .shapeOval:
            s.addEllipse(in: CGRect(x: 3, y: 5, width: 14, height: 10))
        case .randomize:
            rrect(3, 3, 14, 14, 3, into: s)
            for (x, y) in [(7, 7), (13, 7), (10, 10), (7, 13), (13, 13)] as [(CGFloat, CGFloat)] {
                f.addEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
            }
        case .reverse:
            line([(4, 7), (16, 7)]); line([(13, 4.5), (16, 7), (13, 9.5)])
            line([(16, 13), (4, 13)]); line([(7, 10.5), (4, 13), (7, 15.5)])
        case .advanced:
            // Three sliders.
            for (y, x) in [(5.0, 12.5), (10.0, 6.5), (15.0, 10.5)] as [(CGFloat, CGFloat)] {
                line([(3, y), (x - 2.2, y)]); line([(x + 2.2, y), (17, y)])
                s.addEllipse(in: CGRect(x: x - 2.2, y: y - 2.2, width: 4.4, height: 4.4))
            }
        case .unitsPx:
            glyphs("px", size: 12, center: CGPoint(x: 10, y: 9.5), into: f)
        case .unitsPt:
            glyphs("pt", size: 12, center: CGPoint(x: 10, y: 9.5), into: f)
        case .effects:
            s.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 15, height: 15))
            // A 4×4 screen of dots inside the ring, largest at the bottom left.
            for (i, x) in [5.6, 8.53, 11.47, 14.4].enumerated() {
                for (j, y) in [5.6, 8.53, 11.47, 14.4].enumerated() {
                    let t = CGFloat(i + 3 - j) / 6
                    let r = 1.45 * (1 - t) + 0.3 * t
                    guard hypot(x - 10, y - 10) + r <= 6.1 else { continue }
                    f.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
                }
            }
        case .lensCircle:
            s.addEllipse(in: CGRect(x: 3.5, y: 3.5, width: 13, height: 13))
        case .lensRounded:
            rrect(2.5, 5, 15, 10, 3, into: s)
        case .connectorNone, .connectorLines, .connectorCone:
            // A small detail at the lower left and its lens at the upper right.
            s.addEllipse(in: CGRect(x: 2.5, y: 12.5, width: 5, height: 5))
            s.addEllipse(in: CGRect(x: 9.5, y: 2.5, width: 8, height: 8))
            if self == .connectorLines { line([(3.2, 13.2), (10.4, 4.4)]); line([(6.8, 16.8), (15.6, 9.6)]) }
            if self == .connectorCone { poly([(3.6, 13.0), (10.6, 4.0), (16.0, 9.4), (7.0, 16.4)], into: f) }
        case .finishRing:
            s.addEllipse(in: CGRect(x: 3, y: 3, width: 14, height: 14))
            s.addEllipse(in: CGRect(x: 5.75, y: 5.75, width: 8.5, height: 8.5))
        case .finishGlass:
            s.addEllipse(in: CGRect(x: 3, y: 3, width: 14, height: 14))
            // A glint high on the glass.
            s.move(to: CGPoint(x: 10 + 4.5 * cos(.pi * 1.05), y: 10 + 4.5 * sin(.pi * 1.05)))
            s.addArc(center: CGPoint(x: 10, y: 10), radius: 4.5, startAngle: .pi * 1.05, endAngle: .pi * 1.45, clockwise: false)
        case .more:
            // "…": three dots.
            for x in [4.5, 10, 15.5] as [CGFloat] { f.addEllipse(in: CGRect(x: x - 1.5, y: 8.5, width: 3, height: 3)) }
        case .returnKey:
            // "↩": down from the top right, then left to an arrowhead.
            line([(16, 3.5), (16, 12), (4.5, 12)]); line([(8.5, 8), (4.5, 12), (8.5, 16)])
        case .desktop:
            rrect(2.5, 3.5, 15, 10.5, 2, into: s)
            line([(10, 14), (10, 16.5)]); line([(6.5, 16.5), (13.5, 16.5)])
        case .globe:
            s.addEllipse(in: CGRect(x: 2.75, y: 2.75, width: 14.5, height: 14.5))
            s.addEllipse(in: CGRect(x: 6.6, y: 2.75, width: 6.8, height: 14.5))
            line([(3, 10), (17, 10)])
        case .redact:
            line([(3, 4.5), (17, 4.5)]); line([(3, 15.5), (9.5, 15.5)])
            rrect(3, 8.2, 10.5, 3.6, 1.2, into: f)
            // A four-point spark: long arms, a pinched waist.
            let c = CGPoint(x: 15, y: 13.6), r: CGFloat = 3.4, w: CGFloat = 0.85
            poly([(c.x, c.y - r), (c.x + w, c.y - w), (c.x + r, c.y), (c.x + w, c.y + w),
                  (c.x, c.y + r), (c.x - w, c.y + w), (c.x - r, c.y), (c.x - w, c.y - w)], into: f)
        case .capture:
            line([(2.5, 7), (2.5, 2.5), (7, 2.5)]); line([(13, 2.5), (17.5, 2.5), (17.5, 7)])
            line([(17.5, 13), (17.5, 17.5), (13, 17.5)]); line([(7, 17.5), (2.5, 17.5), (2.5, 13)])
            line([(10, 6.5), (10, 13.5)]); line([(6.5, 10), (13.5, 10)])
        case .statusSuccess:
            let check = CGMutablePath()
            check.move(to: CGPoint(x: 6.3, y: 10.4)); check.addLine(to: CGPoint(x: 8.8, y: 12.9)); check.addLine(to: CGPoint(x: 13.8, y: 7.2))
            f.addPath(Self.badge(cut: check.copy(strokingWithWidth: 1.8, lineCap: .round, lineJoin: .round, miterLimit: 4)))
        case .statusInfo:
            f.addPath(Self.badge(cut: Self.mark(dotY: 6.4, stemFrom: 9.4, to: 13.8)))
        case .statusError:
            f.addPath(Self.badge(cut: Self.mark(dotY: 13.7, stemFrom: 6.1, to: 10.7)))
        case .statusWarning:
            // A triangle with rounded corners, "!" cut out.
            let a = CGPoint(x: 10, y: 2.2), b = CGPoint(x: 18.4, y: 16.8), c = CGPoint(x: 1.6, y: 16.8)
            let tri = CGMutablePath()
            tri.move(to: CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2))
            tri.addArc(tangent1End: a, tangent2End: b, radius: 2)
            tri.addArc(tangent1End: b, tangent2End: c, radius: 2)
            tri.addArc(tangent1End: c, tangent2End: a, radius: 2)
            tri.closeSubpath()
            f.addPath(tri.subtracting(Self.mark(dotY: 14.1, stemFrom: 7.4, to: 11.4)))
        case .spinner:
            // Three quarters of a ring; the layer showing it turns.
            let arc = CGMutablePath()
            arc.addArc(center: CGPoint(x: 10, y: 10), radius: 6.6, startAngle: 0, endAngle: .pi * 1.5, clockwise: false)
            f.addPath(arc.copy(strokingWithWidth: 1.8, lineCap: .round, lineJoin: .round, miterLimit: 4))
        }
        return (s, f)
    }

    /// A disc filling most of the grid with `cut` removed from it, so the surface behind shows through.
    private static func badge(cut: CGPath) -> CGPath {
        CGPath(ellipseIn: CGRect(x: 2, y: 2, width: 16, height: 16), transform: nil).subtracting(cut)
    }

    /// "i" or "!": a dot at `dotY` and a stem between `stemFrom` and `to`, on the grid's centre line.
    private static func mark(dotY: CGFloat, stemFrom: CGFloat, to: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 10, y: stemFrom)); p.addLine(to: CGPoint(x: 10, y: to))
        let m = CGMutablePath()
        m.addPath(p.copy(strokingWithWidth: 1.9, lineCap: .round, lineJoin: .round, miterLimit: 4))
        m.addEllipse(in: CGRect(x: 10 - 1.15, y: dotY - 1.15, width: 2.3, height: 2.3))
        return m
    }

    /// System-font glyph outlines (not SF Symbols) centred at `center` on the y-down grid.
    private func glyphs(_ string: String, size: CGFloat, center: CGPoint, into p: CGMutablePath) {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)!
        let attr = NSAttributedString(string: string, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let ctLine = CTLineCreateWithAttributedString(attr)
        let glyphPath = CGMutablePath()
        for run in (CTLineGetGlyphRuns(ctLine) as? [CTRun]) ?? [] {
            let n = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: n), positions = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: n), &positions)
            for i in 0..<n {
                guard let g = CTFontCreatePathForGlyph(font, glyphs[i], nil) else { continue }
                glyphPath.addPath(g, transform: CGAffineTransform(translationX: positions[i].x, y: positions[i].y))
            }
        }
        // Glyphs are y-up; flip into the y-down grid around the visual centre.
        let box = glyphPath.boundingBoxOfPath
        let t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: center.x - box.midX, ty: center.y + box.midY)
        p.addPath(glyphPath, transform: t)
    }
}
