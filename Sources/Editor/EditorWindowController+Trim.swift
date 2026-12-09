import AppKit

/// Trimming a scrolling capture: the editor opens on it in Select & Crop with the whole image
/// selected, so dragging the top edge down (past a sticky header), scrolling, and dragging the
/// bottom edge up (past the extra at the end) is all a trim takes; Return crops. The crop is the
/// editor's usual one: undoable, and Image ▸ Reset Crop brings the rest back.
extension EditorWindowController {
    static let trimHint = "Drag an edge to trim, then press Return"

    /// Selects the whole image in Select & Crop, ready to trim at its edges, and says how.
    public func beginTrim() {
        currentTool = .crop
        select(nil)
        setPendingCrop(editorDocument.cropRect)
        Toast.show(Self.trimHint)
    }

    /// Shows the canvas's top (a tall image opens there, fitted to its width).
    func scrollToTop() {
        guard let clip = clipView else { return }
        window?.contentView?.layoutSubtreeIfNeeded()
        clip.holdsPlacement = false
        // The canvas isn't flipped: its top is at its frame's maxY, which the clip view clamps to.
        let o = clip.constrainBoundsRect(CGRect(origin: CGPoint(x: clip.bounds.minX, y: canvas.frame.maxY), size: clip.bounds.size)).origin
        guard o != clip.bounds.origin else { return }
        clip.scroll(to: o)
        scrollView.reflectScrolledClipView(clip)
    }
}
