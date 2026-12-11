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
    /// The effects stack over the screenshot's pixels, applied in order (`ImageEffect`).
    public private(set) var effects: [ImageEffect] = []
    /// The screenshot's plain margins, for a backdrop's Auto-balance: measured from the pixels by
    /// the editor (the document has none), not part of the undo history.
    public private(set) var backdropBalance = Backdrop.Balance.zero
    /// Annotations a crop cut through, each with the crop that cut it (image pixels): they're
    /// drawn only inside it and no longer push the canvas past the crop, until they're edited
    /// again (see `canvasRect`).
    public private(set) var clips: [UUID: CGRect] = [:]
    /// What the output shows, in image pixels (top-left origin; it can reach past the image): the
    /// crop, grown to take in every annotation reaching outside it but those the crop cut, within
    /// `extentLimit` and the output cap. Past the image the canvas is transparent. Kept up to date
    /// by every edit, so reading it (several times per drag event) costs nothing.
    public private(set) var canvasRect: CGRect
    /// Each annotation's `AnnotationGeometry.extent`, kept with the document (text measures
    /// with Core Text, too slow to repeat for every annotation on every drag event).
    private var extents: [UUID: CGRect] = [:]
    /// How far the canvas can grow past the image on each side, in points (as in Shottr).
    public static let maxExtension: CGFloat = 6000
    /// Enlarged exports above this many pixels are refused (400% of a 5K capture is ~945 MP).
    /// Exports no bigger than the source itself (a tall scrolling capture) are always allowed.
    public static let maxOutputPixels: CGFloat = 100_000_000

    /// The largest export this document allows: the cap, or the source with room for a backdrop.
    public var outputPixelLimit: CGFloat {
        max(Self.maxOutputPixels, imageSize.width * imageSize.height * 1.5)
    }

    /// `index` remembers where a removed annotation sat, so undo restores z-order; `clips`,
    /// what the crop had cut before a crop or an edit changed that.
    private struct Entry: Sendable {
        var op: EditOp
        var index: Int?
        var clips: [UUID: CGRect]?
        /// Undone and redone together with the entry before it (`apply(group:)`).
        var joined = false
    }
    private var undoStack: [Entry] = []
    private var redoStack: [Entry] = []

    public init(imageSize: CGSize, scale: CGFloat = 1) {
        self.imageSize = imageSize
        self.scale = scale
        self.cropRect = CGRect(origin: .zero, size: imageSize)
        self.canvasRect = cropRect
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    /// Changes on each stack (a group counts each of its changes): one shrinking tells a step was taken.
    public var undoDepth: Int { undoStack.count }
    public var redoDepth: Int { redoStack.count }
    /// What `undo()` / `redo()` would act on next.
    public var nextUndo: EditOp? { undoStack.last?.op }
    public var nextRedo: EditOp? { redoStack.last?.op }

    public mutating func apply(_ op: EditOp) {
        undoStack.append(perform(op))
        redoStack.removeAll()
        refreshCanvas()
    }

    /// Several changes as one undo step (a per-app style: its backdrop and its effects, which a
    /// single Undo must take back together). Nothing for an empty list.
    public mutating func apply(group ops: [EditOp]) {
        for (i, op) in ops.enumerated() {
            var entry = perform(op)
            entry.joined = i > 0
            undoStack.append(entry)
        }
        guard !ops.isEmpty else { return }
        redoStack.removeAll()
        refreshCanvas()
    }

    /// Changes an annotation as part of the last step when that step was an update of it (and
    /// nothing has been undone since): a gesture that keeps adjusting one thing, such as
    /// ⌥-scrolling a callout's zoom, stays one step that a single Undo takes back. Otherwise it's
    /// a new step, as `apply(.update)`.
    public mutating func amendLastUpdate(to new: Annotation) {
        guard let current = annotations.first(where: { $0.id == new.id }) else { return }
        if redoStack.isEmpty, let last = undoStack.last, !last.joined, case .update(let old, let was) = last.op, was == current {
            replace(new)
            undoStack[undoStack.count - 1].op = .update(old: old, new: new)
            refreshCanvas()
            return
        }
        apply(.update(old: current, new: new))
    }

    /// Undoes the last step: one change, or every change of a group. Returns the last one undone.
    @discardableResult
    public mutating func undo() -> EditOp? {
        guard var op = undoOne() else { return nil }
        while redoStack.last?.joined == true, let next = undoOne() { op = next }
        return op
    }

    private mutating func undoOne() -> EditOp? {
        guard let entry = undoStack.popLast() else { return nil }
        switch entry.op {
        case .add(let a): annotations.removeAll { $0.id == a.id }
        case .remove(let a): annotations.insert(a, at: min(entry.index ?? annotations.count, annotations.count))
        case .update(let old, _): replace(old)
        case .crop(let old, _): cropRect = old
        case .spotlightDarkness(let old, _): spotlightDarkness = old
        case .resize(let old, _): outputScale = old
        case .backdrop(let old, _): backdrop = old
        case .effects(let old, _): effects = old
        case .rotate(let clockwise): rotate(clockwise: !clockwise)
        case .reorder(let id, let from, _): move(id, to: from)
        }
        if let c = entry.clips { clips = c }
        redoStack.append(entry)
        refreshCanvas()
        return entry.op
    }

    @discardableResult
    public mutating func redo() -> EditOp? {
        guard let first = redoStack.popLast() else { return nil }
        var op = first.op
        undoStack.append(perform(first.op))
        // The rest of its group lies under it, each marked as joined to the one before.
        while redoStack.last?.joined == true, let entry = redoStack.popLast() {
            var redone = perform(entry.op)
            redone.joined = true
            undoStack.append(redone)
            op = entry.op
        }
        refreshCanvas()
        return op
    }

    /// The exported image's size in pixels.
    public var outputSize: CGSize {
        let c = canvasSize
        return CGSize(width: (c.width * outputScale).rounded(), height: (c.height * outputScale).rounded())
    }

    /// The picture before output scaling: the canvas, or the canvas on its backdrop.
    public var canvasSize: CGSize {
        backdropLayout?.canvas ?? canvasRect.size
    }

    public var backdropLayout: BackdropLayout? {
        backdrop.map { BackdropRenderer.layout(contentSize: canvasRect.size, backdrop: $0, scale: scale, balance: backdropBalance,
                                               screen: shownRect.offsetBy(dx: -canvasRect.minX, dy: -canvasRect.minY)) }
    }

    /// Sets the plain margins Auto-balance evens out (`backdropBalance`).
    public mutating func setBackdropBalance(_ balance: Backdrop.Balance) {
        backdropBalance = balance
    }

    /// Where the canvas may reach: the image and `maxExtension` around it, in image pixels.
    public var extentLimit: CGRect {
        let m = Self.maxExtension * scale
        return CGRect(origin: .zero, size: imageSize).insetBy(dx: -m, dy: -m)
    }

    /// The canvas with `live` (an annotation being drawn, or a drag's moved copy of one) in it,
    /// and `extra` (image pixels: text being typed, as its entry box lays it out).
    public func canvasRect(including live: Annotation?, reaching extra: CGRect = .null) -> CGRect {
        guard let live else { return canvasRect }
        return canvas(excluding: live.id).union(AnnotationGeometry.extent(live, scale: scale, imageRect: CGRect(origin: .zero, size: imageSize)))
            .union(extra).fittingOutput(self)
    }

    /// The crop grown by every annotation's extent but `id`'s and the cut ones' (before the limits).
    private func canvas(excluding id: UUID?) -> CGRect {
        var r = cropRect.integral
        for (k, e) in extents where k != id && clips[k] == nil { r = r.union(e) }
        return r
    }

    /// Measures every annotation again and sets `canvasRect`: after each edit.
    private mutating func refreshCanvas() {
        let image = CGRect(origin: .zero, size: imageSize)
        extents = Dictionary(annotations.map { ($0.id, AnnotationGeometry.extent($0, scale: scale, imageRect: image)) }, uniquingKeysWith: { a, _ in a })
        canvasRect = canvas(excluding: nil).fittingOutput(self)
    }

    /// The output's pixel count for a canvas of `content` (image pixels), backdrop and output scale included.
    func outputPixels(content: CGSize) -> CGFloat {
        let c = backdrop.map { BackdropRenderer.layout(contentSize: content, backdrop: $0, scale: scale, balance: backdropBalance).canvas } ?? content
        return (c.width * outputScale).rounded() * (c.height * outputScale).rounded()
    }

    /// Whether the export fits `outputPixelLimit`: Copy and Save check this first, so a copy that
    /// would fail never clears the clipboard.
    public var fitsOutputLimit: Bool { outputSize.width * outputSize.height <= outputPixelLimit }

    /// Whether exporting at `scale` stays within `maxOutputPixels`.
    public func allowsOutputScale(_ scale: CGFloat) -> Bool {
        canvasSize.width * scale * canvasSize.height * scale <= outputPixelLimit
    }

    /// The part of the image the output shows (image pixels): the crop within the image. Past it,
    /// the canvas is extension (`ExtendedCanvas`).
    public var shownRect: CGRect {
        cropRect.integral.intersection(CGRect(origin: .zero, size: imageSize)).intersection(canvasRect)
    }

    /// What Rasterize bakes into the new base image (image pixels): the image and the canvas.
    /// The image's pixels that the canvas covers but the crop cut stay cut (`Exporter.rasterize`).
    public var rasterizeRect: CGRect { CGRect(origin: .zero, size: imageSize).union(canvasRect) }

    /// The document after Rasterize: the caller bakes the image and annotations within
    /// `rasterizeRect` into a new base image of that size, so the annotations and the undo history
    /// go; the output (now a crop of the new image), output scale and backdrop stay. The effects go
    /// too: the new image has them baked in.
    public func rasterized() -> EditorDocument {
        let rect = rasterizeRect
        var d = EditorDocument(imageSize: rect.size, scale: scale)
        d.cropRect = canvasRect.offsetBy(dx: -rect.minX, dy: -rect.minY)
        d.outputScale = outputScale
        d.backdrop = backdrop
        d.refreshCanvas()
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
            let before = clips
            return Entry(op: op, index: nil, clips: clips.removeValue(forKey: new.id) == nil ? nil : before)
        case .crop(_, let new):
            let before = clips
            cropRect = new
            // Whatever reaches outside the new crop is cut by it, there.
            let kept = new.integral
            clips = [:]
            for a in annotations where !(extents[a.id].map { $0.isNull || kept.contains($0) } ?? true) { clips[a.id] = kept }
            return Entry(op: op, index: nil, clips: before)
        case .spotlightDarkness(_, let new):
            spotlightDarkness = min(max(new, 1), 9)
            return Entry(op: op, index: nil)
        case .resize(_, let new):
            outputScale = new
            return Entry(op: op, index: nil)
        case .backdrop(_, let new):
            backdrop = new
            return Entry(op: op, index: nil)
        case .effects(_, let new):
            effects = new
            return Entry(op: op, index: nil)
        case .rotate(let clockwise):
            rotate(clockwise: clockwise)
            return Entry(op: op, index: nil)
        case .reorder(let id, _, let to):
            move(id, to: to)
            return Entry(op: op, index: nil)
        }
    }

    /// Puts annotation `id` at `index` in the z-order (clamped); nothing if it isn't there.
    private mutating func move(_ id: UUID, to index: Int) {
        guard let i = annotations.firstIndex(where: { $0.id == id }) else { return }
        let a = annotations.remove(at: i)
        annotations.insert(a, at: min(max(index, 0), annotations.count))
    }

    /// Turns the crop and every annotation with the image. Undo history needs no change: the
    /// edits before a turn are only undone (or redone) while the turn itself is undone.
    private mutating func rotate(clockwise: Bool) {
        let size = imageSize
        annotations = annotations.map { AnnotationEditing.rotated($0, clockwise: clockwise, imageSize: size, scale: scale) }
        cropRect = AnnotationEditing.rotated(cropRect, clockwise: clockwise, imageSize: size)
        clips = clips.mapValues { AnnotationEditing.rotated($0, clockwise: clockwise, imageSize: size) }
        effects = effects.map { $0.rotated(clockwise: clockwise, imageSize: size) }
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
        /// What the crop cut (round 12's snapshots, cut at their crop); absent before the canvas could extend.
        public var clipped: Set<UUID>?
        /// What the crop cut, each with the crop that cut it.
        public var clips: [UUID: CGRect]?
        /// The effects stack; absent before effects existed, and when there are none.
        public var effects: [ImageEffect]?
    }

    public var snapshot: Snapshot {
        let kept = clips.filter { id, _ in annotations.contains { $0.id == id } }
        return Snapshot(imageSize: imageSize, scale: scale, annotations: annotations, cropRect: cropRect, spotlightDarkness: spotlightDarkness,
                        outputScale: outputScale, backdrop: backdrop, clipped: nil, clips: kept.isEmpty ? nil : kept,
                        effects: effects.isEmpty ? nil : effects)
    }

    /// A document as `snapshot` left it, with no undo history.
    public init(restoring s: Snapshot) {
        self.init(imageSize: s.imageSize, scale: s.scale)
        annotations = s.annotations
        cropRect = s.cropRect
        spotlightDarkness = s.spotlightDarkness
        outputScale = s.outputScale
        backdrop = s.backdrop
        effects = s.effects ?? []
        clips = s.clips ?? Dictionary((s.clipped ?? []).map { ($0, s.cropRect.integral) }, uniquingKeysWith: { a, _ in a })
        refreshCanvas()
    }
}

extension CGRect {
    /// The canvas `self` within `doc`'s extent limit and output cap: past the cap, the growth
    /// around the crop shrinks evenly until the output fits (an export over it is refused).
    fileprivate func fittingOutput(_ doc: EditorDocument) -> CGRect {
        let r = intersection(doc.extentLimit).integral
        let limit = doc.outputPixelLimit
        guard doc.outputPixels(content: r.size) > limit else { return r }
        let crop = doc.cropRect.integral.intersection(r)
        guard !crop.isNull else { return r }
        func grown(_ t: CGFloat) -> CGRect {
            // Rounded inwards: still holds the (integral) crop, never over the cap.
            let x0 = (crop.minX + (r.minX - crop.minX) * t).rounded(.up), y0 = (crop.minY + (r.minY - crop.minY) * t).rounded(.up)
            let x1 = (crop.maxX + (r.maxX - crop.maxX) * t).rounded(.down), y1 = (crop.maxY + (r.maxY - crop.maxY) * t).rounded(.down)
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        var lo: CGFloat = 0, hi: CGFloat = 1
        for _ in 0..<24 {
            let t = (lo + hi) / 2
            if doc.outputPixels(content: grown(t).size) <= limit { lo = t } else { hi = t }
        }
        return grown(lo)
    }
}
