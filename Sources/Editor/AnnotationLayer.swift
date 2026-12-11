import AppKit
import Annotations

/// On-screen representation of one annotation, in image-pixel space (top-left origin).
/// Shapes are vector `CAShapeLayer`s fed by `AnnotationGeometry`, so zooming costs no
/// memory; only text uses a drawn bitmap, sized to the text.
@MainActor
final class AnnotationLayer {
    let container = CALayer()
    private let stroke = CAShapeLayer()
    private let fill = CAShapeLayer()
    private var textLayer: CALayer?
    private var textDrawer: TextDrawer?
    /// For effects that depend on the pixels below (highlights): the effect pre-composited
    /// over the base, only as big as the annotation.
    private var patchLayer: CALayer?
    private(set) var annotation: Annotation
    private let scale: CGFloat
    private let context: RenderContext?

    private static let noActions: [String: any CAAction] = [
        "path": NSNull(), "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "contents": NSNull(),
        "strokeColor": NSNull(), "fillColor": NSNull(), "lineWidth": NSNull(), "lineDashPattern": NSNull(),
        "hidden": NSNull(), "contentsScale": NSNull(),
    ]

    init(_ a: Annotation, scale: CGFloat, context: RenderContext? = nil) {
        annotation = a
        self.scale = scale
        self.context = context
        for l in [container, stroke, fill] { l.actions = Self.noActions }
        container.addSublayer(fill)
        container.addSublayer(stroke)
        stroke.fillColor = nil
        stroke.lineCap = .round
        stroke.lineJoin = .round
        apply(a)
    }

    func update(_ a: Annotation) {
        guard a != annotation else { return }
        annotation = a
        apply(a)
    }

    /// Shows the annotation only inside `rect` (image pixels: the crop that cut it), or whole.
    func setClip(_ rect: CGRect?) {
        guard let rect else { container.mask = nil; return }
        if let mask = container.mask, mask.frame == rect { return }
        let mask = CALayer()
        mask.actions = Self.noActions
        mask.backgroundColor = CGColor(gray: 0, alpha: 1)
        mask.frame = rect
        container.mask = mask
    }

    /// Re-rasterise text for the current zoom (shapes are vectors and need nothing).
    func setTextContentsScale(_ s: CGFloat) {
        guard let textLayer, textLayer.contentsScale != s else { return }
        textLayer.contentsScale = s
        textLayer.setNeedsDisplay()
    }

    private func apply(_ a: Annotation) {
        if case .image(let asset, let rect) = a.shape {
            // The asset itself is the layer's contents: no copy.
            stroke.path = nil
            fill.path = nil
            let layer = patchLayer ?? makePatchLayer()
            layer.magnificationFilter = .linear
            layer.contents = context?.assets[asset]
            layer.frame = rect
            layer.isHidden = false
            return
        }
        if case .conceal(let r, _, _) = a.shape {
            // The blurred pixels arrive from setPatch (computed off the main thread); until
            // then, and while drawing, a dashed outline marks the area.
            if let patchLayer, patchLayer.contents != nil {
                patchLayer.frame = patchFrame(for: r)
                stroke.path = nil
                fill.path = nil
            } else {
                stroke.path = CGPath(rect: r, transform: nil)
                stroke.lineWidth = 1.5 * scale
                stroke.strokeColor = CGColor(gray: 1, alpha: 0.9)
                stroke.lineDashPattern = [NSNumber(value: Double(4 * scale)), NSNumber(value: Double(3 * scale))]
                fill.path = CGPath(rect: r, transform: nil)
                fill.fillColor = CGColor(gray: 0, alpha: 0.2)
            }
            return
        }
        if case .magnifier(_, _, _, let k?) = a.shape, let context {
            // A callout is a picture of its own (its lens reads only the base image), drawn whole by
            // the shared renderer: past the image's edge too, shadow and all, as export draws it.
            stroke.path = nil
            fill.path = nil
            let layer = patchLayer ?? makePatchLayer()
            layer.magnificationFilter = k.smooth ? .linear : .nearest
            if let image = AnnotationRenderer.calloutImage(a, context: context, scale: scale) {
                layer.contents = image.image
                layer.frame = image.rect
                layer.isHidden = false
            } else {
                layer.isHidden = true
            }
            return
        }
        if a.shape.usesPatch, let context {
            stroke.path = nil
            fill.path = nil
            let layer = patchLayer ?? makePatchLayer()
            layer.magnificationFilter = .nearest
            if let patch = AnnotationRenderer.patch(for: a, context: context, scale: scale) {
                layer.contents = patch.image
                layer.frame = patch.rect
                layer.isHidden = false
            } else {
                layer.isHidden = true
            }
            // The patch stops at the image's edge; the magnifier's ring goes on past it, as in export.
            if case .magnifier = a.shape {
                stroke.path = AnnotationGeometry.strokePath(a, scale: scale)
                stroke.lineWidth = 2 * scale
                stroke.strokeColor = a.style.color.cgColor
                stroke.lineDashPattern = nil
            }
            return
        }
        patchLayer?.removeFromSuperlayer()
        patchLayer = nil
        if a.shape.isDrawnAsBitmap {
            stroke.path = nil
            fill.path = nil
            let layer = textLayer ?? makeTextLayer()
            textDrawer?.annotation = a
            layer.frame = AnnotationGeometry.bounds(a, scale: scale)
            layer.setNeedsDisplay()
            return
        }
        textLayer?.removeFromSuperlayer()
        textLayer = nil
        textDrawer = nil

        let w = a.style.strokeWidth * scale
        stroke.path = AnnotationGeometry.strokePath(a, scale: scale)
        stroke.lineWidth = w
        stroke.strokeColor = a.style.color.cgColor
        stroke.lineDashPattern = a.style.line == .dashed ? [NSNumber(value: Double(w * 3)), NSNumber(value: Double(w * 2))] : nil
        fill.path = AnnotationGeometry.fillPath(a, scale: scale)
        fill.fillColor = AnnotationRenderer.fillColor(a).cgColor
    }

    /// The patch computed for the annotation's current value (image-pixel rect `rect`).
    /// While the annotation moves, the old pixels travel with it until the next patch.
    func setPatch(_ image: CGImage?, rect: CGRect) {
        let layer = patchLayer ?? makePatchLayer()
        layer.contents = image
        layer.frame = rect
        patchOffset = CGPoint(x: rect.minX - (annotation.shape.box?.minX ?? rect.minX), y: rect.minY - (annotation.shape.box?.minY ?? rect.minY))
        patchSize = rect.size
        if case .magnifier = annotation.shape { return }   // its ring stays
        stroke.path = nil
        fill.path = nil
    }

    private var patchOffset = CGPoint.zero
    private var patchSize = CGSize.zero

    private func patchFrame(for box: CGRect) -> CGRect {
        CGRect(origin: CGPoint(x: box.minX + patchOffset.x, y: box.minY + patchOffset.y), size: patchSize)
    }

    private func makePatchLayer() -> CALayer {
        let layer = CALayer()
        layer.actions = Self.noActions
        layer.magnificationFilter = .nearest
        container.insertSublayer(layer, at: 0)   // under the shape layers (a magnifier's ring)
        patchLayer = layer
        return layer
    }

    private func makeTextLayer() -> CALayer {
        let layer = CALayer()
        layer.actions = Self.noActions
        layer.needsDisplayOnBoundsChange = true
        let drawer = TextDrawer(annotation: annotation, scale: scale)
        layer.delegate = drawer
        layer.contentsScale = 2
        container.addSublayer(layer)
        textLayer = layer
        textDrawer = drawer
        return layer
    }
}

extension Shape {
    /// Effects that depend on the pixels under them, shown as a pre-composited patch.
    var usesPatch: Bool {
        switch self {
        case .highlight: true
        case .magnifier(_, _, _, let callout): callout == nil
        default: false
        }
    }

    /// Text and counters are drawn by the shared renderer into a layer sized to them;
    /// everything else is a vector shape layer.
    var isDrawnAsBitmap: Bool {
        switch self {
        case .text, .counter, .ruler: true
        default: false
        }
    }
}

/// Draws a text annotation through the shared renderer.
private final class TextDrawer: NSObject, CALayerDelegate, @unchecked Sendable {
    var annotation: Annotation
    let scale: CGFloat

    init(annotation: Annotation, scale: CGFloat) {
        self.annotation = annotation
        self.scale = scale
    }

    func draw(_ layer: CALayer, in ctx: CGContext) {
        // The layer sits in a geometry-flipped (y-down) hierarchy; make the context y-down too
        // if Core Animation handed us a y-up one, then move to the text's own origin.
        if !layer.contentsAreFlipped() {
            ctx.translateBy(x: 0, y: layer.bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.translateBy(x: -layer.frame.minX, y: -layer.frame.minY)
        AnnotationRenderer.draw(annotation, in: ctx, scale: scale)
    }

    func action(for layer: CALayer, forKey event: String) -> (any CAAction)? { NSNull() }
}
