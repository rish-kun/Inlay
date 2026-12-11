import CoreGraphics
import Foundation
import Annotations

/// What the canvas should show while a tool gesture is in progress.
enum ToolFeedback {
    case preview(Annotation)
    case cropPreview(CGRect)
    case moving(Annotation)
    case none
}

/// Turns one mouse gesture (down → drags → up) into an edit. Points are image pixels.
/// A drag that starts on an existing annotation moves it; otherwise it draws a new shape
/// (or, for Select & Crop, a crop rect).
@MainActor
final class ToolController {
    let tool: Tool
    let style: AnnotationStyle
    /// The crop rect left by a crop-tool drag, committed with Return.
    private(set) var pendingCrop: CGRect?

    private enum Gesture {
        case creating(start: CGPoint, current: CGPoint, points: [CGPoint], shift: Bool)
        case moving(original: Annotation, start: CGPoint, current: CGPoint)
        /// Dragging a handle; `origin` is where the handle was, so the grab offset is kept.
        case reshaping(original: Annotation, handle: Handle, origin: CGPoint, start: CGPoint)
        /// Dragging edges of a pending crop.
        case adjustingCrop(original: CGRect, edges: CropEdges, start: CGPoint)
    }
    private var gesture: Gesture?
    /// One id per drawing gesture, so the preview and the committed shape match
    /// (hand-drawn wobble is seeded from the id).
    private let gestureID = UUID()
    private var heldStill = false
    private static let minimumSize: CGFloat = 2

    /// The number a Counter click places.
    let counterNumber: Int

    /// Image pixels the pointer may wander while still counting as held still (3 pt).
    let holdTolerance: CGFloat
    /// The capture's pixels per point.
    let scale: CGFloat
    /// Where a new callout's lens may go (the canvas), so it never grows the canvas by itself.
    var placementBounds = CGRect.null
    /// Where the image is busy, so a new callout's lens goes over empty space.
    var placementMap: DetailMap?
    /// Whether Shift was down at the end of the gesture (constrained shapes aren't snapped).
    private(set) var usedShift = false
    /// A ⌥-drag on an annotation: it drags out a copy (new id, a Counter renumbered) and leaves the original.
    private(set) var duplicating = false
    private var holdAnchor: CGPoint?
    private var lastMoveTime: TimeInterval = 0
    /// How long the pointer must rest before release to turn a freehand stroke into a shape.
    static let holdToCorrect: TimeInterval = 0.5

    init(tool: Tool, style: AnnotationStyle, counterNumber: Int = 1, scale: CGFloat = 1) {
        self.tool = tool
        self.style = style
        self.counterNumber = counterNumber
        holdTolerance = 3 * scale
        self.scale = scale
    }

    func mouseDown(_ p: CGPoint, shift: Bool, hit: Annotation?, handle: (Annotation, Handle)? = nil, duplicate: Bool = false) -> ToolFeedback {
        if let (a, h) = handle, let origin = AnnotationEditing.handles(for: a).first(where: { $0.0 == h })?.1 {
            gesture = .reshaping(original: a, handle: h, origin: origin, start: p)
            return .moving(a)
        }
        if var hit {
            if duplicate {
                duplicating = true
                hit.id = gestureID
                if case .counter(let c, _) = hit.shape { hit.shape = .counter(center: c, number: counterNumber) }
            }
            gesture = .moving(original: hit, start: p, current: p)
            return duplicating ? .none : .moving(hit)
        }
        gesture = .creating(start: p, current: p, points: [p], shift: shift)
        return .none
    }

    /// Starts dragging `edges` of the pending crop `rect` from `p`.
    func beginCropAdjust(_ rect: CGRect, edges: CropEdges, at p: CGPoint) {
        pendingCrop = rect
        gesture = .adjustingCrop(original: rect, edges: edges, start: p)
    }

    /// The gesture moves edges of a pending crop (not snapped to the image's content on release).
    var adjustsCrop: Bool { if case .adjustingCrop = gesture { true } else { false } }

    /// The gesture draws or adjusts a crop: dragging past the canvas's visible edge scrolls it.
    var cropping: Bool {
        switch gesture {
        case .adjustingCrop: true
        case .creating: tool == .crop
        default: false
        }
    }

    func mouseDragged(_ p: CGPoint, shift: Bool, time: TimeInterval = 0) -> ToolFeedback {
        usedShift = shift
        if let anchor = holdAnchor, hypot(p.x - anchor.x, p.y - anchor.y) <= holdTolerance {
            // Resting: keep the time the pointer arrived here.
        } else {
            holdAnchor = p
            lastMoveTime = time
        }
        switch gesture {
        case .creating(let start, _, var points, _):
            if let last = points.last, hypot(p.x - last.x, p.y - last.y) >= 1.5 { points.append(p) }
            gesture = .creating(start: start, current: p, points: points, shift: shift)
            if tool == .crop {
                let r = rect(start, p, square: false)
                pendingCrop = r
                return .cropPreview(r)
            }
            return annotation().map(ToolFeedback.preview) ?? .none
        case .moving(let original, let start, _):
            gesture = .moving(original: original, start: start, current: p)
            let moved = AnnotationEditing.dragged(original, dx: p.x - start.x, dy: p.y - start.y)
            return duplicating ? .preview(moved) : .moving(moved)
        case .reshaping(let original, let handle, let origin, let start):
            return .moving(reshaped(original, handle, origin, start, p, shift: shift))
        case .adjustingCrop(let original, let edges, let start):
            let r = edges.moved(original, dx: p.x - start.x, dy: p.y - start.y)
            pendingCrop = r
            return .cropPreview(r)
        case nil:
            return .none
        }
    }

    private var lastShift = false

    private func reshaped(_ a: Annotation, _ h: Handle, _ origin: CGPoint, _ start: CGPoint, _ p: CGPoint, shift: Bool) -> Annotation {
        lastShift = shift
        let target = CGPoint(x: origin.x + p.x - start.x, y: origin.y + p.y - start.y)
        return AnnotationEditing.reshaped(a, handle: h, to: target, constrain: shift)
    }

    func mouseUp(_ p: CGPoint, time: TimeInterval = 0) -> EditOp? {
        heldStill = time > 0 && lastMoveTime > 0 && time - lastMoveTime >= Self.holdToCorrect
        defer { gesture = nil }
        switch gesture {
        case .creating(let start, _, let points, let shift):
            gesture = .creating(start: start, current: p, points: points, shift: shift)
            if tool == .crop {
                let r = rect(start, p, square: false)
                pendingCrop = r.width >= Self.minimumSize && r.height >= Self.minimumSize ? r : nil
                return nil
            }
            if tool == .counter {
                return .add(Annotation(id: gestureID, shape: .counter(center: start, number: counterNumber), style: style))
            }
            return annotation().map(EditOp.add)
        case .moving(let original, let start, _):
            let dx = p.x - start.x, dy = p.y - start.y
            guard dx != 0 || dy != 0 else { return nil }
            let moved = AnnotationEditing.dragged(original, dx: dx, dy: dy)
            return duplicating ? .add(moved) : .update(old: original, new: moved)
        case .reshaping(let original, let handle, let origin, let start):
            let new = reshaped(original, handle, origin, start, p, shift: lastShift)
            return new == original ? nil : .update(old: original, new: new)
        case .adjustingCrop(let original, let edges, let start):
            pendingCrop = edges.moved(original, dx: p.x - start.x, dy: p.y - start.y)
            return nil
        case nil:
            return nil
        }
    }

    // MARK: - Shapes

    /// The shape for the current gesture, or nil while it's too small to be intentional.
    private func annotation() -> Annotation? {
        guard case .creating(let start, let end, let points, let shift) = gesture else { return nil }
        let shape: Shape
        switch tool {
        case .arrow, .line:
            let to = shift ? AnnotationEditing.snapped45(from: start, to: end) : end
            guard hypot(to.x - start.x, to.y - start.y) >= Self.minimumSize else { return nil }
            // A curved arrow starts straight, with its bend handle at the middle.
            let mid = style.arrow == .curved ? CGPoint(x: (start.x + to.x) / 2, y: (start.y + to.y) / 2) : nil
            shape = tool == .arrow ? .arrow(from: start, to: to, control: mid) : .line(from: start, to: to)
        case .blur:
            let r = rect(start, end, square: shift)
            guard r.width >= Self.minimumSize * 2, r.height >= Self.minimumSize * 2 else { return nil }
            shape = .conceal(r, mode: style.conceal, regions: [])
        case .rectangle, .oval, .highlighter, .spotlight:
            let r = rect(start, end, square: shift)
            guard r.width >= Self.minimumSize || r.height >= Self.minimumSize else { return nil }
            // A flat spotlight would dim everything with no visible hole; a flat highlight is invisible.
            if tool == .spotlight || tool == .highlighter, r.width < Self.minimumSize * 2 || r.height < Self.minimumSize * 2 { return nil }
            switch tool {
            case .rectangle: shape = .rect(r)
            case .oval: shape = .oval(r)
            case .highlighter: shape = .highlight(r)
            default: shape = .spotlight(r, oval: style.spotlightOval)
            }
        case .magnifier where style.magnifier.mode != .loupe:
            // Drag over the detail: a callout's lens shows it beside it, a lift raises it in place.
            let r = rect(start, end, square: shift)
            guard r.width >= Self.minimumSize * 2, r.height >= Self.minimumSize * 2 else { return nil }
            let o = style.magnifier, lift = o.mode == .lift
            let bounds = placementBounds.isNull ? r.insetBy(dx: -r.width * 4, dy: -r.height * 4) : placementBounds
            shape = MagnifierCallout.shape(detail: r, zoom: lift ? style.liftZoom : style.magnifierZoom, lens: lift ? .rounded : o.lens,
                                           connector: o.connector, look: lift ? .lift : o.glass ? .glass : .ring,
                                           canvas: bounds, scale: scale, map: placementMap)
        case .magnifier:
            // Drag out from the lens centre.
            let radius = hypot(end.x - start.x, end.y - start.y)
            guard radius >= Self.minimumSize * 2 else { return nil }
            shape = .magnifier(center: start, radius: radius, zoom: style.magnifierZoom)
        case .freehand:
            var pts = points
            if pts.last != end { pts.append(end) }
            let box = pts.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            guard box.width >= Self.minimumSize || box.height >= Self.minimumSize else { return nil }
            // Hold still before releasing and the stroke becomes the shape it resembles.
            shape = heldStill ? (ShapeRecognizer.recognize(pts) ?? .freehand(pts)) : .freehand(pts)
        default:
            return nil
        }
        return Annotation(id: gestureID, shape: shape, style: style)
    }

    private func rect(_ a: CGPoint, _ b: CGPoint, square: Bool) -> CGRect {
        var dx = b.x - a.x, dy = b.y - a.y
        if square {
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        return CGRect(x: a.x, y: a.y, width: dx, height: dy).standardized
    }
}
