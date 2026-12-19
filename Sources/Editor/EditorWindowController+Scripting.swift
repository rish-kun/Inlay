import AppKit
import Annotations
import Imaging
import Recognition
import Recording

/// Why a scripted edit couldn't be made.
public enum ScriptError: Error, Equatable, Sendable {
    /// A text-only blur or erase found no words under its rect (the editor's "No text found" toast).
    case noText
    /// The edit can't be made as asked; the message says why.
    case invalid(String)
    /// It should have worked but didn't (an image couldn't be turned, say).
    case failed(String)
    /// The command was cancelled (timed out, its client hung up) before the edit was made: nothing changed.
    case cancelled
}

/// The editor driven by the command line (`inlay doc …`): every edit goes through `apply`, the
/// path the mouse and keyboard use, so undo and redo, the canvas, history and export behave as
/// for the human's edits. Works the same whether or not the window is on screen; a hidden window
/// never re-fits or activates the app.
extension EditorWindowController {
    // MARK: State

    /// Capture pixels per point.
    public var scriptScale: CGFloat { scale }
    /// The selected annotation, if any.
    public var scriptSelectedID: UUID? { selectedID }
    /// Whether the window has closed (the human closed it, or Copy/Save closed it).
    public var scriptIsClosed: Bool { hasClosed }
    /// Whether the window is on screen.
    public var scriptIsShown: Bool { window?.isVisible == true }
    /// What shows past the image on the canvas and in exports.
    public var scriptExtendedCanvas: ExtendedCanvas { preferences.extendedCanvas }
    /// Maps document pixels (top-left origin) to the exported image's pixels: the canvas's
    /// origin, the screenshot's place on a backdrop, and the export scale (as `Exporter.render`).
    public var scriptExportTransform: CGAffineTransform {
        let d = editorDocument
        let content = d.canvasRect
        var offset = CGPoint.zero
        if let b = d.backdrop, let layout = d.backdropLayout { offset = layout.image(inset: (b.inset * scale).rounded()).origin }
        let canvas = d.canvasSize, out = d.outputSize
        guard canvas.width > 0, canvas.height > 0 else { return .identity }
        return CGAffineTransform(translationX: offset.x - content.minX, y: offset.y - content.minY)
            .concatenating(CGAffineTransform(scaleX: out.width / canvas.width, y: out.height / canvas.height))
    }

    /// The backdrop is a picture fill whose picture couldn't be read, so exports draw its plain
    /// fill. (A hidden editor never toasts about it; the command line reports this instead.)
    public var scriptBackdropPictureUnreadable: Bool {
        guard let b = editorDocument.backdrop, let key = pictureKey(for: b) else { return false }
        return picturesUnavailable.contains(key)
    }

    /// The image a pasted or inserted annotation shows.
    public func scriptAsset(_ id: UUID) -> CGImage? { assets[id] }

    // MARK: Annotations

    /// Adds `a` as a drawing tool would (blurs and highlights kept to the image). A text-only
    /// blur or erase first finds the words under it and fails with `noText` if there are none.
    @discardableResult
    public func scriptAdd(_ a: Annotation, select selecting: Bool = false) async throws(ScriptError) -> Annotation {
        finishTextEditing()
        guard var a = AnnotationGeometry.clampedToImage(a, imageRect: imageBounds) else {
            throw .invalid("The rect doesn't cover any of the image")
        }
        a = try await withWordRegions(a, previous: nil)
        // Cancelled while the words were found: the reply has gone (or will say so); change nothing.
        if Task.isCancelled { throw .cancelled }
        apply(.add(a))
        if selecting { select(a) }
        return a
    }

    /// Replaces the annotation with `new`'s id by `new`: one undo step. A text-only blur whose
    /// rect or mode changed finds its words again.
    @discardableResult
    public func scriptUpdate(_ new: Annotation) async throws(ScriptError) -> Annotation {
        finishTextEditing()
        guard let old = editorDocument.annotations.first(where: { $0.id == new.id }) else { throw .invalid("No such annotation") }
        guard var b = AnnotationGeometry.clampedToImage(new, imageRect: imageBounds) else {
            throw .invalid("The rect doesn't cover any of the image")
        }
        b = try await withWordRegions(b, previous: old)
        if Task.isCancelled { throw .cancelled }
        // Someone (the human, in a shown editor) changed it while the words were being found.
        guard let current = editorDocument.annotations.first(where: { $0.id == new.id }) else { throw .invalid("The annotation was deleted meanwhile") }
        guard current != b else { return b }
        apply(.update(old: current, new: b))
        if selectedID == b.id { select(b) }
        return b
    }

    /// A text-only conceal with its word boxes (found again unless `previous` had them for the
    /// same rect and kind); anything else as it is.
    private func withWordRegions(_ a: Annotation, previous: Annotation?) async throws(ScriptError) -> Annotation {
        guard case .conceal(let r, let mode, _) = a.shape, mode.isTextOnly else {
            // A text-only mode's words go when it becomes a plain one.
            if case .conceal(let r, let mode, let regions) = a.shape, !regions.isEmpty {
                var b = a
                b.shape = .conceal(r, mode: mode, regions: [])
                return b
            }
            return a
        }
        if let previous, case .conceal(let pr, let pm, let regions) = previous.shape, pr == r, pm.isTextOnly, !regions.isEmpty {
            var b = a
            b.shape = .conceal(r, mode: mode, regions: regions)
            return b
        }
        if Task.isCancelled { throw .cancelled }
        let base = baseImage
        // Cancelling the task stops the recognizer.
        let boxes = await OCRProcess.wordBoxes(base, in: r)
        if Task.isCancelled { throw .cancelled }
        guard baseImage === base else { throw .failed("The image changed while words were being found") }
        guard !boxes.isEmpty else { throw .noText }
        var b = a
        b.shape = .conceal(r, mode: mode, regions: boxes)
        return b
    }

    /// Deletes the annotations with these ids, one undo step each. Returns the ones it deleted
    /// (ids already gone are skipped).
    @discardableResult
    public func scriptRemove(_ ids: [UUID]) -> [UUID] {
        finishTextEditing()
        var removed: [UUID] = []
        for id in ids {
            guard let a = editorDocument.annotations.first(where: { $0.id == id }) else { continue }
            apply(.remove(a))
            removed.append(id)
        }
        return removed
    }

    /// Moves annotation `id` to `index` in the z-order (0 = bottom, clamped): one undo step, none
    /// if it's already there. Returns its index, or nil if there's no such annotation.
    @discardableResult
    public func scriptReorder(_ id: UUID, to index: Int) -> Int? {
        finishTextEditing()
        guard let from = editorDocument.annotations.firstIndex(where: { $0.id == id }) else { return nil }
        let to = min(max(index, 0), editorDocument.annotations.count - 1)
        if to != from { apply(.reorder(id: id, from: from, to: to)) }
        return to
    }

    /// Selects the annotation (its handles show while the window is on screen), or nothing.
    public func scriptSelect(_ id: UUID?) {
        select(id.flatMap { id in editorDocument.annotations.first { $0.id == id } })
    }

    /// Undoes up to `steps` edits, as ⌘Z does; returns them, most recent first.
    public func scriptUndo(steps: Int) -> [EditOp] {
        finishTextEditing()
        var undone: [EditOp] = []
        for _ in 0..<max(steps, 0) {
            guard let op = editorDocument.nextUndo else { break }
            let depth = editorDocument.undoDepth
            editorUndo(nil)
            // A turn that couldn't be undone (its pixels) stops here. Depth, not the op: a group
            // (a per-app style) undoes several changes in one step.
            guard editorDocument.undoDepth < depth else { break }
            undone.append(op)
        }
        return undone
    }

    /// Redoes up to `steps` edits, as ⇧⌘Z does; returns them in the order redone.
    public func scriptRedo(steps: Int) -> [EditOp] {
        finishTextEditing()
        var redone: [EditOp] = []
        for _ in 0..<max(steps, 0) {
            guard let op = editorDocument.nextRedo else { break }
            let depth = editorDocument.redoDepth
            editorRedo(nil)
            guard editorDocument.redoDepth < depth else { break }
            redone.append(op)
        }
        return redone
    }

    /// Erases `rect` into its surroundings, as Select & Crop then Delete does: an Erase.
    @discardableResult
    public func scriptErase(_ rect: CGRect) throws(ScriptError) -> Annotation {
        finishTextEditing()
        var s = AnnotationStyle.default
        s.conceal = .erase
        let erase = Annotation(id: UUID(), shape: .conceal(rect.integral, mode: .erase, regions: []), style: s)
        guard let a = AnnotationGeometry.clampedToImage(erase, imageRect: imageBounds) else {
            throw .invalid("The rect doesn't cover any of the image")
        }
        apply(.add(a))
        return a
    }

    /// Paste Image's placement: `image` at `rect`, or centred on `center` (default: the crop's
    /// centre), fitted to 80% of the crop, its size converted from `sourceScale`.
    @discardableResult
    public func scriptInsertImage(_ image: CGImage, sourceScale: CGFloat, rect: CGRect? = nil, center: CGPoint? = nil,
                                  select selecting: Bool = false) -> Annotation {
        finishTextEditing()
        let crop = editorDocument.cropRect
        let r = rect ?? Self.insertedRect(imageSize: CGSize(width: image.width, height: image.height), sourceScale: sourceScale, docScale: scale,
                                          center: center ?? CGPoint(x: crop.midX, y: crop.midY),
                                          limit: CGSize(width: crop.width * 0.8, height: crop.height * 0.8))
        let a = Annotation(id: UUID(), shape: .image(asset: assets.add(image), rect: r), style: .default)
        apply(.add(a))
        if selecting { select(a) }
        return a
    }

    // MARK: Document

    /// Crops to `rect` (image pixels; it may reach past the image, within `extentLimit`), or back
    /// to the whole image (nil). One undo step, none if nothing changes.
    public func scriptCrop(_ rect: CGRect?) throws(ScriptError) {
        finishTextEditing()
        setPendingCrop(nil)
        let target = rect.map { $0.integral.intersection(editorDocument.extentLimit) } ?? imageBounds
        guard !target.isNull, target.width >= 1, target.height >= 1 else { throw .invalid("The crop rect is outside the canvas's limits") }
        if target != editorDocument.cropRect { apply(.crop(old: editorDocument.cropRect, new: target)) }
    }

    /// Image ▸ Rotate: the image, its crop and every annotation a quarter turn (undoable).
    public func scriptRotate(clockwise: Bool) throws(ScriptError) {
        let before = baseImage
        rotate(clockwise: clockwise)
        guard baseImage !== before else { throw .failed("Couldn't rotate the image") }
    }

    /// Image ▸ Rasterize, without its toast. Clears undo.
    public func scriptRasterize() throws(ScriptError) {
        guard !editorDocument.annotations.isEmpty else { throw .invalid("There are no annotations to rasterize") }
        guard rasterizeDocument() else { throw .failed("Couldn't rasterize the image") }
    }

    /// Sets the backdrop (nil: none), one undo step. Unlike the Backdrop tool, it doesn't become
    /// the human's "last backdrop".
    public func scriptSetBackdrop(_ b: Backdrop?) {
        finishTextEditing()
        guard b != editorDocument.backdrop else { return }
        apply(.backdrop(old: editorDocument.backdrop, new: b))
    }

    /// Image ▸ Resize: the export scale (undoable).
    public func scriptSetOutputScale(_ k: CGFloat) throws(ScriptError) {
        finishTextEditing()
        guard k != editorDocument.outputScale else { return }
        guard k > 0, editorDocument.allowsOutputScale(k) else { throw .invalid("That size is too large to export") }
        apply(.resize(old: editorDocument.outputScale, new: k))
    }

    /// The dim all spotlights share, 1…9 (undoable).
    public func scriptSetSpotlightDarkness(_ n: Int) {
        let n = min(max(n, 1), 9)
        guard n != editorDocument.spotlightDarkness else { return }
        apply(.spotlightDarkness(old: editorDocument.spotlightDarkness, new: n))
    }

    /// What shows past the image, for this editor (on the canvas and in exports).
    public func scriptSetExtendedCanvas(_ e: ExtendedCanvas) {
        preferences.extendedCanvas = e
        canvas.extended = e
    }

    // MARK: Output

    /// The image Copy and Save would give, at full resolution. A backdrop picture still loading is
    /// waited for (off the main thread, as Copy does). Nil if it can't be made (too large, or a
    /// picture file that can't be read).
    /// Silent, unlike Save's export: no toast whatever happens (the reply says it).
    public func scriptExport() async -> CGImage? {
        finishTextEditing()
        guard editorDocument.fitsOutputLimit else { return nil }
        guard case .ready(let wallpaper) = await resolvedPicture() else { return nil }
        return Exporter.render(base: baseImage, document: editorDocument, scale: scale, assets: assets, wallpaper: wallpaper,
                               extended: preferences.extendedCanvas, edges: edgeFill, effected: effectsPicture)
    }

    /// The same inputs as Save, without flattening the annotations.
    public func animationSource() async -> AnimationSource? {
        finishTextEditing()
        guard case .ready(let wallpaper) = await resolvedPicture() else { return nil }
        return AnimationSource(base: baseImage, document: editorDocument, assets: assets, wallpaper: wallpaper,
                               extended: preferences.extendedCanvas, edges: edgeFill, effected: effectsPicture)
    }

    private func resolvedPicture() async -> ExportPicture {
        let picture = exportPicture()
        guard case .loading(let load) = picture else { return picture }
        switch await Task.detached(operation: { load.wait(PictureLoad.copyWait) }).value {
        case .picture(let w): return .ready(w)
        case .unreadable:
            pictureRead(nil, by: load)   // noted now (`scriptBackdropPictureUnreadable`), silently while hidden
            return .ready(nil)           // the plain fill, as the canvas shows
        case .pending: return picture
        }
    }

    /// Puts the image on the clipboard as Copy does, without closing the editor. The task is
    /// true once a paste would get it; nil: refused.
    public func scriptCopy() -> Task<Bool, Never>? {
        guard editorDocument.fitsOutputLimit else { return nil }
        defer { onFinish?() }
        return actions.copy(exportSnapshot())
    }

    /// Pins `image` (the export) as Pin does.
    public func scriptPin(_ image: CGImage) { actions.pin(image); onFinish?() }

    // MARK: Window

    /// Puts the editor on screen and activates the app: sized and placed as a new editor is the
    /// first time (`firstTime`), else back where it was.
    public func scriptShow(firstTime: Bool) {
        guard let window else { return }
        if window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        if firstTime, !hasBeenShown { show(); return }
        countOpen()
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        window.makeFirstResponder(canvas)
        NSApp.activate()
    }

    /// Takes the editor off screen; the document stays open.
    public func scriptHide() {
        finishTextEditing()
        window?.orderOut(nil)
        uncountOpen()
    }
}
