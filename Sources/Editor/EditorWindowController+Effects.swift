import AppKit
import Annotations

/// The Effects tool (Image ▸ Effects): a stack of whole-picture effects over the screenshot,
/// under the annotations. Slider drags preview live (rendered off the main thread, at a reduced
/// size for a large image); a release commits one undoable change, rendered at full size and kept
/// for the next export.
extension EditorWindowController {
    /// The Effects tool's options, built (hidden, showing the current stack) on first use.
    var effectsBar: EffectsBar {
        if let b = builtEffectsBar { return b }
        let b = EffectsBar()
        b.isHidden = true
        b.onChange = { [weak self] list, final in self?.effectsEdited(list, final: final) }
        b.onHeightChange = { [weak self] in self?.placeOptionsPanel() }
        // Focus on what's selected: draw a box round the row to keep, select it, add Focus.
        b.focusArea = { [weak self] in
            guard let self, let id = selectedID, let a = editorDocument.annotations.first(where: { $0.id == id }) else { return nil }
            return AnnotationGeometry.bounds(a, scale: scale).insetBy(dx: -4 * scale, dy: -4 * scale)
        }
        b.configure(editorDocument.effects)
        builtEffectsBar = b
        return b
    }

    /// Renders the canvas's effected picture, built the first time there are effects.
    var effectsPipeline: EffectsPipeline {
        if let p = builtEffectsPipeline { return p }
        let p = EffectsPipeline()
        p.onPicture = { [weak self] image in self?.canvas.setPicture(image) }
        builtEffectsPipeline = p
        return p
    }

    func effectsEdited(_ list: [ImageEffect], final: Bool) {
        finishTextEditing()
        guard final else {
            effectsPipeline.update(base: baseImage, effects: list, scale: scale, frame: editorDocument.shownRect, interactive: true)
            return
        }
        if list != editorDocument.effects {
            apply(.effects(old: editorDocument.effects, new: list))
        } else {
            refreshEffects()
        }
    }

    /// The canvas and the Effects bar follow the document's stack (after every change: an edit,
    /// undo, a crop a vignette follows, a turned or rasterized base).
    func refreshEffects() {
        builtEffectsBar?.configure(editorDocument.effects)
        guard builtEffectsPipeline != nil || editorDocument.effects.contains(where: \.isVisible) else { return }
        effectsPipeline.update(base: baseImage, effects: editorDocument.effects, scale: scale, frame: editorDocument.shownRect, interactive: false)
    }

    /// The full-size effected picture the canvas has, for an export to reuse (nil: none yet, and
    /// the export renders it itself; the base itself when no effect draws anything).
    var effectsPicture: CGImage? {
        builtEffectsPipeline?.picture(base: baseImage, effects: editorDocument.effects, scale: scale, frame: editorDocument.shownRect)
    }

    /// Image ▸ Effects…: the Effects tool.
    @objc func showEffects(_ sender: Any?) {
        currentTool = .effects
    }

    /// Image ▸ Clear Effects: the whole stack goes, in one undo step.
    @objc func clearEffects(_ sender: Any?) {
        finishTextEditing()
        guard !editorDocument.effects.isEmpty else { return }
        apply(.effects(old: editorDocument.effects, new: []))
    }

    // MARK: Scripting

    /// Sets the whole stack (one undo step; nothing when it's unchanged), as the command line does.
    public func scriptSetEffects(_ list: [ImageEffect]) {
        finishTextEditing()
        guard list != editorDocument.effects else { return }
        apply(.effects(old: editorDocument.effects, new: list))
    }

    #if SNAPLINE_SELFTEST
    /// Self-test: opens the Effects bar's Add Effect menu.
    public func showEffectsAddMenuForSelfTest() { effectsBar.add.performPress() }
    /// Self-test: whether an effects render is still under way.
    public var effectsBusyForSelfTest: Bool { builtEffectsPipeline?.isBusy ?? false }
    /// Self-test: the Effects bar's rows (0 before it's built) and whether anything in it is clipped.
    public var effectsBarSummaryForSelfTest: String {
        guard let b = builtEffectsBar else { return "unbuilt" }
        return "rows=\(b.rows) chips=\(b.chips.count) clips=\(b.clipsControls)"
    }
    #endif
}
