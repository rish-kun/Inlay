import CoreGraphics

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
    /// Enlarged exports above this many pixels are refused (400% of a 5K capture is ~945 MP).
    /// Exports no bigger than the source itself (a tall scrolling capture) are always allowed.
    public static let maxOutputPixels: CGFloat = 100_000_000

    /// The largest export this document allows: the cap, or the source with room for a backdrop.
    public var outputPixelLimit: CGFloat {
        max(Self.maxOutputPixels, imageSize.width * imageSize.height * 1.5)
    }

    /// `index` remembers where a removed annotation sat, so undo restores z-order.
    private struct Entry: Sendable {
        var op: EditOp
        var index: Int?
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

    /// The picture before output scaling: the crop, or the crop on its backdrop.
    public var canvasSize: CGSize {
        backdropLayout?.canvas ?? cropRect.integral.size
    }

    public var backdropLayout: BackdropLayout? {
        backdrop.map { BackdropRenderer.layout(contentSize: cropRect.integral.size, backdrop: $0, scale: scale) }
    }

    /// Whether exporting at `scale` stays within `maxOutputPixels`.
    public func allowsOutputScale(_ scale: CGFloat) -> Bool {
        canvasSize.width * scale * canvasSize.height * scale <= outputPixelLimit
    }

    /// The document after Rasterize: annotations are baked into a new base image by the
    /// caller, so they and the undo history go; crop and output scale stay.
    public func rasterized() -> EditorDocument {
        var d = EditorDocument(imageSize: imageSize, scale: scale)
        d.cropRect = cropRect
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
            return Entry(op: op, index: nil)
        case .crop(_, let new):
            cropRect = new
            return Entry(op: op, index: nil)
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
    }

    public var snapshot: Snapshot {
        Snapshot(imageSize: imageSize, scale: scale, annotations: annotations, cropRect: cropRect,
                 spotlightDarkness: spotlightDarkness, outputScale: outputScale, backdrop: backdrop)
    }

    /// A document as `snapshot` left it, with no undo history.
    public init(restoring s: Snapshot) {
        self.init(imageSize: s.imageSize, scale: s.scale)
        annotations = s.annotations
        cropRect = s.cropRect
        spotlightDarkness = s.spotlightDarkness
        outputScale = s.outputScale
        backdrop = s.backdrop
    }
}
