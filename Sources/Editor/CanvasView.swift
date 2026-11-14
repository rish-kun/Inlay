import AppKit
import Annotations

/// The editor canvas: the base capture plus one layer per annotation.
///
/// View coordinates are AppKit points (y-up); one view point is `scale` image pixels at
/// 100% zoom. `contentLayer` holds everything in image-pixel space with a top-left origin.
@MainActor
final class CanvasView: NSView {
    let image: CGImage
    let scale: CGFloat
    private let contentLayer = CALayer()
    private let imageLayer = CALayer()
    private var layers: [UUID: AnnotationLayer] = [:]
    private var order: [UUID] = []
    private var cropRect: CGRect
    private var previewLayer: AnnotationLayer?

    var onHover: ((CGPoint) -> Void)?
    private var tracking: NSTrackingArea?

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = scale
        self.cropRect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        super.init(frame: CGRect(x: 0, y: 0, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        let root = layer!
        root.masksToBounds = true
        root.backgroundColor = NSColor.windowBackgroundColor.cgColor

        contentLayer.isGeometryFlipped = true
        contentLayer.anchorPoint = .zero
        contentLayer.bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        contentLayer.actions = ["position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "sublayers": NSNull()]
        imageLayer.frame = contentLayer.bounds
        imageLayer.contents = image
        imageLayer.magnificationFilter = .nearest
        imageLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        contentLayer.addSublayer(imageLayer)
        root.addSublayer(contentLayer)
        layoutContent()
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
                let l = AnnotationLayer(a, scale: scale)
                l.container.frame = contentLayer.bounds
                layers[a.id] = l
            }
        }
        if ids != order {
            for id in ids { contentLayer.addSublayer(layers[id]!.container) }   // re-adding moves to the top, in order
            if let previewLayer { contentLayer.addSublayer(previewLayer.container) }
            order = ids
        }
        if doc.cropRect != cropRect {
            cropRect = doc.cropRect
            layoutContent()
        }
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
            let l = AnnotationLayer(a, scale: scale)
            l.container.frame = contentLayer.bounds
            contentLayer.addSublayer(l.container)
            previewLayer = l
        }
    }

    /// Text layers re-rasterise for the zoom level; vector shapes need nothing.
    func setMagnification(_ m: CGFloat, backingScale: CGFloat) {
        let s = min(backingScale * m / scale, 4)
        for l in layers.values { l.setTextContentsScale(s) }
    }

    func imagePoint(from event: NSEvent) -> CGPoint {
        imagePoint(fromView: convert(event.locationInWindow, from: nil))
    }

    func imagePoint(fromView p: CGPoint) -> CGPoint {
        CGPoint(x: cropRect.minX + p.x * scale, y: cropRect.minY + (bounds.height - p.y) * scale)
    }

    func viewRect(fromImage r: CGRect) -> CGRect {
        CGRect(x: (r.minX - cropRect.minX) / scale, y: bounds.height - (r.maxY - cropRect.minY) / scale,
               width: r.width / scale, height: r.height / scale)
    }

    private func layoutContent() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setFrameSize(CGSize(width: cropRect.width / scale, height: cropRect.height / scale))
        contentLayer.transform = CATransform3DMakeScale(1 / scale, 1 / scale, 1)
        // anchorPoint is .zero, so position is where the content's bottom-left lands (y-up root).
        contentLayer.position = CGPoint(x: -cropRect.minX / scale,
                                        y: (cropRect.maxY - CGFloat(image.height)) / scale)
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
        super.updateTrackingAreas()
    }

    override func mouseMoved(with event: NSEvent) {
        onHover?(imagePoint(from: event))
    }

    var onKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}
