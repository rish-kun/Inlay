import CoreGraphics
import Imaging

/// Screenshots shown on devices, arranged together in one picture: a laptop with a phone in front
/// of its corner, phones side by side or stepping down, a laptop with a tablet and a phone, one
/// device rising from the bottom edge… Inputs are pictures, devices, a preset and a background;
/// the output is one image (deterministic, within `maxPixels`) and where each screen landed.
///
/// Devices keep their real proportions to one another (a phone beside a laptop is phone-sized) and
/// are laid out in millimetres, then drawn at the density that shows the sharpest screenshot
/// without enlarging any.
public struct DeviceScene: Sendable {
    public struct Shot: Sendable {
        public var image: CGImage
        public var device: DeviceFrame
        public var fit: Fit
        public var pose: Pose
        /// Drawn over the device without clipping, through the same tilt and perspective: an
        /// annotation that reaches past the screen (a loupe, a lifted card). `rect` is in `image`'s
        /// pixels and may extend past it.
        public var overlay: Overlay?
        /// The browser window's pixels per point in `image` (nil: guessed from its width).
        public var pointScale: CGFloat?

        public init(image: CGImage, device: DeviceFrame, fit: Fit = .fill, pose: Pose = Pose(), overlay: Overlay? = nil, pointScale: CGFloat? = nil) {
            self.image = image
            self.device = device
            self.fit = fit
            self.pose = pose
            self.overlay = overlay
            self.pointScale = pointScale
        }
    }

    public struct Overlay: @unchecked Sendable {
        public var image: CGImage
        public var rect: CGRect
        public init(image: CGImage, rect: CGRect) { self.image = image; self.rect = rect }
    }

    /// How a picture fills its screen.
    public enum Fit: String, Sendable, CaseIterable {
        /// Covers the screen; a picture taller than it keeps its top (a long page reads from the top).
        case fill
        /// Shown whole, on bars of its own edge colour.
        case fit
    }

    /// A device's tilt and nudge, on top of where the preset puts it.
    public struct Pose: Hashable, Sendable {
        /// Degrees, clockwise.
        public var tilt: CGFloat
        public var perspective: Perspective
        /// Relative to the device's real size.
        public var scale: CGFloat
        /// Fractions of the device's own width and height (y down).
        public var offset: CGPoint

        public init(tilt: CGFloat = 0, perspective: Perspective = .none, scale: CGFloat = 1, offset: CGPoint = .zero) {
            self.tilt = tilt
            self.perspective = perspective
            self.scale = scale
            self.offset = offset
        }
    }

    /// A subtle 3D turn: the named side recedes.
    public enum Perspective: String, Sendable, CaseIterable { case none, left, right, back }

    public enum Preset: String, Sendable, CaseIterable {
        /// Picks from the devices given (`resolved`).
        case auto
        case single
        /// The largest device, with the next in front of its lower right corner (and a third at the left).
        case laptopPhone = "laptop-phone"
        /// A tablet with a phone in front of its lower right corner.
        case tabletPhone = "tablet-phone"
        /// A laptop or display, a tablet in front at the left and a phone at the right.
        case laptopTabletPhone = "laptop-tablet-phone"
        case sideBySide = "side-by-side"
        /// Each device a step lower and further right than the one before, in front of it.
        case staircase
        /// Large, rising from the bottom edge, which crops them.
        case rise
    }

    /// What's behind the devices. `.image` and `.custom` let a photo or a treated picture drop in.
    public enum Background: Sendable {
        case transparent
        case fill(Backdrop.Fill)
        /// Scaled to cover the canvas.
        case image(CGImage)
        /// Draws into a y-down context the canvas's size (pixels).
        case custom(@Sendable (CGContext, CGSize) -> Void)
    }

    public var shots: [Shot]
    public var preset: Preset
    public var background: Background
    /// The canvas's width over height (nil: hugging the devices; 4:5 or wider for `rise`).
    public var aspect: CGFloat?
    /// Room round the devices, as a fraction of their larger extent.
    public var padding: CGFloat
    /// 0…1.
    public var shadow: Double
    /// The output's width in pixels (nil: as sharp as the screenshots allow, at least 2400 on the long side).
    public var width: Int?
    public var maxPixels: CGFloat

    public init(shots: [Shot], preset: Preset = .auto, background: Background = .fill(Backdrop.gradientPresets[5]), aspect: CGFloat? = nil,
                padding: CGFloat = 0.08, shadow: Double = 0.6, width: Int? = nil, maxPixels: CGFloat = EditorDocument.maxOutputPixels) {
        self.shots = shots
        self.preset = preset
        self.background = background
        self.aspect = aspect
        self.padding = padding
        self.shadow = shadow
        self.width = width
        self.maxPixels = maxPixels
    }

    // MARK: Layout

    /// Where one device landed.
    public struct Placement: Sendable {
        public let shot: Int
        public let device: DeviceFrame
        public let geometry: DeviceGeometry
        /// Device space (the geometry's pixels) to the canvas.
        public let transform: CGAffineTransform
        public let perspective: Perspective
        /// The device's bounds in the canvas.
        public let frame: CGRect
        /// The screen's corners in the canvas: top-left, top-right, bottom-right, bottom-left.
        public let screenCorners: [CGPoint]
        public var screenBounds: CGRect { Self.bounds(screenCorners) }

        static func bounds(_ pts: [CGPoint]) -> CGRect {
            let xs = pts.map(\.x), ys = pts.map(\.y)
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return .null }
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }

    public struct Layout: Sendable {
        public let canvas: CGSize
        /// Back to front.
        public let placements: [Placement]
        /// Output pixels per millimetre.
        public let pixelsPerMM: CGFloat
    }

    /// The browser window's points, in millimetres: a 1280-point window about as wide as a laptop's screen.
    static let mmPerPoint: CGFloat = 0.234

    /// `preset`, or for `.auto` the one that suits `kinds`.
    public static func resolved(_ preset: Preset, kinds: [DeviceFrame.Kind]) -> Preset {
        guard preset == .auto else { return preset }
        let big = kinds.contains(.laptop) || kinds.contains(.display)
        switch kinds.count {
        case 0, 1: return .single
        case 2:
            if big { return .laptopPhone }
            if kinds.contains(.tablet), kinds.contains(.phone) { return .tabletPhone }
            return .sideBySide
        default:
            if big, kinds.contains(.tablet), kinds.contains(.phone), kinds.count == 3 { return .laptopTabletPhone }
            return .sideBySide
        }
    }

    /// One device in millimetres, before it's placed.
    private struct Item {
        var kind: DeviceFrame.Kind
        var landscape: Bool
        /// The screen, millimetres.
        var screen: CGSize
        /// The whole device, millimetres.
        var size: CGSize
        var pose: Pose
        /// The geometry's units per millimetre at a density of one pixel per millimetre (1, or the browser's points).
        var pointsPerMM: CGFloat
        /// The shot's overlay (annotations reaching past the screen), millimetres from the device's
        /// centre, before its tilt; nil without one.
        var overlay: CGRect? = nil
    }

    private func items() -> [Item] {
        shots.map { shot in
            let kind = shot.device.kind
            let (screenPx, landscape) = DeviceRenderer.screenSize(for: kind, content: CGSize(width: shot.image.width, height: shot.image.height))
            let g = DeviceRenderer.geometry(kind, screen: screenPx, landscape: landscape, pointScale: shot.pointScale)
            // Millimetres per pixel of this screenshot at its native density.
            let mmPerPx = kind == .browser ? Self.mmPerPoint / g.unit : 1 / g.unit
            let k = mmPerPx * max(shot.pose.scale, 0.05)
            let overlay = shot.overlay.map { o -> CGRect in
                let r = overlayRect(o, shot: shot, g: g)
                return CGRect(x: (r.minX - g.size.width / 2) * k, y: (r.minY - g.size.height / 2) * k, width: r.width * k, height: r.height * k)
            }
            return Item(kind: kind, landscape: landscape, screen: CGSize(width: screenPx.width * k, height: screenPx.height * k),
                        size: CGSize(width: g.size.width * k, height: g.size.height * k), pose: shot.pose,
                        pointsPerMM: kind == .browser ? 1 / Self.mmPerPoint : 1, overlay: overlay)
        }
    }

    /// The canvas and every device's place, from the pictures' sizes alone.
    public func layout() -> Layout {
        var items = items()
        guard !items.isEmpty else { return Layout(canvas: CGSize(width: 1, height: 1), placements: [], pixelsPerMM: 1) }
        let preset = Self.resolved(preset, kinds: items.map(\.kind))
        // Centres in millimetres (y down; the main device's bottom on y = 0), and drawing order.
        var (centres, order) = Self.arrange(items.map(\.size), kinds: items.map(\.kind), preset: preset)
        for i in items.indices {
            centres[i].x += items[i].pose.offset.x * items[i].size.width
            centres[i].y += items[i].pose.offset.y * items[i].size.height
        }
        /// The device's bounds after its tilt; `overlay` adds its annotations reaching past it.
        func box(_ i: Int, overlay: Bool = false) -> CGRect {
            let s = items[i].size
            var rect = CGRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height)
            if overlay, let o = items[i].overlay { rect = rect.union(o) }
            let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                           CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
            let r = CGAffineTransform(rotationAngle: items[i].pose.tilt * .pi / 180)
            return Placement.bounds(corners.map { $0.applying(r) }).offsetBy(dx: centres[i].x, dy: centres[i].y)
        }
        // Rising devices are cropped by the bottom edge anyway: they frame the devices alone. The
        // other presets keep every annotation reaching past a device (a callout beside it) in the picture.
        var extent = items.indices.map { box($0, overlay: preset != .rise) }.reduce(CGRect.null) { $0.union($1) }
        var canvas: CGRect
        if preset == .rise {
            // As tall as the devices; their top a seventh of the way down, so the bottom edge crops them.
            let h = extent.height, top = h * 0.14
            let wanted = aspect ?? max(0.8, extent.width / 0.8 / h)
            var w = h * wanted
            if extent.width > w * 0.84 {
                // Too wide for the aspect asked for: smaller devices, top kept.
                let s = w * 0.84 / extent.width
                for i in items.indices {
                    items[i].size.width *= s; items[i].size.height *= s; items[i].screen.width *= s; items[i].screen.height *= s
                    centres[i] = CGPoint(x: extent.midX + (centres[i].x - extent.midX) * s, y: extent.minY + (centres[i].y - extent.minY) * s)
                }
                extent = items.indices.map { box($0) }.reduce(CGRect.null) { $0.union($1) }
                w = h * wanted
            }
            canvas = CGRect(x: extent.midX - w / 2, y: extent.minY - top, width: w, height: h)
        } else {
            let pad = padding * max(extent.width, extent.height)
            canvas = extent.insetBy(dx: -pad, dy: -pad)
            canvas.size.height += pad * 0.25   // the shadows fall downward
            if let aspect, aspect > 0 {
                if canvas.width / canvas.height < aspect {
                    let w = canvas.height * aspect
                    canvas = canvas.insetBy(dx: (canvas.width - w) / 2, dy: 0)
                } else {
                    let h = canvas.width / aspect
                    canvas = canvas.insetBy(dx: 0, dy: (canvas.height - h) / 2)
                }
            }
        }
        // The density: the least that shows each screenshot at its own resolution (none enlarged),
        // raised to a usable size, within the pixel budget.
        let longMM = max(canvas.width, canvas.height)
        var ppm: CGFloat
        if let width, width > 0 {
            ppm = CGFloat(width) / canvas.width
        } else {
            ppm = zip(shots, items).map { shot, item in CGFloat(max(shot.image.width, shot.image.height)) / max(item.screen.width, item.screen.height) }.min() ?? 10
            ppm = min(max(ppm, 2400 / longMM), 8000 / longMM)
        }
        ppm = min(ppm, (maxPixels / (canvas.width * canvas.height)).squareRoot())
        let size = CGSize(width: max(1, (canvas.width * ppm).rounded()), height: max(1, (canvas.height * ppm).rounded()))
        ppm = size.width / canvas.width

        let placements: [Placement] = order.map { i in
            let item = items[i]
            let screen = CGSize(width: (item.screen.width * ppm).rounded(), height: (item.screen.height * ppm).rounded())
            let g = DeviceRenderer.geometry(item.kind, screen: screen, landscape: item.landscape,
                                            pointScale: item.kind == .browser ? ppm * Self.mmPerPoint : nil)
            let centre = CGPoint(x: (centres[i].x - canvas.minX) * ppm, y: (centres[i].y - canvas.minY) * ppm)
            let t = CGAffineTransform(translationX: -g.size.width / 2, y: -g.size.height / 2)
                .concatenating(CGAffineTransform(rotationAngle: item.pose.tilt * .pi / 180))
                .concatenating(CGAffineTransform(translationX: centre.x, y: centre.y))
            let warp = Self.perspectiveCorners(g.size, item.pose.perspective)
            let local = [CGPoint(x: g.screen.minX, y: g.screen.minY), CGPoint(x: g.screen.maxX, y: g.screen.minY),
                         CGPoint(x: g.screen.maxX, y: g.screen.maxY), CGPoint(x: g.screen.minX, y: g.screen.maxY)]
            let deviceCorners = [CGPoint.zero, CGPoint(x: g.size.width, y: 0), CGPoint(x: g.size.width, y: g.size.height), CGPoint(x: 0, y: g.size.height)]
            func warped(_ p: CGPoint) -> CGPoint { warp.map { Self.bilinear(p, size: g.size, corners: $0) } ?? p }
            return Placement(shot: i, device: shots[i].device, geometry: g, transform: t, perspective: item.pose.perspective,
                             frame: Placement.bounds(deviceCorners.map { warped($0).applying(t) }),
                             screenCorners: local.map { warped($0).applying(t) })
        }
        return Layout(canvas: size, placements: placements, pixelsPerMM: ppm)
    }

    /// Each device's centre (millimetres, y down, the main device's bottom at 0) and the order to draw them in.
    static func arrange(_ sizes: [CGSize], kinds: [DeviceFrame.Kind], preset: Preset) -> (centres: [CGPoint], order: [Int]) {
        let n = sizes.count
        var centres = [CGPoint](repeating: .zero, count: n)
        func place(_ i: Int, midX: CGFloat, bottom: CGFloat) { centres[i] = CGPoint(x: midX, y: bottom - sizes[i].height / 2) }
        func row(gap: CGFloat) -> [Int] {
            // Devices stand on one line; a browser window floats, centred on the tallest device.
            let tallest = (0..<n).filter { kinds[$0] != .browser }.map { sizes[$0].height }.max() ?? 0
            var x: CGFloat = 0
            for i in 0..<n {
                place(i, midX: x + sizes[i].width / 2, bottom: kinds[i] == .browser && tallest > 0 ? (sizes[i].height - tallest) / 2 : 0)
                x += sizes[i].width + gap
            }
            return Array(0..<n)
        }
        let meanWidth = sizes.map(\.width).reduce(0, +) / CGFloat(max(n, 1))
        switch preset {
        case .auto, .single, .sideBySide:
            // (Single: one device; any others in a row after it.) The order first: `row` places them.
            let order = row(gap: meanWidth * 0.14)
            return (centres, order)
        case .rise:
            let order = row(gap: meanWidth * 0.08)
            return (centres, order)
        case .staircase:
            let w = sizes.map(\.width).max() ?? 0, h = sizes.map(\.height).max() ?? 0
            for i in 0..<n { place(i, midX: CGFloat(i) * w * 0.62, bottom: CGFloat(i) * h * 0.11) }
            return (centres, Array(0..<n))
        case .laptopPhone, .tabletPhone, .laptopTabletPhone:
            // The largest device is the hero; the others stand in front of its lower corners.
            let hero = (0..<n).max { sizes[$0].width * sizes[$0].height < sizes[$1].width * sizes[$1].height } ?? 0
            let hs = sizes[hero]
            place(hero, midX: 0, bottom: 0)
            var rest = (0..<n).filter { $0 != hero }
            var order = [hero]
            // With three, the tablet goes left and the phone right; with two, the other goes right.
            var right: Int?, left: Int?
            if preset == .laptopTabletPhone || rest.count >= 2 {
                left = rest.first { kinds[$0] == .tablet } ?? rest.first
                rest.removeAll { $0 == left }
                right = rest.first { kinds[$0] == .phone } ?? rest.first
                rest.removeAll { $0 == right }
            } else {
                right = rest.first
                rest.removeAll { $0 == right }
            }
            let reach: CGFloat = preset == .tabletPhone ? 0.1 : 0.03, drop: CGFloat = preset == .tabletPhone ? 0.05 : 0.04
            if let left {
                place(left, midX: -hs.width / 2 - hs.width * 0.12 + sizes[left].width / 2, bottom: hs.height * 0.04)
                order.append(left)
            }
            if let right {
                place(right, midX: hs.width / 2 + hs.width * reach - sizes[right].width / 2, bottom: hs.height * drop)
                order.append(right)
            }
            // Any more in a row to the right.
            var x = hs.width / 2 + hs.width * 0.2
            for i in rest {
                place(i, midX: x + sizes[i].width / 2, bottom: 0)
                x += sizes[i].width * 1.14
                order.append(i)
            }
            return (centres, order)
        }
    }

    /// The device's corners after a perspective turn (top-left, top-right, bottom-right, bottom-left), or nil for none.
    static func perspectiveCorners(_ s: CGSize, _ p: Perspective) -> [CGPoint]? {
        let w = s.width, h = s.height
        switch p {
        case .none: return nil
        case .left: return [CGPoint(x: w * 0.04, y: h * 0.06), CGPoint(x: w, y: 0), CGPoint(x: w, y: h), CGPoint(x: w * 0.04, y: h * 0.94)]
        case .right: return [CGPoint(x: 0, y: 0), CGPoint(x: w * 0.96, y: h * 0.06), CGPoint(x: w * 0.96, y: h * 0.94), CGPoint(x: 0, y: h)]
        case .back: return [CGPoint(x: w * 0.07, y: h * 0.04), CGPoint(x: w * 0.93, y: h * 0.04), CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]
        }
    }

    /// `p` in a rect of `size` carried to the quad `corners` (close to the true perspective for a subtle turn).
    static func bilinear(_ p: CGPoint, size: CGSize, corners c: [CGPoint]) -> CGPoint {
        let u = p.x / max(size.width, 1), v = p.y / max(size.height, 1)
        func mix(_ k: KeyPath<CGPoint, CGFloat>) -> CGFloat {
            (1 - u) * (1 - v) * c[0][keyPath: k] + u * (1 - v) * c[1][keyPath: k] + u * v * c[2][keyPath: k] + (1 - u) * v * c[3][keyPath: k]
        }
        return CGPoint(x: mix(\.x), y: mix(\.y))
    }

    // MARK: Drawing

    /// The picture, and where everything went; nil for no shots or past the pixel budget.
    public func render() -> (image: CGImage, layout: Layout)? {
        let layout = layout()
        let w = Int(layout.canvas.width), h = Int(layout.canvas.height)
        guard !shots.isEmpty, w > 0, h > 0, CGFloat(w) * CGFloat(h) <= maxPixels,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        drawBackground(layout.canvas, ctx: ctx)
        for p in layout.placements { draw(p, ctx: ctx) }
        return ctx.makeImage().map { ($0, layout) }
    }

    private func drawBackground(_ size: CGSize, ctx: CGContext) {
        let rect = CGRect(origin: .zero, size: size)
        switch background {
        case .transparent:
            break
        case .fill(let fill):
            BackdropRenderer.drawFill(Backdrop(fill: fill), layout: BackdropLayout(canvas: size, content: rect), scale: 1, wallpaper: nil, in: ctx)
        case .image(let image):
            SoftShadow.drawUpright(image, in: BackdropRenderer.aspectFill(CGSize(width: image.width, height: image.height), in: rect), ctx: ctx)
        case .custom(let draw):
            ctx.saveGState()
            draw(ctx, size)
            ctx.restoreGState()
        }
    }

    private func draw(_ p: Placement, ctx: CGContext) {
        let shot = shots[p.shot], g = p.geometry
        let diagonal = hypot(g.size.width, g.size.height)
        let strength = CGFloat(min(max(shadow, 0), 1))
        if p.perspective == .none {
            if strength > 0 {
                var t = p.transform
                let outline = DeviceRenderer.silhouette(g).copy(using: &t) ?? DeviceRenderer.silhouette(g)
                drawShadows(outline: outline, bounds: p.frame, kind: g.kind, diagonal: diagonal, strength: strength, ctx: ctx)
            }
            ctx.saveGState()
            ctx.concatenate(p.transform)
            drawDevice(shot, g, ctx: ctx)
            ctx.restoreGState()
            return
        }
        // In perspective: the device drawn upright off screen (overlay and all), then warped.
        let room = deviceRoom(shot, g)
        guard let flat = offscreen(room.size, draw: { c in
            c.translateBy(x: -room.minX, y: -room.minY)
            drawDevice(shot, g, ctx: c)
        }), let quad = DeviceScene.perspectiveCorners(g.size, p.perspective) else { return }
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: room.width, y: 0), CGPoint(x: room.width, y: room.height), CGPoint(x: 0, y: room.height)].map {
            DeviceScene.bilinear(CGPoint(x: $0.x + room.minX, y: $0.y + room.minY), size: g.size, corners: quad)
        }
        let origin = corners.reduce(CGPoint(x: CGFloat.infinity, y: CGFloat.infinity)) { CGPoint(x: min($0.x, $1.x), y: min($0.y, $1.y)) }
        guard let out = SoftShadow.perspective(flat, corners: corners.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }) else { return }
        let rect = out.rect.offsetBy(dx: origin.x, dy: origin.y)
        if strength > 0 {
            // The warped device's own outline casts the shadow (drawn into the canvas through the tilt).
            var t = p.transform
            let warped = CGPath(rect: rect, transform: nil).copy(using: &t)
            let bounds = warped?.boundingBoxOfPath ?? p.frame
            if let s = SoftShadow.image(mask: out.image, in: rect, blur: diagonal * 0.035, opacity: 0.4 * strength, offset: CGSize(width: 0, height: diagonal * 0.018)) {
                ctx.saveGState()
                ctx.concatenate(p.transform)
                SoftShadow.drawUpright(s.image, in: s.rect, ctx: ctx)
                ctx.restoreGState()
            }
            if g.kind == .laptop || g.kind == .display { drawContactShadow(under: p.frame, bounds: bounds, strength: strength, ctx: ctx) }
        }
        ctx.saveGState()
        ctx.concatenate(p.transform)
        SoftShadow.drawUpright(out.image, in: rect, ctx: ctx)
        ctx.restoreGState()
    }

    /// The device's drawing space with room for an overlay reaching past it.
    private func deviceRoom(_ shot: Shot, _ g: DeviceGeometry) -> CGRect {
        var r = CGRect(origin: .zero, size: g.size)
        if let o = shot.overlay { r = r.union(overlayRect(o, shot: shot, g: g)) }
        return r.integral
    }

    /// The screenshot, the device over it, and any overlay, in device space.
    private func drawDevice(_ shot: Shot, _ g: DeviceGeometry, ctx: CGContext) {
        let image = shot.image, screen = g.screen
        let content = contentRect(shot, g)
        ctx.saveGState()
        ctx.addPath(DeviceRenderer.screenPath(g))
        ctx.clip()
        if shot.fit == .fit || !content.contains(screen) {
            let edge = BackdropRenderer.edgeColor(of: image, crop: CGRect(x: 0, y: 0, width: image.width, height: image.height)) ?? CGColor(gray: 0, alpha: 1)
            ctx.setFillColor(edge)
            ctx.fill(screen)
        }
        ctx.interpolationQuality = .high
        SoftShadow.drawUpright(image, in: content, ctx: ctx)
        ctx.restoreGState()
        DeviceRenderer.drawFront(g, finish: shot.device.finish, in: ctx)
        if let o = shot.overlay {
            SoftShadow.drawUpright(o.image, in: overlayRect(o, shot: shot, g: g), ctx: ctx)
        }
    }

    /// Where the screenshot is drawn in device space: covering the screen (tall pictures by their
    /// top) or fitting inside it.
    private func contentRect(_ shot: Shot, _ g: DeviceGeometry) -> CGRect {
        let s = g.screen, iw = CGFloat(shot.image.width), ih = CGFloat(shot.image.height)
        let k = shot.fit == .fill ? max(s.width / iw, s.height / ih) : min(s.width / iw, s.height / ih)
        let w = iw * k, h = ih * k
        let tall = shot.fit == .fill && h > s.height + 0.5
        return CGRect(x: s.midX - w / 2, y: tall ? s.minY : s.midY - h / 2, width: w, height: h)
    }

    private func overlayRect(_ o: Overlay, shot: Shot, g: DeviceGeometry) -> CGRect {
        let c = contentRect(shot, g), k = c.width / CGFloat(shot.image.width)
        return CGRect(x: c.minX + o.rect.minX * k, y: c.minY + o.rect.minY * k, width: o.rect.width * k, height: o.rect.height * k)
    }

    /// A soft drop shadow under the device, and for a laptop or display a darker one where it meets the ground.
    private func drawShadows(outline: CGPath, bounds: CGRect, kind: DeviceFrame.Kind, diagonal: CGFloat, strength: CGFloat, ctx: CGContext) {
        if let s = SoftShadow.image(outline, blur: diagonal * 0.035, opacity: 0.4 * strength, offset: CGSize(width: 0, height: diagonal * 0.018)) {
            SoftShadow.drawUpright(s.image, in: s.rect, ctx: ctx)
        }
        if kind == .laptop || kind == .display { drawContactShadow(under: bounds, bounds: bounds, strength: strength, ctx: ctx) }
    }

    private func drawContactShadow(under frame: CGRect, bounds: CGRect, strength: CGFloat, ctx: CGContext) {
        let w = bounds.width
        let ellipse = CGPath(ellipseIn: CGRect(x: bounds.midX - w * 0.48, y: bounds.maxY - w * 0.012, width: w * 0.96, height: w * 0.024), transform: nil)
        if let s = SoftShadow.image(ellipse, blur: w * 0.012, opacity: 0.45 * strength) {
            SoftShadow.drawUpright(s.image, in: s.rect, ctx: ctx)
        }
    }

    private func offscreen(_ size: CGSize, draw: (CGContext) -> Void) -> CGImage? {
        let w = Int(size.width.rounded(.up)), h = Int(size.height.rounded(.up))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        draw(ctx)
        return ctx.makeImage()
    }
}
