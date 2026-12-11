import CoreGraphics

/// A device a screenshot is shown on: a laptop, a phone, a tablet, a desktop display or a browser
/// window, in a light or dark finish. Every device is drawn in code (`DeviceRenderer`), so it's
/// crisp at any size and costs nothing on disk; the names are generic on purpose.
public struct DeviceFrame: Codable, Hashable, Sendable {
    /// Stored by raw value, which is also the CLI's name.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case laptop, phone, tablet, display, browser

        public var title: String {
            switch self {
            case .laptop: "Laptop"
            case .phone: "Phone"
            case .tablet: "Tablet"
            case .display: "Display"
            case .browser: "Browser"
            }
        }
    }

    /// Light or dark: aluminium or a dark anodised finish on the devices, a light or dark title
    /// bar on the browser window.
    public enum Finish: String, Codable, Sendable, CaseIterable {
        case silver, black

        public func title(for kind: Kind) -> String {
            switch (self, kind) {
            case (.silver, .browser): "Light"
            case (.black, .browser): "Dark"
            case (.silver, _): "Silver"
            case (.black, _): "Black"
            }
        }
    }

    public var kind: Kind
    public var finish: Finish

    public init(_ kind: Kind, finish: Finish = .silver) {
        self.kind = kind
        self.finish = finish
    }
}

/// Where a device's parts are, in pixels, y down, the device's top-left at the origin.
public struct DeviceGeometry: Equatable, Sendable {
    public let kind: DeviceFrame.Kind
    /// A phone or tablet turned on its side (its top to the left).
    public let landscape: Bool
    /// The whole drawing: buttons, the laptop's base and the display's stand included.
    public let size: CGSize
    /// The screen, where the screenshot shows.
    public let screen: CGRect
    /// Pixels per design unit: millimetres for the devices, points for the browser window.
    public let unit: CGFloat
    /// The parts in the device's upright drawing (before turning a landscape one).
    let parts: DeviceParts

    /// Maps the upright drawing onto the landscape one: its top edge goes to the left.
    var rotation: CGAffineTransform {
        landscape ? CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: parts.size.width) : .identity
    }
}

/// The parts of a device in its upright drawing.
struct DeviceParts: Equatable, Sendable {
    var size: CGSize
    /// The phone or tablet body, the laptop's lid, the display, the window.
    var body: CGRect
    var bodyRadius: (top: CGFloat, bottom: CGFloat)
    /// The metal band round the black glass (zero for the browser window).
    var rim: CGFloat
    var screen: CGRect
    var screenRadius: (top: CGFloat, bottom: CGFloat)

    static func == (a: DeviceParts, b: DeviceParts) -> Bool {
        a.size == b.size && a.body == b.body && a.bodyRadius == b.bodyRadius && a.rim == b.rim && a.screen == b.screen
            && a.screenRadius == b.screenRadius
    }
}

public enum DeviceRenderer {
    // MARK: Geometry

    /// The screen's short side in design units, which sets the scale of everything else: real
    /// devices' sizes (a 6.1-inch phone, an 11-inch tablet, a 14-inch laptop, a 27-inch display).
    /// The browser window is measured in points instead (`unit` is the screenshot's scale).
    static func nominalShortSide(_ kind: DeviceFrame.Kind) -> CGFloat {
        switch kind {
        case .phone: 66
        case .tablet: 160
        case .laptop: 196
        case .display: 336
        case .browser: 1
        }
    }

    /// The screen's width over height, upright, that each device accepts: a screenshot of another
    /// shape gets bars (`screenSize`). Narrow enough that the device always looks like itself, wide
    /// enough that the usual screenshots of it (a phone's 9:19.5, a laptop's 16:10 or the notched
    /// one's taller screen, a tablet's 3:4) fill it exactly.
    public static func aspectRange(_ kind: DeviceFrame.Kind) -> ClosedRange<CGFloat> {
        switch kind {
        case .phone: 0.44...0.5
        case .tablet: 0.66...0.78
        case .laptop: 1.5...1.62
        case .display: 1.55...1.78
        case .browser: 0.25...6
        }
    }

    /// Phones and tablets turn on their side for a landscape screenshot.
    public static func rotates(_ kind: DeviceFrame.Kind) -> Bool { kind == .phone || kind == .tablet }

    /// The screen that shows `content` (pixels) whole: as large as it, grown along one side to the
    /// nearest shape the device accepts, and whether the device turns on its side for it.
    public static func screenSize(for kind: DeviceFrame.Kind, content: CGSize) -> (size: CGSize, landscape: Bool) {
        let landscape = rotates(kind) && content.width > content.height
        let range = aspectRange(kind)
        // In the device's own orientation.
        let lo = landscape ? 1 / range.upperBound : range.lowerBound, hi = landscape ? 1 / range.lowerBound : range.upperBound
        var s = CGSize(width: max(content.width, 1), height: max(content.height, 1))
        let a = s.width / s.height
        if a < lo { s.width = (s.height * lo).rounded(.up) } else if a > hi { s.height = (s.width / hi).rounded(.up) }
        return (s, landscape)
    }

    /// The device round a screen of `screen` pixels (in the final orientation). `pointScale` is the
    /// browser window's pixels per point (nil: as for a 1280-point-wide window, at least 1).
    public static func geometry(_ kind: DeviceFrame.Kind, screen: CGSize, landscape: Bool = false, pointScale: CGFloat? = nil) -> DeviceGeometry {
        let landscape = landscape && rotates(kind)
        let upright = landscape ? CGSize(width: screen.height, height: screen.width) : screen
        let unit: CGFloat
        if kind == .browser {
            unit = pointScale ?? max(1, upright.width / 1280)
        } else {
            unit = min(upright.width, upright.height) / nominalShortSide(kind)
        }
        let p = parts(kind, screen: upright, u: unit)
        let size = landscape ? CGSize(width: p.size.height, height: p.size.width) : p.size
        let t: CGAffineTransform = landscape ? CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: p.size.width) : .identity
        return DeviceGeometry(kind: kind, landscape: landscape, size: size, screen: p.screen.applying(t), unit: unit, parts: p)
    }

    /// The parts round an upright screen of `s` pixels, `u` pixels per design unit.
    static func parts(_ kind: DeviceFrame.Kind, screen s: CGSize, u: CGFloat) -> DeviceParts {
        switch kind {
        case .phone:
            // A titanium band, a thin black border, concentric rounded corners; the buttons stand
            // proud of the band on both sides.
            let rim = 1.05 * u, inset = rim + 1.9 * u, button = 0.6 * u
            let body = CGRect(x: button, y: 0, width: s.width + 2 * inset, height: s.height + 2 * inset)
            let sr = min(9.4 * u, s.width / 2), br = sr + inset
            return DeviceParts(size: CGSize(width: body.width + 2 * button, height: body.height), body: body, bodyRadius: (br, br), rim: rim,
                               screen: CGRect(x: body.minX + inset, y: body.minY + inset, width: s.width, height: s.height), screenRadius: (sr, sr))
        case .tablet:
            // Even bezels; the top button stands proud of the top edge, the volume buttons of the right.
            let rim = 0.9 * u, inset = rim + 7.4 * u, button = 0.45 * u
            let body = CGRect(x: 0, y: button, width: s.width + 2 * inset, height: s.height + 2 * inset)
            let sr = min(4.4 * u, s.width / 2), br = sr + inset
            return DeviceParts(size: CGSize(width: body.width + button, height: body.height + button), body: body, bodyRadius: (br, br), rim: rim,
                               screen: CGRect(x: body.minX + inset, y: body.minY + inset, width: s.width, height: s.height), screenRadius: (sr, sr))
        case .laptop:
            // The lid (thin bezels, a deeper one at the bottom), then the hinge and the front of the
            // base, which is wider than the lid as it's nearer the eye.
            let rim = 0.9 * u, side = rim + 4.6 * u, top = rim + 5.6 * u, bottom = rim + 8.6 * u
            let lidW = s.width + 2 * side, lidH = s.height + top + bottom
            let baseW = (lidW * 1.115).rounded(), extra = ((baseW - lidW) / 2).rounded()
            let body = CGRect(x: extra, y: 0, width: lidW, height: lidH)
            return DeviceParts(size: CGSize(width: baseW, height: lidH + laptopHinge(u) + laptopBase(u)), body: body,
                               bodyRadius: (10.5 * u, 2.5 * u), rim: rim,
                               screen: CGRect(x: body.minX + side, y: top, width: s.width, height: s.height), screenRadius: (3.8 * u, 0.6 * u))
        case .display:
            // Even bezels; a neck and a flat foot below.
            let rim = 1.6 * u, inset = rim + 12.4 * u
            let body = CGRect(x: 0, y: 0, width: s.width + 2 * inset, height: s.height + 2 * inset)
            let stand = displayStand(body)
            return DeviceParts(size: CGSize(width: body.width, height: stand.foot.maxY), body: body, bodyRadius: (10 * u, 10 * u), rim: rim,
                               screen: CGRect(x: body.minX + inset, y: body.minY + inset, width: s.width, height: s.height), screenRadius: (1.4 * u, 1.4 * u))
        case .browser:
            let bar = browserBar(u), r = 10 * u
            let body = CGRect(x: 0, y: 0, width: s.width, height: s.height + bar)
            return DeviceParts(size: body.size, body: body, bodyRadius: (r, r), rim: 0,
                               screen: CGRect(x: 0, y: bar, width: s.width, height: s.height), screenRadius: (0, r))
        }
    }

    static func laptopHinge(_ u: CGFloat) -> CGFloat { 1.7 * u }
    static func laptopBase(_ u: CGFloat) -> CGFloat { 7.6 * u }
    static func browserBar(_ u: CGFloat) -> CGFloat { 52 * u }

    /// The display's neck (behind the display, showing below it) and foot.
    static func displayStand(_ body: CGRect) -> (neck: CGRect, foot: CGRect) {
        let neckW = body.width * 0.15, neckH = body.width * 0.15, footW = body.width * 0.34, footH = body.width * 0.022
        // It starts just inside the display's lower edge (the band covers the join), never behind the screen.
        let neck = CGRect(x: body.midX - neckW / 2, y: body.maxY - body.width * 0.004, width: neckW, height: body.width * 0.004 + neckH)
        return (neck, CGRect(x: body.midX - footW / 2, y: neck.maxY - footH * 0.3, width: footW, height: footH))
    }

    /// The device's outline (the shape its shadow takes), in its final orientation.
    public static func silhouette(_ g: DeviceGeometry) -> CGPath {
        let p = g.parts, path = CGMutablePath()
        path.addPath(smoothRect(p.body, top: p.bodyRadius.top, bottom: p.bodyRadius.bottom))
        switch g.kind {
        case .laptop:
            path.addPath(laptopBasePath(p, u: g.unit))
        case .display:
            let stand = displayStand(p.body)
            path.addRect(stand.neck)
            path.addPath(smoothRect(stand.foot, top: stand.foot.height / 2, bottom: stand.foot.height / 2))
        default:
            break
        }
        var t = g.rotation
        return path.copy(using: &t) ?? path
    }

    /// The screen's outline, in its final orientation: the shape a screenshot shows through.
    public static func screenPath(_ g: DeviceGeometry, inset: CGFloat = 0) -> CGPath {
        let p = g.parts
        var t = g.rotation
        let path = smoothRect(p.screen.insetBy(dx: inset, dy: inset), top: max(0, p.screenRadius.top - inset), bottom: max(0, p.screenRadius.bottom - inset))
        return path.copy(using: &t) ?? path
    }

    // MARK: Drawing

    /// Draws the device over its screen into a y-down context whose user space is pixels, the
    /// device's top-left at the origin: everything but the screen, then the camera cut-outs and a
    /// faint sheen on the glass over it. Draw the screenshot into `g.screen` first: the bezel's
    /// opening is `pixel` smaller than the screen all round, so no seam of background shows
    /// between the two, and its rounded corners cover the screenshot's square ones.
    public static func drawFront(_ g: DeviceGeometry, finish: DeviceFrame.Finish, pixel: CGFloat = 1, in ctx: CGContext) {
        let p = g.parts, u = g.unit, pal = DevicePalette(finish)
        ctx.saveGState()
        ctx.concatenate(g.rotation)
        let hole = smoothRect(p.screen.insetBy(dx: pixel * 0.75, dy: pixel * 0.75), top: max(0, p.screenRadius.top - pixel * 0.75),
                              bottom: max(0, p.screenRadius.bottom - pixel * 0.75))
        switch g.kind {
        case .phone: drawPhone(p, u: u, pal: pal, hole: hole, pixel: pixel, ctx: ctx)
        case .tablet: drawTablet(p, u: u, pal: pal, hole: hole, pixel: pixel, ctx: ctx)
        case .laptop: drawLaptop(p, u: u, pal: pal, hole: hole, pixel: pixel, ctx: ctx)
        case .display: drawDisplay(p, u: u, pal: pal, hole: hole, pixel: pixel, ctx: ctx)
        case .browser: drawBrowser(p, u: u, finish: finish, hole: hole, pixel: pixel, ctx: ctx)
        }
        ctx.restoreGState()
        if g.kind != .browser { drawSheen(g, ctx: ctx) }
    }

    /// The metal body with the glass's opening cut out, the glass with the screen's.
    private static func drawLid(_ p: DeviceParts, pal: DevicePalette, hole: CGPath, pixel: CGFloat, ctx: CGContext, metalAcross: Bool) {
        let body = smoothRect(p.body, top: p.bodyRadius.top, bottom: p.bodyRadius.bottom)
        let glassRect = p.body.insetBy(dx: p.rim, dy: p.rim)
        let glass = smoothRect(glassRect, top: max(0, p.bodyRadius.top - p.rim), bottom: max(0, p.bodyRadius.bottom - p.rim))
        // The band: a brushed-metal gradient with bright edges where the curve catches the light.
        let band = CGMutablePath()
        band.addPath(body)
        band.addPath(glass)
        let b = p.body
        let (start, end) = metalAcross ? (CGPoint(x: b.minX, y: b.midY), CGPoint(x: b.maxX, y: b.midY)) : (CGPoint(x: b.midX, y: b.minY), CGPoint(x: b.midX, y: b.maxY))
        fill(band, evenOdd: true, ctx: ctx) {
            ctx.drawLinearGradient(gradient([(0, pal.metalDark), (0.025, pal.metalLight), (0.09, pal.metal), (0.91, pal.metal),
                                             (0.975, pal.metalLight), (1, pal.metalDark)]), start: start, end: end, options: [])
        }
        // A bright line just inside the outer edge (the chamfer) and a dark one at it, which keeps the
        // device's outline on a background of its own colour.
        stroke(smoothRect(b.insetBy(dx: pixel * 1.5, dy: pixel * 1.5), top: p.bodyRadius.top - pixel * 1.5, bottom: p.bodyRadius.bottom - pixel * 1.5),
               color: pal.chamfer, width: max(pixel, p.rim * 0.16), ctx: ctx)
        stroke(smoothRect(b.insetBy(dx: pixel * 0.5, dy: pixel * 0.5), top: p.bodyRadius.top, bottom: p.bodyRadius.bottom),
               color: pal.outline, width: pixel, ctx: ctx)
        // The black glass, with the screen showing through.
        let face = CGMutablePath()
        face.addPath(glass)
        face.addPath(hole)
        ctx.addPath(face)
        ctx.setFillColor(pal.glass)
        ctx.fillPath(using: .evenOdd)
        // The glass's edge where it meets the band.
        stroke(smoothRect(glassRect.insetBy(dx: pixel * 0.5, dy: pixel * 0.5), top: max(0, p.bodyRadius.top - p.rim), bottom: max(0, p.bodyRadius.bottom - p.rim)),
               color: pal.glassEdge, width: pixel, ctx: ctx)
    }

    private static func drawPhone(_ p: DeviceParts, u: CGFloat, pal: DevicePalette, hole: CGPath, pixel: CGFloat, ctx: CGContext) {
        let b = p.body, h = b.height
        // Buttons first: the body covers their inner half.
        let w = 1.3 * u
        let left: [(CGFloat, CGFloat)] = [(0.165, 0.045), (0.245, 0.072), (0.335, 0.072)]
        for (y, len) in left { drawButton(CGRect(x: b.minX - 0.6 * u, y: b.minY + h * y, width: w, height: h * len), pal: pal, ctx: ctx) }
        drawButton(CGRect(x: b.maxX + 0.6 * u - w, y: b.minY + h * 0.265, width: w, height: h * 0.105), pal: pal, ctx: ctx)
        drawLid(p, pal: pal, hole: hole, pixel: pixel, ctx: ctx, metalAcross: true)
        // The camera island: a black pill at the top of the screen, a lens at its right.
        let s = p.screen
        let pill = CGRect(x: s.midX - s.width * 0.16, y: s.minY + s.width * 0.028, width: s.width * 0.32, height: s.width * 0.094)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil))
        ctx.setFillColor(CGColor(srgbRed: 0.01, green: 0.01, blue: 0.012, alpha: 1))
        ctx.fillPath()
        drawLens(center: CGPoint(x: pill.maxX - pill.height * 0.55, y: pill.midY), radius: pill.height * 0.27, ctx: ctx)
    }

    private static func drawTablet(_ p: DeviceParts, u: CGFloat, pal: DevicePalette, hole: CGPath, pixel: CGFloat, ctx: CGContext) {
        let b = p.body, w = 1.1 * u
        drawButton(CGRect(x: b.maxX - b.width * 0.2, y: b.minY - 0.45 * u, width: b.width * 0.085, height: w), pal: pal, ctx: ctx)
        for y in [0.07, 0.135] as [CGFloat] {
            drawButton(CGRect(x: b.maxX + 0.45 * u - w, y: b.minY + b.height * y, width: w, height: b.height * 0.05), pal: pal, ctx: ctx)
        }
        drawLid(p, pal: pal, hole: hole, pixel: pixel, ctx: ctx, metalAcross: true)
        // The front camera sits in the long edge's bezel: the top, held landscape.
        let inset = p.screen.minX - b.minX
        drawLens(center: CGPoint(x: b.maxX - inset / 2 - p.rim / 2, y: b.midY), radius: 1.1 * u, ctx: ctx)
    }

    private static func drawLaptop(_ p: DeviceParts, u: CGFloat, pal: DevicePalette, hole: CGPath, pixel: CGFloat, ctx: CGContext) {
        drawLid(p, pal: pal, hole: hole, pixel: pixel, ctx: ctx, metalAcross: false)
        // The camera notch hangs from the top bezel into the screen.
        let s = p.screen
        let nw = s.width * 0.105, nh = s.height * 0.037, r = nh * 0.38
        let notch = CGMutablePath()
        let n = CGRect(x: s.midX - nw / 2, y: s.minY - pixel * 2, width: nw, height: nh + pixel * 2)
        notch.move(to: CGPoint(x: n.minX - r * 0.6, y: n.minY))
        // A small flare where it leaves the bezel, then rounded lower corners.
        notch.addQuadCurve(to: CGPoint(x: n.minX, y: n.minY + r * 0.6), control: CGPoint(x: n.minX, y: n.minY))
        notch.addLine(to: CGPoint(x: n.minX, y: n.maxY - r))
        notch.addQuadCurve(to: CGPoint(x: n.minX + r, y: n.maxY), control: CGPoint(x: n.minX, y: n.maxY))
        notch.addLine(to: CGPoint(x: n.maxX - r, y: n.maxY))
        notch.addQuadCurve(to: CGPoint(x: n.maxX, y: n.maxY - r), control: CGPoint(x: n.maxX, y: n.maxY))
        notch.addLine(to: CGPoint(x: n.maxX, y: n.minY + r * 0.6))
        notch.addQuadCurve(to: CGPoint(x: n.maxX + r * 0.6, y: n.minY), control: CGPoint(x: n.maxX, y: n.minY))
        notch.closeSubpath()
        ctx.addPath(notch)
        ctx.setFillColor(pal.glass)
        ctx.fillPath()
        drawLens(center: CGPoint(x: s.midX, y: s.minY + nh * 0.48), radius: nh * 0.2, ctx: ctx)

        // The hinge: a dark band across most of the lid's width.
        let lid = p.body, hinge = CGRect(x: lid.minX + lid.width * 0.035, y: lid.maxY - pixel, width: lid.width * 0.93, height: laptopHinge(u) + pixel * 2)
        fill(CGPath(rect: hinge, transform: nil), evenOdd: false, ctx: ctx) {
            ctx.drawLinearGradient(gradient([(0, pal.hingeTop), (1, pal.hingeBottom)]), start: CGPoint(x: 0, y: hinge.minY), end: CGPoint(x: 0, y: hinge.maxY), options: [])
        }
        // The base's front: a thin lit top edge, the face darkening downward, rounded feet ends.
        let base = laptopBasePath(p, u: u), box = base.boundingBox
        fill(base, evenOdd: false, ctx: ctx) {
            ctx.drawLinearGradient(gradient([(0, pal.baseTop), (0.16, pal.baseTop), (0.24, pal.baseFace), (0.82, pal.baseFaceLow), (1, pal.baseEdge)]),
                                   start: CGPoint(x: 0, y: box.minY), end: CGPoint(x: 0, y: box.maxY), options: [])
            // Ends fall away from the light.
            ctx.drawLinearGradient(gradient([(0, pal.shade), (0.06, pal.clear), (0.94, pal.clear), (1, pal.shade)]),
                                   start: CGPoint(x: box.minX, y: 0), end: CGPoint(x: box.maxX, y: 0), options: [])
        }
        // The thumb scoop: a shallow recess in the middle of the front edge, in its own shadow.
        let sw = lid.width * 0.15, sd = box.height * 0.42
        let scoop = CGMutablePath()
        scoop.move(to: CGPoint(x: box.midX - sw / 2 - sd, y: box.minY))
        scoop.addCurve(to: CGPoint(x: box.midX - sw / 2 + sd * 0.4, y: box.minY + sd), control1: CGPoint(x: box.midX - sw / 2, y: box.minY),
                       control2: CGPoint(x: box.midX - sw / 2 - sd * 0.3, y: box.minY + sd))
        scoop.addLine(to: CGPoint(x: box.midX + sw / 2 - sd * 0.4, y: box.minY + sd))
        scoop.addCurve(to: CGPoint(x: box.midX + sw / 2 + sd, y: box.minY), control1: CGPoint(x: box.midX + sw / 2 + sd * 0.3, y: box.minY + sd),
                       control2: CGPoint(x: box.midX + sw / 2, y: box.minY))
        scoop.closeSubpath()
        fill(scoop, evenOdd: false, ctx: ctx) {
            ctx.drawLinearGradient(gradient([(0, pal.scoopTop), (1, pal.scoopBottom)]), start: CGPoint(x: 0, y: box.minY), end: CGPoint(x: 0, y: box.minY + sd), options: [])
        }
        stroke(base, color: pal.outline, width: pixel, ctx: ctx)
    }

    /// The laptop base's front face: straight along the top, the ends rounding under like the feet.
    static func laptopBasePath(_ p: DeviceParts, u: CGFloat) -> CGPath {
        let top = p.body.maxY + laptopHinge(u), h = laptopBase(u)
        let r = CGRect(x: 0, y: top, width: p.size.width, height: h)
        let rx = r.width * 0.035, ry = h * 0.85, t = 0.6 * u
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r.minX + t, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX - t, y: r.minY))
        path.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + t), control: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - ry))
        path.addCurve(to: CGPoint(x: r.maxX - rx, y: r.maxY), control1: CGPoint(x: r.maxX, y: r.maxY - ry * 0.35), control2: CGPoint(x: r.maxX - rx * 0.45, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX + rx, y: r.maxY))
        path.addCurve(to: CGPoint(x: r.minX, y: r.maxY - ry), control1: CGPoint(x: r.minX + rx * 0.45, y: r.maxY), control2: CGPoint(x: r.minX, y: r.maxY - ry * 0.35))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + t))
        path.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        path.closeSubpath()
        return path
    }

    private static func drawDisplay(_ p: DeviceParts, u: CGFloat, pal: DevicePalette, hole: CGPath, pixel: CGFloat, ctx: CGContext) {
        let stand = displayStand(p.body)
        // The neck, darker where the display shades it.
        let neck = stand.neck
        fill(CGPath(rect: neck, transform: nil), evenOdd: false, ctx: ctx) {
            ctx.drawLinearGradient(gradient([(0, pal.metalDark), (0.08, pal.metalLight), (0.5, pal.metal), (0.92, pal.metalLight), (1, pal.metalDark)]),
                                   start: CGPoint(x: neck.minX, y: 0), end: CGPoint(x: neck.maxX, y: 0), options: [])
            let top = p.body.maxY
            ctx.drawLinearGradient(gradient([(0, pal.shadeDeep), (1, pal.clear)]), start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: top + neck.width * 0.5), options: [])
        }
        let foot = smoothRect(stand.foot, top: stand.foot.height * 0.3, bottom: stand.foot.height / 2), f = stand.foot
        fill(foot, evenOdd: false, ctx: ctx) {
            ctx.drawLinearGradient(gradient([(0, pal.baseTop), (0.3, pal.baseFace), (1, pal.baseEdge)]), start: CGPoint(x: 0, y: f.minY), end: CGPoint(x: 0, y: f.maxY), options: [])
        }
        stroke(foot, color: pal.outline, width: pixel, ctx: ctx)
        drawLid(p, pal: pal, hole: hole, pixel: pixel, ctx: ctx, metalAcross: false)
    }

    private static func drawBrowser(_ p: DeviceParts, u: CGFloat, finish: DeviceFrame.Finish, hole: CGPath, pixel: CGFloat, ctx: CGContext) {
        let dark = finish == .black
        let b = p.body, bar = CGRect(x: b.minX, y: b.minY, width: b.width, height: p.screen.minY - b.minY)
        let window = smoothRect(b, top: p.bodyRadius.top, bottom: p.bodyRadius.bottom)
        // The window's frame round the page (only its rounded lower corners show past it), and the bar.
        let frame = CGMutablePath()
        frame.addPath(window)
        frame.addPath(hole)
        ctx.addPath(frame)
        ctx.setFillColor(dark ? srgb(0x2B2B2D) : srgb(0xFFFFFF))
        ctx.fillPath(using: .evenOdd)
        ctx.saveGState()
        ctx.addPath(window)
        ctx.clip()
        ctx.clip(to: bar)
        ctx.drawLinearGradient(gradient(dark ? [(0, srgb(0x3A3A3C)), (1, srgb(0x323234))] : [(0, srgb(0xF7F7F7)), (1, srgb(0xEDEDED))]),
                               start: CGPoint(x: 0, y: bar.minY), end: CGPoint(x: 0, y: bar.maxY), options: [])
        ctx.restoreGState()
        ctx.setFillColor(dark ? srgb(0x161618) : srgb(0xD6D6D6))
        ctx.fill(CGRect(x: bar.minX, y: bar.maxY - max(pixel, 0.5 * u), width: bar.width, height: max(pixel, 0.5 * u)))
        // Close, minimise and zoom.
        let lights = [srgb(0xFF5F57), srgb(0xFEBC2E), srgb(0x28C840)]
        for (i, c) in lights.enumerated() {
            let center = CGPoint(x: bar.minX + 20 * u + CGFloat(i) * 20 * u, y: bar.midY)
            let dot = CGRect(x: center.x - 6 * u, y: center.y - 6 * u, width: 12 * u, height: 12 * u)
            ctx.setFillColor(c)
            ctx.fillEllipse(in: dot)
            ctx.setStrokeColor(CGColor(gray: 0, alpha: dark ? 0.25 : 0.12))
            ctx.setLineWidth(max(pixel, 0.5 * u))
            ctx.strokeEllipse(in: dot.insetBy(dx: 0.25 * u, dy: 0.25 * u))
        }
        // The address field, centred, with a lock and a line of grey where the address would read.
        let fieldW = min(b.width * 0.46, 620 * u), field = CGRect(x: b.midX - fieldW / 2, y: bar.midY - 15 * u, width: fieldW, height: 30 * u)
        if field.minX > bar.minX + 84 * u {
            ctx.addPath(CGPath(roundedRect: field, cornerWidth: 8 * u, cornerHeight: 8 * u, transform: nil))
            ctx.setFillColor(dark ? srgb(0x252527) : srgb(0xE3E3E5))
            ctx.fillPath()
            let ink = dark ? CGColor(gray: 1, alpha: 0.32) : CGColor(gray: 0, alpha: 0.26)
            let lineW = min(fieldW * 0.34, 210 * u), lock = CGRect(x: field.midX - lineW / 2 - 16 * u, y: field.midY - 4 * u, width: 8 * u, height: 7 * u)
            ctx.setFillColor(ink)
            ctx.addPath(CGPath(roundedRect: lock, cornerWidth: 1.5 * u, cornerHeight: 1.5 * u, transform: nil))
            ctx.fillPath()
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.3 * u)
            ctx.addArc(center: CGPoint(x: lock.midX, y: lock.minY), radius: 2.6 * u, startAngle: .pi, endAngle: 0, clockwise: false)
            ctx.strokePath()
            ctx.addPath(CGPath(roundedRect: CGRect(x: field.midX - lineW / 2, y: field.midY - 3 * u, width: lineW, height: 6 * u),
                               cornerWidth: 3 * u, cornerHeight: 3 * u, transform: nil))
            ctx.fillPath()
        }
        // A hairline round the window: dark on a light one, and a light inner one on a dark one.
        stroke(smoothRect(b.insetBy(dx: pixel * 0.5, dy: pixel * 0.5), top: p.bodyRadius.top, bottom: p.bodyRadius.bottom),
               color: CGColor(gray: 0, alpha: dark ? 0.6 : 0.16), width: pixel, ctx: ctx)
        if dark {
            stroke(smoothRect(b.insetBy(dx: pixel * 1.5, dy: pixel * 1.5), top: p.bodyRadius.top - pixel, bottom: p.bodyRadius.bottom - pixel),
                   color: CGColor(gray: 1, alpha: 0.1), width: pixel, ctx: ctx)
        }
    }

    /// A side button: a short metal bar, lit along its middle.
    private static func drawButton(_ r: CGRect, pal: DevicePalette, ctx: CGContext) {
        let path = CGPath(roundedRect: r, cornerWidth: min(r.width, r.height) / 2, cornerHeight: min(r.width, r.height) / 2, transform: nil)
        let across = r.height > r.width
        fill(path, evenOdd: false, ctx: ctx) {
            ctx.drawLinearGradient(gradient([(0, pal.metalDark), (0.45, pal.metalLight), (1, pal.metalDark)]),
                                   start: across ? CGPoint(x: r.minX, y: r.midY) : CGPoint(x: r.midX, y: r.minY),
                                   end: across ? CGPoint(x: r.maxX, y: r.midY) : CGPoint(x: r.midX, y: r.maxY), options: [])
        }
    }

    /// A camera lens: near-black glass with a faint blue-violet glint.
    private static func drawLens(center c: CGPoint, radius r: CGFloat, ctx: CGContext) {
        let rect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        ctx.setFillColor(srgb(0x0B0C12))
        ctx.fillEllipse(in: rect)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        ctx.drawRadialGradient(gradient([(0, CGColor(srgbRed: 0.25, green: 0.3, blue: 0.5, alpha: 0.75)), (1, CGColor(srgbRed: 0.1, green: 0.1, blue: 0.2, alpha: 0))]),
                               startCenter: CGPoint(x: c.x - r * 0.3, y: c.y - r * 0.3), startRadius: 0,
                               endCenter: CGPoint(x: c.x - r * 0.3, y: c.y - r * 0.3), endRadius: r * 0.75, options: [])
        ctx.restoreGState()
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.07))
        ctx.setLineWidth(r * 0.18)
        ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.09, dy: r * 0.09))
    }

    /// Light falling across the glass from the top left: a barely-there sheen that tells glass
    /// from a flat picture, fading out before the middle.
    private static func drawSheen(_ g: DeviceGeometry, ctx: CGContext) {
        let s = g.screen
        ctx.saveGState()
        ctx.addPath(screenPath(g))
        ctx.clip()
        ctx.setBlendMode(.screen)
        ctx.drawLinearGradient(gradient([(0, CGColor(gray: 1, alpha: 0.06)), (0.55, CGColor(gray: 1, alpha: 0))]),
                               start: CGPoint(x: s.minX, y: s.minY), end: CGPoint(x: s.minX + s.width * 0.6, y: s.minY + s.height * 0.9), options: [])
        ctx.restoreGState()
    }

    // MARK: Shadows

    /// The device's shadow: its silhouette blurred by `blur` pixels at `opacity`, `offset` down,
    /// computed at a fraction of the size (a shadow has no fine detail) and returned with the rect
    /// (in the device's space) to draw it into, upright.
    public static func shadowImage(_ g: DeviceGeometry, blur: CGFloat, opacity: CGFloat, offset: CGFloat) -> (image: CGImage, rect: CGRect)? {
        SoftShadow.image(silhouette(g), blur: blur, opacity: opacity, offset: CGSize(width: 0, height: offset))
    }

    // MARK: Helpers

    /// A rounded rect with continuous ("squircle") corners, `top` for the upper two, `bottom` for
    /// the lower: the corner's curve starts further along each edge and eases in, as on the real
    /// devices, rather than a circular arc's abrupt start.
    public static func smoothRect(_ r: CGRect, top: CGFloat, bottom: CGFloat) -> CGPath {
        let limit = min(r.width, r.height) / 2
        // How far along each edge a corner reaches, and where its control points sit (from the corner).
        let reach: CGFloat = 1.28, handle: CGFloat = 0.42
        let et = min(top * reach, limit), eb = min(bottom * reach, limit)
        let ht = et * handle / reach * 1.0, hb = eb * handle / reach * 1.0
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.minX + et, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - et, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + et), control1: CGPoint(x: r.maxX - ht, y: r.minY), control2: CGPoint(x: r.maxX, y: r.minY + ht))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - eb))
        p.addCurve(to: CGPoint(x: r.maxX - eb, y: r.maxY), control1: CGPoint(x: r.maxX, y: r.maxY - hb), control2: CGPoint(x: r.maxX - hb, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + eb, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.minX, y: r.maxY - eb), control1: CGPoint(x: r.minX + hb, y: r.maxY), control2: CGPoint(x: r.minX, y: r.maxY - hb))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + et))
        p.addCurve(to: CGPoint(x: r.minX + et, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY + ht), control2: CGPoint(x: r.minX + ht, y: r.minY))
        p.closeSubpath()
        return p
    }

    private static func fill(_ path: CGPath, evenOdd: Bool, ctx: CGContext, _ paint: () -> Void) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip(using: evenOdd ? .evenOdd : .winding)
        paint()
        ctx.restoreGState()
    }

    private static func stroke(_ path: CGPath, color: CGColor, width: CGFloat, ctx: CGContext) {
        ctx.addPath(path)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.strokePath()
    }

    static func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    }
}

func srgb(_ v: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: alpha)
}

/// A finish's colours.
struct DevicePalette {
    var metal, metalLight, metalDark, chamfer, outline: CGColor
    var glass, glassEdge: CGColor
    var hingeTop, hingeBottom: CGColor
    var baseTop, baseFace, baseFaceLow, baseEdge, scoopTop, scoopBottom: CGColor
    var shade, shadeDeep, clear: CGColor

    init(_ finish: DeviceFrame.Finish) {
        glass = srgb(0x08080A)
        glassEdge = CGColor(gray: 1, alpha: 0.08)
        clear = CGColor(gray: 0, alpha: 0)
        switch finish {
        case .silver:
            metal = srgb(0xD3D5D8); metalLight = srgb(0xF4F5F7); metalDark = srgb(0x9EA1A6)
            chamfer = CGColor(gray: 1, alpha: 0.7); outline = CGColor(gray: 0, alpha: 0.28)
            hingeTop = srgb(0x2C2D30); hingeBottom = srgb(0x55575B)
            baseTop = srgb(0xF2F3F5); baseFace = srgb(0xD9DBDE); baseFaceLow = srgb(0xB9BCC1); baseEdge = srgb(0x8F9297)
            scoopTop = srgb(0x9DA0A5); scoopBottom = srgb(0xC9CCD0)
            shade = CGColor(gray: 0, alpha: 0.16); shadeDeep = CGColor(gray: 0, alpha: 0.35)
        case .black:
            metal = srgb(0x2D2E32); metalLight = srgb(0x55575C); metalDark = srgb(0x151618)
            chamfer = CGColor(gray: 1, alpha: 0.22); outline = CGColor(gray: 0, alpha: 0.55)
            hingeTop = srgb(0x0E0E10); hingeBottom = srgb(0x2A2B2E)
            baseTop = srgb(0x5C5E63); baseFace = srgb(0x35363A); baseFaceLow = srgb(0x232427); baseEdge = srgb(0x111113)
            scoopTop = srgb(0x161719); scoopBottom = srgb(0x2C2D31)
            shade = CGColor(gray: 0, alpha: 0.3); shadeDeep = CGColor(gray: 0, alpha: 0.5)
        }
    }
}
