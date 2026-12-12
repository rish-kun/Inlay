import AppKit
import Annotations
import Imaging
import SnaplineUI

/// The editor canvas: the base capture plus one layer per annotation.
///
/// View coordinates are AppKit points (y-up); one view point is `scale` image pixels at
/// 100% zoom. `contentLayer` holds everything in image-pixel space with a top-left origin.
/// Mouse input on the canvas, in image pixels.
enum CanvasMouse {
    /// `option` (⌥) duplicates the annotation it drags.
    case down(CGPoint, shift: Bool, clicks: Int, option: Bool = false)
    /// `time` is the event timestamp (seconds), for hold detection.
    case dragged(CGPoint, shift: Bool, time: TimeInterval = 0)
    /// `command` skips snapping.
    case up(CGPoint, command: Bool = false, time: TimeInterval = 0)
}

@MainActor
final class CanvasView: NSView {
    private(set) var image: CGImage
    let scale: CGFloat
    private let contentLayer = CALayer()
    // Backdrop presentation: background fill, the framed screenshot's shadow/inset frame,
    // and a crop-sized clip (rounded for the backdrop's image corners) holding the content.
    private let backdropLayer = CALayer()
    private let gradientLayer = CAGradientLayer()
    private let frameLayer = CALayer()
    /// The framed screenshot's drop shadow, masked off under it: an extended canvas's transparent
    /// part shows the backdrop's plain fill there, as in the export.
    private let shadowLayer = CALayer()
    private let shadowMask = CAShapeLayer()
    private let clipLayer = CALayer()
    /// The backdrop's device, if it has one: its shadow and bars under the content, the device over the screenshot.
    private let deviceLayers = CanvasDeviceLayers()
    private(set) var backdrop: Backdrop?
    /// The screenshot's plain margins, for the backdrop's Auto-balance (`EditorDocument.backdropBalance`).
    private var balance = Backdrop.Balance.zero
    /// The picture a wallpaper or image backdrop shows, prepared (downscaled; the desktop's blurred).
    var wallpaper: CGImage? { didSet { if backdrop != nil { layoutContent() } } }
    /// Points from the view's top-left to the canvas's top-left (non-zero with a backdrop).
    private var cropOffset = CGPoint.zero
    private let imageLayer = CALayer()
    /// Keeps the image to the crop: past it, an extended canvas shows `fillLayer` (or nothing).
    private let imageClip = CALayer()
    /// The extended canvas's fill (`ExtendedCanvas.imageBackground`): a layer per region past the
    /// image, under it, in image pixels. Its sublayers are reused as the canvas grows and shrinks.
    private let fillLayer = CALayer()
    /// What the canvas shows past the image.
    var extended: ExtendedCanvas = .imageBackground { didSet { if extended != oldValue { layoutContent() } } }
    /// Checkerboard behind transparent pixels: an image with alpha, or a transparent extended canvas.
    private var checker: Checkerboard?
    private var hasAlpha: Bool
    private var layers: [UUID: AnnotationLayer] = [:]
    private var order: [UUID] = []
    private var cropRect: CGRect
    /// What the output shows (`EditorDocument.canvasRect`), in image pixels: the view's content.
    private(set) var canvasRect: CGRect
    private var previewLayer: AnnotationLayer?
    /// The live ruler measurement (not part of the document).
    private var rulerLayer: AnnotationLayer?
    private let selectionLayer = CAShapeLayer()
    /// A soft dark line under the selection outline, so the green shows over light and mid-tone images too.
    private let selectionHalo = CAShapeLayer()
    /// Reshape handles of the selection: one shape layer for all of them.
    private let handlesLayer = CAShapeLayer()
    private var handlePoints: [CGPoint] = []
    private var selectionRect: CGRect?
    /// The scroll view's magnification, so handles keep a constant on-screen size.
    private(set) var magnification: CGFloat = 1
    private let cropDim = CAShapeLayer()
    /// The document-wide spotlight dim, above annotations and below the overlays.
    private let spotlightLayer = CAShapeLayer()
    private let cropBorder = CAShapeLayer()
    var onMouse: ((CanvasMouse) -> Void)?

    var onHover: ((CGPoint) -> Void)?
    private var tracking: NSTrackingArea?

    /// Base image and assets for layers that draw effects over the pixels below them.
    private(set) var renderContext: RenderContext

    init(image: CGImage, scale: CGFloat, assets: ImageAssets = ImageAssets()) {
        self.image = image
        self.scale = scale
        renderContext = RenderContext(base: image, assets: assets)
        self.cropRect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvasRect = cropRect
        hasAlpha = Self.hasAlpha(image)
        super.init(frame: CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let root = layer!
        root.masksToBounds = true
        root.backgroundColor = SLTheme.cgColor(SLTheme.canvasBackground, in: self)

        contentLayer.isGeometryFlipped = true
        contentLayer.anchorPoint = .zero
        contentLayer.bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        contentLayer.actions = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "sublayers": NSNull()]
        imageClip.masksToBounds = true
        imageClip.frame = contentLayer.bounds
        imageClip.actions = ["bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        imageLayer.frame = contentLayer.bounds
        imageLayer.contents = image
        imageLayer.magnificationFilter = .nearest
        imageLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        imageClip.addSublayer(imageLayer)
        fillLayer.frame = contentLayer.bounds
        fillLayer.actions = ["bounds": NSNull(), "position": NSNull(), "sublayers": NSNull()]
        contentLayer.addSublayer(fillLayer)
        contentLayer.addSublayer(imageClip)
        for l in [backdropLayer, gradientLayer, frameLayer, shadowLayer, shadowMask, clipLayer] as [CALayer] {
            l.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull(),
                         "shadowPath": NSNull(), "shadowOpacity": NSNull(), "shadowRadius": NSNull(), "shadowOffset": NSNull(), "hidden": NSNull(),
                         "colors": NSNull(), "startPoint": NSNull(), "endPoint": NSNull(), "frame": NSNull()]
        }
        backdropLayer.isHidden = true
        backdropLayer.addSublayer(gradientLayer)
        backdropLayer.contentsGravity = .resizeAspectFill
        backdropLayer.masksToBounds = true
        frameLayer.isHidden = true
        shadowLayer.isHidden = true
        shadowLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        shadowLayer.anchorPoint = .zero
        shadowMask.fillRule = .evenOdd
        shadowLayer.mask = shadowMask
        clipLayer.anchorPoint = .zero
        clipLayer.masksToBounds = true
        clipLayer.addSublayer(contentLayer)
        root.addSublayer(backdropLayer)
        root.addSublayer(shadowLayer)
        root.addSublayer(frameLayer)
        root.addSublayer(deviceLayers.back)
        root.addSublayer(clipLayer)
        contentLayer.insertSublayer(deviceLayers.front, above: imageClip)

        let noActions: [String: any CAAction] = ["path": NSNull(), "hidden": NSNull(), "lineWidth": NSNull(), "position": NSNull(), "bounds": NSNull()]
        // The selection is chrome over image content: the system accent (not the annotation red,
        // which vanished round a red arrow), over an undashed dark halo.
        selectionLayer.fillColor = nil
        selectionLayer.strokeColor = SLTheme.cgColor(SLTheme.accentOnImage, in: self)
        selectionHalo.fillColor = nil
        selectionHalo.strokeColor = CGColor(gray: 0, alpha: 0.3)
        cropDim.fillColor = NSColor(white: 0, alpha: 0.45).cgColor
        cropDim.fillRule = .evenOdd
        cropBorder.fillColor = nil
        cropBorder.strokeColor = NSColor.white.cgColor
        spotlightLayer.fillRule = .evenOdd
        spotlightLayer.actions = noActions
        spotlightLayer.frame = contentLayer.bounds
        spotlightLayer.isHidden = true
        handlesLayer.fillColor = NSColor.white.cgColor
        handlesLayer.strokeColor = selectionLayer.strokeColor
        handlesLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        handlesLayer.shadowOpacity = 0.3
        for l in [selectionHalo, selectionLayer, cropDim, cropBorder, handlesLayer] {
            l.actions = noActions
            l.frame = contentLayer.bounds
            l.isHidden = true
        }
        addOverlays()
        layoutContent()
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = SLTheme.cgColor(SLTheme.canvasBackground, in: self)
        checker?.setColors(light: SLTheme.cgColor(SLTheme.checkerLight, in: self), dark: SLTheme.cgColor(SLTheme.checkerDark, in: self))
        updateSelectionColor()
    }

    /// The selection outline and handle rings in the accent as it looks in this appearance.
    private func updateSelectionColor() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        selectionLayer.strokeColor = SLTheme.cgColor(SLTheme.accentOnImage, in: self)
        handlesLayer.strokeColor = selectionLayer.strokeColor
        CATransaction.commit()
    }

    /// Whether the checkerboard shows (for tests).
    var showsChecker: Bool { checker.map { !$0.layer.isHidden } ?? false }

    /// The part of the image the canvas shows (image pixels).
    private var shown: CGRect { cropRect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)) }

    private var edgeFillCache: (shown: CGRect, fill: EdgeFill?)?

    /// The image background past `shown` (the crop's edge colours), kept while the base and crop
    /// stay: measured once per crop (~0.1 ms, a few thousand edge pixels), shared with exports.
    func edgeFill(for shown: CGRect) -> EdgeFill? {
        if let c = edgeFillCache, c.shown == shown { return c.fill }
        let fill = EdgeFill.measure(image, in: shown)
        edgeFillCache = (shown, fill)
        return fill
    }

    /// The regions the image background fills right now (for tests): rect (image pixels) and colour.
    private(set) var fillRegions: [(rect: CGRect, color: RGBA8)] = []

    /// Paints the canvas past the image with its background (or nothing, when transparent).
    private func updateFill() {
        let shown = shown
        let regions = extended == .imageBackground && !shown.isNull && canvasRect != shown
            ? edgeFill(for: shown)?.regions(canvas: canvasRect, image: shown) ?? [] : []
        fillRegions = regions
        var layers = fillLayer.sublayers ?? []
        while layers.count < regions.count {
            let l = CALayer()
            l.actions = ["bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull(), "hidden": NSNull()]
            fillLayer.addSublayer(l)
            layers.append(l)
        }
        let space = rgbColorSpace(for: image)
        for (i, l) in layers.enumerated() {
            l.isHidden = i >= regions.count
            guard i < regions.count else { continue }
            l.frame = regions[i].rect
            l.backgroundColor = EdgeFill.cgColor(regions[i].color, space: space)
        }
    }

    /// Whether the extension past the image is painted over completely (nothing shows through it).
    private var fillCoversExtension: Bool {
        extended == .imageBackground && !shown.isNull && edgeFill(for: shown)?.isOpaque == true
    }

    /// The checkerboard under the image, when anything on the canvas can be transparent; a
    /// backdrop shows through instead, as in the export. Built on first need. It covers only the
    /// visible part of the canvas, in squares of a constant size on screen, anchored to the image's
    /// top-left corner (so they never slide as the canvas grows): a constant cost at any zoom.
    private func updateChecker() {
        guard backdrop == nil, hasAlpha || (canvasRect != shown && !fillCoversExtension) else { checker?.layer.isHidden = true; return }
        let c = checker ?? {
            let c = Checkerboard()
            c.setColors(light: SLTheme.cgColor(SLTheme.checkerLight, in: self), dark: SLTheme.cgColor(SLTheme.checkerDark, in: self))
            clipLayer.insertSublayer(c.layer, at: 0)
            checker = c
            return c
        }()
        c.layer.isHidden = false
        // In the clip layer's space (points, y up, from its bottom-left).
        let clip = clipLayer.frame
        let area = visibleRect.intersection(clip).offsetBy(dx: -clip.minX, dy: -clip.minY)
        let origin = viewPoint(fromImage: .zero)
        c.cover(area.isNull ? .zero : area, side: Checkerboard.screenSide / zoom, anchor: CGPoint(x: origin.x - clip.minX, y: origin.y - clip.minY))
    }

    /// The zoom on screen right now: the scroll view's magnification, live during a pinch too.
    private var zoom: CGFloat {
        guard let clip = superview as? NSClipView, clip.bounds.width > 0 else { return max(magnification, 0.0001) }
        return clip.frame.width / clip.bounds.width
    }

    /// The checkerboard's squares, for tests: their side and one dark square's corner (view points, y up).
    var checkerGrid: (side: CGFloat, corner: CGPoint)? {
        guard let checker, !checker.layer.isHidden else { return nil }
        let o = checker.gridOrigin
        return (checker.side, CGPoint(x: o.x + clipLayer.frame.minX, y: o.y + clipLayer.frame.minY))
    }

    private var scrollObserver: NSObjectProtocol?

    /// Scrolling (or a pinch) moves the visible part of the canvas: the checkerboard follows it.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
        guard let clip = superview as? NSClipView else { return }
        clip.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let checker = self.checker, !checker.layer.isHidden else { return }
                CATransaction.begin(); CATransaction.setDisableActions(true)
                self.updateChecker()
                CATransaction.commit()
            }
        }
    }

    isolated deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        autoscrollTimer?.invalidate()
    }

    /// Selection and crop overlays always sit above the annotations.
    private func addOverlays() {
        for l in [spotlightLayer, cropDim, cropBorder, selectionHalo, selectionLayer, handlesLayer] { contentLayer.addSublayer(l) }
    }

    /// Dashed outline around the selected annotation (image pixels), or nil to hide it. Like
    /// the handles, its weight, dashes and 3 pt gap are screen points at any zoom.
    func setSelection(_ rect: CGRect?) {
        selectionRect = rect
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let rect else { selectionLayer.isHidden = true; selectionHalo.isHidden = true; return }
        let pt = pixelsPerScreenPoint
        let appearing = selectionLayer.isHidden
        let path = CGPath(rect: rect.insetBy(dx: -3 * pt, dy: -3 * pt), transform: nil)
        selectionLayer.path = path
        selectionLayer.lineWidth = 1.5 * pt
        selectionLayer.lineDashPattern = [NSNumber(value: Double(4 * pt)), NSNumber(value: Double(3 * pt))]
        selectionLayer.isHidden = false
        selectionHalo.path = path
        selectionHalo.lineWidth = 2.5 * pt
        selectionHalo.isHidden = false
        // A new selection settles in: its outline and handles fade up quickly (not under Reduce Motion).
        if appearing, !SLFloatingSurface.reduceMotion() {
            for l in [selectionHalo, selectionLayer, handlesLayer] { SLFloatingSurface.animate(l, "opacity", from: 0, 0.14) }
        }
    }

    /// The selection outline's width, in image pixels (for tests).
    var selectionLineWidth: CGFloat? { selectionLayer.isHidden ? nil : selectionLayer.lineWidth }

    /// Swaps in a new base image (Rasterize; Rotate, which swaps its width and height).
    /// Annotation layers built on the old one must already be gone.
    func replaceImage(_ newImage: CGImage) {
        image = newImage
        edgeColorCache = nil
        edgeFillCache = nil
        renderContext = RenderContext(base: newImage, assets: renderContext.assets)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        imageLayer.contents = newImage
        shownPicture = nil
        imageLayer.magnificationFilter = .nearest
        hasAlpha = Self.hasAlpha(newImage)
        let full = CGRect(x: 0, y: 0, width: newImage.width, height: newImage.height)
        guard contentLayer.bounds != full else { updateFill(); updateChecker(); return }
        contentLayer.bounds = full
        for l in [fillLayer, spotlightLayer, selectionHalo, selectionLayer, cropDim, cropBorder, handlesLayer] { l.frame = full }
        rulerLayer?.container.frame = full
        previewLayer?.container.frame = full
        layoutContent()
    }

    /// The screenshot as the canvas shows it: the base image under the document's effects, or the
    /// base itself (nil). A picture smaller than the image (a preview while a slider moves) is
    /// stretched over it, smoothly rather than in blocks. Annotations keep reading the base.
    func setPicture(_ picture: CGImage?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        shownPicture = picture
        imageLayer.contents = picture ?? image
        imageLayer.magnificationFilter = (picture.map { $0.width < image.width } ?? false) ? .linear : .nearest
    }

    /// The effected picture showing, if any (for tests).
    private(set) var shownPicture: CGImage?

    /// Drops every annotation layer; the next `sync` builds them again (on a new base image).
    func removeAnnotationLayers() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for l in layers.values { l.container.removeFromSuperlayer() }
        CATransaction.commit()
        layers = [:]
        order = []
    }

    /// Image pixels per screen point at the current zoom.
    var pixelsPerScreenPoint: CGFloat { scale / max(magnification, 0.0001) }

    /// 8 pt white dots with a red rim at each point (image pixels), lifted by a hairline shadow so
    /// they read on any colour; a constant size on screen at any zoom. Empty hides them.
    func setHandles(_ points: [CGPoint]) {
        handlePoints = points
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard !points.isEmpty else { handlesLayer.isHidden = true; return }
        let pt = pixelsPerScreenPoint, side = 8 * pt
        let path = CGMutablePath()
        for p in points { path.addEllipse(in: CGRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side)) }
        handlesLayer.path = path
        handlesLayer.lineWidth = 1.25 * pt
        handlesLayer.shadowPath = path
        handlesLayer.shadowRadius = 1.5 * pt
        handlesLayer.shadowOffset = CGSize(width: 0, height: 0.5 * pt)   // down: the content is flipped
        handlesLayer.isHidden = false
    }

    /// Dims everything outside a pending crop (image pixels), or nil to hide it.
    func setCropOverlay(_ rect: CGRect?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let rect else { cropDim.isHidden = true; cropBorder.isHidden = true; return }
        let dim = CGMutablePath()
        dim.addRect(canvasRect)
        dim.addRect(rect)
        cropDim.path = dim
        cropBorder.path = CGPath(rect: rect, transform: nil)
        cropBorder.lineWidth = 1.5 * scale
        cropDim.isHidden = false
        cropBorder.isHidden = false
    }

    /// Canvas view point for an image pixel.
    func viewPoint(fromImage p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - canvasRect.minX) / scale + cropOffset.x, y: bounds.height - ((p.y - canvasRect.minY) / scale + cropOffset.y))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    func layer(for id: UUID) -> AnnotationLayer? { layers[id] }

    /// Adds, removes and updates only the annotation layers that changed.
    func sync(with doc: EditorDocument) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let ids = doc.annotations.map(\.id)
        let alive = Set(ids)
        for (id, l) in layers where !alive.contains(id) {
            l.container.removeFromSuperlayer()
            layers[id] = nil
        }
        for a in doc.annotations {
            if let l = layers[a.id] {
                l.update(a)
            } else {
                let l = AnnotationLayer(a, scale: scale, context: renderContext)
                l.container.frame = contentLayer.bounds
                l.setTextContentsScale(textContentsScale)
                layers[a.id] = l
            }
            layers[a.id]?.setClip(doc.clips[a.id])
        }
        if ids != order {
            for id in ids { contentLayer.addSublayer(layers[id]!.container) }   // re-adding moves to the top, in order
            if let previewLayer { contentLayer.addSublayer(previewLayer.container) }
            addOverlays()
            order = ids
        }
        let canvas = doc.canvasRect
        if doc.cropRect != cropRect || canvas != canvasRect || doc.backdrop != backdrop || doc.backdropBalance != balance {
            cropRect = doc.cropRect
            canvasRect = canvas
            backdrop = doc.backdrop
            balance = doc.backdropBalance
            layoutContent()
        }
        setSpotlights(doc.annotations, darkness: doc.spotlightDarkness)
    }

    /// Grows or shrinks the canvas while a drag is under way (the document doesn't have the
    /// dragged annotation yet); the next `sync` sets it from the document again.
    func setCanvasRect(_ r: CGRect) {
        guard r != canvasRect else { return }
        canvasRect = r
        layoutContent()
    }

    /// Redraws the shared spotlight dim from every spotlight in `annotations`.
    func setSpotlights(_ annotations: [Annotation], darkness: Int) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let holes = annotations.compactMap { a -> CGPath? in
            guard case .spotlight(let r, let oval) = a.shape else { return nil }
            return oval ? CGPath(ellipseIn: r, transform: nil) : CGPath(rect: r, transform: nil)
        }
        // The dim covers the image the crop keeps; holes reaching past it would fill there.
        let shown = cropRect.integral.intersection(contentLayer.bounds)
        guard !holes.isEmpty, !shown.isNull else { spotlightLayer.isHidden = true; return }
        let path = CGMutablePath()
        path.addRect(shown)
        let box = CGPath(rect: shown, transform: nil)
        holes.forEach { path.addPath($0.intersection(box)) }
        spotlightLayer.path = path
        spotlightLayer.fillColor = CGColor(gray: 0, alpha: CGFloat(min(max(darkness, 1), 9)) / 10)
        spotlightLayer.isHidden = false
    }

    /// A temporary annotation shown while dragging (only this layer redraws).
    func setPreview(_ a: Annotation?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let a else {
            previewLayer?.container.removeFromSuperlayer()
            previewLayer = nil
            return
        }
        if let previewLayer {
            previewLayer.update(a)
        } else {
            let l = AnnotationLayer(a, scale: scale, context: renderContext)
            l.container.frame = contentLayer.bounds
            contentLayer.addSublayer(l.container)
            addOverlays()
            previewLayer = l
        }
        previewLayer?.setTextContentsScale(textContentsScale)
    }

    /// Shows (or with nil, hides) the live ruler, above everything else.
    func setRuler(_ a: Annotation?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let a else { rulerLayer?.container.removeFromSuperlayer(); rulerLayer = nil; return }
        if let rulerLayer {
            rulerLayer.update(a)
        } else {
            let l = AnnotationLayer(a, scale: scale, context: renderContext)
            l.container.frame = contentLayer.bounds
            contentLayer.addSublayer(l.container)
            rulerLayer = l
        }
        rulerLayer?.setTextContentsScale(textContentsScale)
    }

    /// Text layers' pixels per point at the current zoom (new text is sharp at once, not after the next zoom).
    private var textContentsScale: CGFloat { min((window?.backingScaleFactor ?? 2) * magnification / scale, 4) }

    /// Text layers re-rasterise for the zoom level; vector shapes need nothing.
    func setMagnification(_ m: CGFloat, backingScale: CGFloat) {
        magnification = m
        if checker.map({ !$0.layer.isHidden }) == true {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            updateChecker()
            CATransaction.commit()
        }
        if !handlePoints.isEmpty { setHandles(handlePoints) }
        if let selectionRect { setSelection(selectionRect) }
        let s = min(backingScale * m / scale, 4)
        for l in layers.values { l.setTextContentsScale(s) }
    }

    func imagePoint(from event: NSEvent) -> CGPoint {
        imagePoint(fromView: convert(event.locationInWindow, from: nil))
    }

    func imagePoint(fromView p: CGPoint) -> CGPoint {
        CGPoint(x: canvasRect.minX + (p.x - cropOffset.x) * scale, y: canvasRect.minY + (bounds.height - p.y - cropOffset.y) * scale)
    }

    func viewRect(fromImage r: CGRect) -> CGRect {
        CGRect(x: (r.minX - canvasRect.minX) / scale + cropOffset.x, y: bounds.height - ((r.maxY - canvasRect.minY) / scale + cropOffset.y),
               width: r.width / scale, height: r.height / scale)
    }

    private var edgeColorCache: (crop: CGRect, color: CGColor?)?

    /// The crop's edge colour for the inset frame, kept while the crop is the same.
    private func edgeColor(_ crop: CGRect) -> CGColor? {
        if let c = edgeColorCache, c.crop == crop { return c.color }
        let color = BackdropRenderer.edgeColor(of: image, crop: crop)
        edgeColorCache = (crop, color)
        return color
    }

    /// Shows `b` without touching the document (live preview while a slider moves).
    func previewBackdrop(_ b: Backdrop?) {
        backdrop = b
        layoutContent()
    }

    private func layoutContent() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let crop = cropRect.integral, content = canvasRect
        let layout = backdrop.map { BackdropRenderer.layout(contentSize: content.size, backdrop: $0, scale: scale, balance: balance,
                                                            screen: crop.intersection(contentLayer.bounds).offsetBy(dx: -content.minX, dy: -content.minY)) }
        let canvas = layout?.canvas ?? content.size
        setFrameSize(CGSize(width: canvas.width / scale, height: canvas.height / scale))
        let h = canvas.height / scale
        // Top-left pixel rects → y-up view rects.
        func viewFrame(_ r: CGRect) -> CGRect { CGRect(x: r.minX / scale, y: h - r.maxY / scale, width: r.width / scale, height: r.height / scale) }
        let imageRect = layout.map { $0.image(inset: ((backdrop?.inset ?? 0) * scale).rounded()) } ?? CGRect(origin: .zero, size: content.size)
        cropOffset = CGPoint(x: imageRect.minX / scale, y: imageRect.minY / scale)
        clipLayer.frame = viewFrame(imageRect)
        contentLayer.transform = CATransform3DMakeScale(1 / scale, 1 / scale, 1)
        // anchorPoint is .zero, so position is where the content's bottom-left lands (y-up clip).
        contentLayer.position = CGPoint(x: -content.minX / scale, y: (content.maxY - CGFloat(image.height)) / scale)
        let shown = crop.intersection(contentLayer.bounds)
        imageClip.isHidden = shown.isNull
        if !shown.isNull {
            imageClip.frame = shown
            imageLayer.frame = contentLayer.bounds.offsetBy(dx: -shown.minX, dy: -shown.minY)
        }
        updateFill()
        // On a device the screen's bars show past the crop, as in the export, not the extension's fill.
        fillLayer.isHidden = layout?.device != nil
        updateChecker()
        let root = layer!
        deviceLayers.update(layout, backdrop: backdrop, edgeColor: shown.isNull ? nil : edgeColor(shown), bounds: bounds, scale: scale,
                            toContent: CGPoint(x: content.minX - imageRect.minX, y: content.minY - imageRect.minY), imageClip: imageClip)
        // On a device the content's clip would cut the device off; the screenshot has its own (the
        // screen's mask) and the canvas already takes in every annotation.
        clipLayer.masksToBounds = layout?.device == nil
        guard let b = backdrop, let layout else {
            backdropLayer.isHidden = true
            frameLayer.isHidden = true
            shadowLayer.isHidden = true
            clipLayer.cornerRadius = 0
            root.cornerRadius = 0
            return
        }
        root.cornerRadius = b.outerRadius
        backdropLayer.isHidden = false
        backdropLayer.frame = bounds
        gradientLayer.frame = backdropLayer.bounds
        backdropLayer.contents = nil
        backdropLayer.backgroundColor = nil
        gradientLayer.isHidden = true
        if b.needsPicture {
            // A photo, a scene or a finish: the prepared picture (`BackgroundPicture`), as exports draw it.
            if let wallpaper { backdropLayer.contents = wallpaper } else { backdropLayer.backgroundColor = CGColor(srgbRed: 0xE9 / 255.0, green: 0xE9 / 255.0, blue: 0xEB / 255.0, alpha: 1) }
        } else {
            switch b.fill {
            case .solid(let c):
                backdropLayer.backgroundColor = c.cgColor
            case .gradient(let kind, let a, let c):
                gradientLayer.isHidden = false
                gradientLayer.colors = [a.cgColor, c.cgColor]
                // CAGradientLayer's unit space is y-up here (the view isn't flipped).
                switch kind {
                case .vertical: gradientLayer.type = .axial; gradientLayer.startPoint = CGPoint(x: 0.5, y: 1); gradientLayer.endPoint = CGPoint(x: 0.5, y: 0)
                case .diagonal: gradientLayer.type = .axial; gradientLayer.startPoint = CGPoint(x: 0, y: 1); gradientLayer.endPoint = CGPoint(x: 1, y: 0)
                case .radial: gradientLayer.type = .radial; gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5); gradientLayer.endPoint = CGPoint(x: 1.2, y: 1.2)
                }
            case .mesh(let colors):
                backdropLayer.contents = BackdropRenderer.meshImage(colors)
            case .wallpaper, .image, .photo, .builtin:
                break   // drawn from a picture, above
            }
        }
        if layout.device != nil {
            // The device brings its own corners and shadow (`deviceLayers`).
            clipLayer.cornerRadius = 0
            frameLayer.isHidden = true
            shadowLayer.isHidden = true
            return
        }
        clipLayer.cornerRadius = b.innerRadius
        frameLayer.isHidden = false
        frameLayer.frame = viewFrame(layout.content)
        frameLayer.cornerRadius = b.innerRadius
        frameLayer.backgroundColor = b.inset > 0 && !shown.isNull ? edgeColor(shown) : nil
        // The shadow, everywhere but under the framed screenshot's rounded shape (as the export).
        let framed = viewFrame(layout.content), r = min(b.innerRadius, framed.width / 2, framed.height / 2)
        let shape = CGPath(roundedRect: framed, cornerWidth: r, cornerHeight: r, transform: nil)
        shadowLayer.isHidden = b.shadow <= 0
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = shape
        // Core Animation's radius is about half Core Graphics' blur.
        shadowLayer.shadowOpacity = Float(0.5 * b.shadow)
        shadowLayer.shadowRadius = 20 * b.shadow
        shadowLayer.shadowOffset = CGSize(width: 0, height: -10 * b.shadow)
        shadowMask.frame = bounds
        let outside = CGMutablePath()
        outside.addRect(bounds)
        outside.addPath(shape)
        shadowMask.path = outside
    }

    /// Whether the backdrop's shadow shows at a view point (for tests): it's masked off under the screenshot.
    func shadowCovers(_ p: CGPoint) -> Bool {
        !shadowLayer.isHidden && (shadowMask.path?.contains(p, using: .evenOdd) ?? false)
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
        super.updateTrackingAreas()
    }

    /// The cursor to show at the last hover point (nil: crosshair).
    var hoverCursor: NSCursor?

    override func mouseMoved(with event: NSEvent) {
        // Over the options panel floating above the canvas: the panel's arrow, and no reading of the image under it.
        if isUnderOptionsPanel(event) { NSCursor.arrow.set(); return }
        onHover?(imagePoint(from: event))
        (hoverCursor ?? .crosshair).set()
    }

    private func isUnderOptionsPanel(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView, let frameView = content.superview,
              let hit = content.hitTest(frameView.convert(event.locationInWindow, from: nil)) else { return false }
        return sequence(first: hit, next: \.superview).contains { $0 is OptionsPanel }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onMouse?(.down(imagePoint(from: event), shift: event.modifierFlags.contains(.shift), clicks: event.clickCount,
                       option: event.modifierFlags.contains(.option)))
    }

    override func mouseDragged(with event: NSEvent) {
        onMouse?(.dragged(imagePoint(from: event), shift: event.modifierFlags.contains(.shift), time: event.timestamp))
        guard autoscrollsDrag?() == true else { return }
        lastDrag = event
        if autoscroll(with: event) { redispatchDrag() }
        if autoscrollTimer == nil {
            // Keeps scrolling while the pointer rests past the edge (no drag events come then).
            // Stops itself once the canvas is gone (it holds the canvas weakly), or out of its window.
            autoscrollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
                if self == nil { timer.invalidate(); return }
                MainActor.assumeIsolated { self?.autoscrollTick() }
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        stopAutoscroll()
        onMouse?(.up(imagePoint(from: event), command: event.modifierFlags.contains(.command), time: event.timestamp))
    }

    /// While true for the drag under way (a crop being drawn or trimmed), dragging past the
    /// visible edge of a canvas bigger than the window scrolls it, so a long capture can be cropped.
    var autoscrollsDrag: (() -> Bool)?
    private var autoscrollTimer: Timer?
    private var lastDrag: NSEvent?

    /// A drag's autoscroll timer is running.
    var isAutoscrolling: Bool { autoscrollTimer != nil }

    /// Leaving the window (the editor closing mid-drag) ends the drag's autoscroll: no mouse-up comes then.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopAutoscroll() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func autoscrollTick() {
        guard let e = lastDrag, window != nil, NSEvent.pressedMouseButtons & 1 != 0, autoscrollsDrag?() == true else { stopAutoscroll(); return }
        guard !visibleRect.contains(convert(e.locationInWindow, from: nil)) else { return }
        if autoscroll(with: e) { redispatchDrag() }
    }

    /// The canvas moved under a pointer that didn't: the drag goes on to the point now under it.
    private func redispatchDrag() {
        guard let e = lastDrag else { return }
        onMouse?(.dragged(imagePoint(from: e), shift: e.modifierFlags.contains(.shift), time: e.timestamp))
    }

    private func stopAutoscroll() {
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
        lastDrag = nil
    }

    override func resetCursorRects() { addCursorRect(visibleRect, cursor: .crosshair) }

    var onKey: ((NSEvent) -> Bool)?
    var onKeyUp: ((NSEvent) -> Void)?
    /// A scroll with ⌥ held: true when it was used (a selected magnifier's zoom), else it scrolls
    /// the canvas as usual.
    var onOptionScroll: ((NSEvent) -> Bool)?

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.option), onOptionScroll?(event) == true { return }
        super.scrollWheel(with: event)
    }

    override func keyUp(with event: NSEvent) {
        onKeyUp?(event)
        super.keyUp(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

/// A checkerboard over any area at a constant cost: one tile of 64×64 squares (a pixel each,
/// scaled up without smoothing) repeated across and down by two replicators. Squares are
/// `screenSide` points on screen at any zoom; the grid is anchored to a point (the image's corner).
@MainActor
final class Checkerboard {
    let layer = CAReplicatorLayer()
    private let row = CAReplicatorLayer()
    private let tile = CALayer()
    private static let squares = 64
    /// A square's side on screen, in points.
    static let screenSide: CGFloat = 8
    /// A square's side in the layer's own points (the zoom scales it on screen).
    private(set) var side: CGFloat = 8
    /// One dark square's corner, in the layer's superlayer's space.
    var gridOrigin: CGPoint { CGPoint(x: layer.frame.minX + row.position.x, y: layer.frame.minY + row.position.y) }

    init() {
        let off: [String: any CAAction] = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "hidden": NSNull(),
                                           "instanceCount": NSNull(), "frame": NSNull(), "instanceTransform": NSNull()]
        for l in [layer, row, tile] { l.actions = off }
        tile.anchorPoint = .zero
        tile.magnificationFilter = .nearest
        tile.minificationFilter = .nearest
        // Unsmoothed edges: tiles meet without a seam.
        for l in [layer, row, tile] { l.edgeAntialiasingMask = [] }
        row.anchorPoint = .zero
        row.addSublayer(tile)
        layer.addSublayer(row)
        layer.anchorPoint = .zero
        layer.masksToBounds = true
    }

    func setColors(light: CGColor, dark: CGColor) {
        let n = Self.squares
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return }
        ctx.setFillColor(light)
        ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
        ctx.setFillColor(dark)
        for y in 0..<n { for x in 0..<n where (x + y) % 2 == 0 { ctx.fill(CGRect(x: x, y: y, width: 1, height: 1)) } }
        tile.contents = ctx.makeImage()
    }

    /// Covers `area` (points in the superlayer) with squares of `side` points whose grid passes
    /// through `anchor`, a dark square's corner there whatever the area.
    func cover(_ area: CGRect, side: CGFloat, anchor: CGPoint) {
        self.side = side
        let t = CGFloat(Self.squares) * side, period = 2 * side
        layer.frame = area
        tile.bounds = CGRect(x: 0, y: 0, width: t, height: t)
        // The grid's first corner at or before the area's, a whole number of periods from the anchor.
        let x0 = anchor.x - area.minX - ((anchor.x - area.minX) / period).rounded(.up) * period
        let y0 = anchor.y - area.minY - ((anchor.y - area.minY) / period).rounded(.up) * period
        row.position = CGPoint(x: x0, y: y0)
        row.instanceTransform = CATransform3DMakeTranslation(t, 0, 0)
        layer.instanceTransform = CATransform3DMakeTranslation(0, t, 0)
        row.instanceCount = max(1, Int(((area.width - x0) / t).rounded(.up)))
        layer.instanceCount = max(1, Int(((area.height - y0) / t).rounded(.up)))
    }
}
