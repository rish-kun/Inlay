import CoreGraphics

/// The editable state of a capture: an immutable base image (not stored here),
/// value-type annotations and a crop rect. Undo stores ops, never images.
public struct EditorDocument: Sendable {
    public let imageSize: CGSize
    /// Capture pixels per point; annotation sizes scale by it.
    public let scale: CGFloat
    public private(set) var annotations: [Annotation] = []
    public private(set) var cropRect: CGRect
    /// Spotlight dim strength, 1…9: the dim is `spotlightDarkness × 10%` black.
    public private(set) var spotlightDarkness = 5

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
        }
    }

    private mutating func replace(_ a: Annotation) {
        if let i = annotations.firstIndex(where: { $0.id == a.id }) { annotations[i] = a }
    }
}
