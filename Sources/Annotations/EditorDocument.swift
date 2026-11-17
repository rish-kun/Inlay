import CoreGraphics
import Foundation

/// The editable state of a capture: an immutable base image (not stored here),
/// value-type annotations and a crop rect. Undo stores ops, never images.
public struct EditorDocument: Sendable {
    /// Swaps width and height with each quarter turn (`EditOp.rotate`).
    public private(set) var imageSize: CGSize
    /// Capture pixels per point; annotation sizes scale by it.
    public let scale: CGFloat
    public private(set) var annotations: [Annotation] = []
    public private(set) var cropRect: CGRect
    /// Spotlight dim strength, 1…9: the dim is `spotlightDarkness × 10%` black.
    public private(set) var spotlightDarkness = 5
    /// The exported image is the crop scaled by this (resize presets).
    public private(set) var outputScale: CGFloat = 1
    public private(set) var backdrop: Backdrop?
    /// Annotations a crop cut through: they no longer push the canvas past the crop, until
    /// they're edited again (see `canvasRect`).
    public private(set) var clipped: Set<UUID> = []
    /// How far the canvas can grow past the image on each side, in points (as in Shottr).
    public static let maxExtension: CGFloat = 6000
    /// Enlarged exports above this many pixels are refused (400% of a 5K capture is ~945 MP).
    /// Exports no bigger than the source itself (a tall scrolling capture) are always allowed.
    public static let maxOutputPixels: CGFloat = 100_000_000

    /// The largest export this document allows: the cap, or the source with room for a backdrop.
    public var outputPixelLimit: CGFloat {
        max(Self.maxOutputPixels, imageSize.width * imageSize.height * 1.5)
    }

    /// `index` remembers where a removed annotation sat, so undo restores z-order; `clipped`,
    /// what the crop had cut before a crop or an edit changed that.
    private struct Entry: Sendable {
        var op: EditOp
        var index: Int?
        var clipped: Set<UUID>?
    }
    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []

    public init(imageSize: CGSize, scale: CGFloat = 1) {
        self.imageSize = imageSize
        self.scale = scale
        self.cropRect = CGRect(origin: .zero, size: imageSize)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    /// What `undo()` / `redo()` would act on next.
    public var nextUndo: EditOp? { undoStack.last?.op }
    public var nextRedo: EditOp? { redoStack.last?.op }

    public mutating func apply(_ op: EditOp) {
        undoStack.append(perform(op))
        redoStack.removeAll()
    }

    @discardableResult
    public mutating func undo() -> EditOp? {
        guard let entry = undoStack.popLast() else { return nil }
        switch entry.op {
        case .add(let a): annotations.removeAll { $0.id == a.id }
        case .remove(let a): annotations.insert(a, at: min(entry.index ?? annotations.count, annotations.count))
        case .update(let old, _): replace(old)
        case .crop(let old, _): cropRect = old
        case .spotlightDarkness(let old, _): spotlightDarkness = old
        case .resize(let old, _): outputScale = old
        case .backdrop(let old, _): backdrop = old
        case .rotate(let clockwise): rotate(clockwise: !clockwise)
        }
        if let c = entry.clipped { clipped = c }
        redoStack.append(entry)
        return entry.op
    }

    @discardableResult
    public mutating func redo() -> EditOp? {
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(perform(entry.op))
        return entry.op
    }

    /// The exported image's size in pixels.
    public var outputSize: CGSize {
        let c = canvasSize
        return CGSize(width: (c.width * outputScale).rounded(), height: (c.height * outputScale).rounded())
    }

    /// The picture before output scaling: the canvas, or the canvas on its backdrop.
    public var canvasSize: CGSize {
        let content = canvasRect
        return backdrop.map { BackdropRenderer.layout(contentSize: content.size, backdrop: $0, scale: scale).canvas } ?? content.size
    }

    public var backdropLayout: BackdropLayout? {
        backdrop.map { BackdropRenderer.layout(contentSize: canvasRect.size, backdrop: $0, scale: scale) }
    }

    /// Where the canvas may reach: the image and `maxExtension` around it, in image pixels.
    public var extentLimit: CGRect {
        let m = Self.maxExtension * scale
        return CGRect(origin: .zero, size: imageSize).insetBy(dx: -m, dy: -m)
    }

    /// What the output shows, in image pixels (top-left origin; it can reach past the image): the
    /// crop, grown to take in every annotation reaching outside it but those the crop cut, within
    /// `extentLimit`. Past the image the canvas is transparent.
    public var canvasRect: CGRect { canvasRect(including: nil) }

    /// The canvas with `live` (an annotation being drawn, or a drag's moved copy of one) in it.
    public func canvasRect(including live: Annotation?) -> CGRect {
        let image = CGRect(origin: .zero, size: imageSize)
        var r = cropRect.integral
        for a in annotations where a.id != live?.id && !clipped.contains(a.id) {
            r = r.union(AnnotationGeometry.extent(a, scale: scale, imageRect: image))
        }
        if let live { r = r.union(AnnotationGeometry.extent(live, scale: scale, imageRect: image)) }
        return r.intersection(extentLimit).integral
    }

    /// Whether exporting at `scale` stays within `maxOutputPixels`.
    public func allowsOutputScale(_ scale: CGFloat) -> Bool {
        canvasSize.width * scale * canvasSize.height * scale <= outputPixelLimit
    }

    /// What Rasterize bakes into the new base image (image pixels): the image and the canvas.
    public var rasterizeRect: CGRect { CGRect(origin: .zero, size: imageSize).union(canvasRect) }

    /// The document after Rasterize: the caller bakes the image and annotations within
    /// `rasterizeRect` into a new base image of that size, so the annotations and the undo history
    /// go; the output (now a crop of the new image), output scale and backdrop stay.
    public func rasterized() -> EditorDocument {
        let rect = rasterizeRect
        var d = EditorDocument(imageSize: rect.size, scale: scale)
        d.cropRect = canvasRect.offsetBy(dx: -rect.minX, dy: -rect.minY)
        d.outputScale = outputScale
        d.backdrop = backdrop
        return d
    }

    /// The number the next Counter gets: one past the highest so far.
    public var nextCounterNumber: Int {
        annotations.reduce(0) { m, a in
            if case .counter(_, let n) = a.shape { return max(m, n) }
            return m
        } + 1
    }

    /// Topmost annotation under `p` (image pixels).
    public func annotation(at p: CGPoint, tolerance: CGFloat) -> Annotation? {
        annotations.last { AnnotationGeometry.hitTest($0, p, tolerance: tolerance, scale: scale) }
    }

    private mutating func perform(_ op: EditOp) -> Entry {
        switch op {
        case .add(let a):
            annotations.append(a)
            return Entry(op: op, index: nil)
        case .remove(let a):
            let i = annotations.firstIndex { $0.id == a.id }
            if let i { annotations.remove(at: i) }
            return Entry(op: op, index: i)
        case .update(_, let new):
            replace(new)
            let before = clipped
            return Entry(op: op, index: nil, clipped: clipped.remove(new.id) == nil ? nil : before)
        case .crop(_, let new):
            let before = clipped
            cropRect = new
            // Whatever reaches outside the new crop is cut by it.
            let image = CGRect(origin: .zero, size: imageSize), kept = new.integral
            clipped = Set(annotations.filter { !kept.contains(AnnotationGeometry.extent($0, scale: scale, imageRect: image)) }.map(\.id))
            return Entry(op: op, index: nil, clipped: before)
        case .spotlightDarkness(_, let new):
            spotlightDarkness = min(max(new, 1), 9)
            return Entry(op: op, index: nil)
        case .resize(_, let new):
            outputScale = new
            return Entry(op: op, index: nil)
        case .backdrop(_, let new):
            backdrop = new
            return Entry(op: op, index: nil)
        case .rotate(let clockwise):
            rotate(clockwise: clockwise)
            return Entry(op: op, index: nil)
        }
    }

    /// Turns the crop and every annotation with the image. Undo history needs no change: the
    /// edits before a turn are only undone (or redone) while the turn itself is undone.
    private mutating func rotate(clockwise: Bool) {
        let size = imageSize
        annotations = annotations.map { AnnotationEditing.rotated($0, clockwise: clockwise, imageSize: size, scale: scale) }
        cropRect = AnnotationEditing.rotated(cropRect, clockwise: clockwise, imageSize: size)
        imageSize = CGSize(width: size.height, height: size.width)
    }

    private mutating func replace(_ a: Annotation) {
        if let i = annotations.firstIndex(where: { $0.id == a.id }) { annotations[i] = a }
    }
}

extension EditorDocument {
    /// What Restore Previous Capture keeps of a document: everything but the undo history.
    public struct Snapshot: Codable, Equatable, Sendable {
        public var imageSize: CGSize
        public var scale: CGFloat
        public var annotations: [Annotation]
        public var cropRect: CGRect
        public var spotlightDarkness: Int
        public var outputScale: CGFloat
        public var backdrop: Backdrop?
        /// Absent in snapshots from before the canvas could extend.
        public var clipped: Set<UUID>?
    }

    public var snapshot: Snapshot {
        Snapshot(imageSize: imageSize, scale: scale, annotations: annotations, cropRect: cropRect,
                 spotlightDarkness: spotlightDarkness, outputScale: outputScale, backdrop: backdrop, clipped: clipped.isEmpty ? nil : clipped)
    }

    /// A document as `snapshot` left it, with no undo history.
    public init(restoring s: Snapshot) {
        self.init(imageSize: s.imageSize, scale: s.scale)
        annotations = s.annotations
        cropRect = s.cropRect
        spotlightDarkness = s.spotlightDarkness
        outputScale = s.outputScale
        backdrop = s.backdrop
        clipped = s.clipped ?? []
    }
}
