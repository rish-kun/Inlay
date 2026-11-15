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

    private func makePatchLayer() -> CALayer {
        let layer = CALayer()
        layer.actions = Self.noActions
        layer.magnificationFilter = .nearest
        container.addSublayer(layer)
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
        case .highlight, .magnifier: true
        default: false
        }
    }

    /// Text and counters are drawn by the shared renderer into a layer sized to them;
    /// everything else is a vector shape layer.
    var isDrawnAsBitmap: Bool {
        switch self {
        case .text, .counter: true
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
