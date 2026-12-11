import AppKit
import Annotations

/// Per-app styles in the editor: the document's look (backdrop and effects) as one value, applied
/// as one undo step, so the toast's Undo (or ⌘Z) takes back everything a style put on.
extension EditorWindowController {
    /// The document's look now.
    public var appStyle: AppStyle {
        AppStyle(backdrop: editorDocument.backdrop, effects: editorDocument.effects)
    }

    /// Gives the document `style`'s backdrop and effects, as one undo step. False when it already
    /// looks like that (nothing to do).
    @discardableResult
    public func applyAppStyle(_ style: AppStyle) -> Bool {
        finishTextEditing()
        guard !appStyle.sameLook(as: style) else { return false }
        var ops: [EditOp] = []
        if style.backdrop != editorDocument.backdrop { ops.append(.backdrop(old: editorDocument.backdrop, new: style.backdrop)) }
        if !AppStyle(backdrop: nil, effects: editorDocument.effects).sameLook(as: AppStyle(backdrop: nil, effects: style.effects)) {
            ops.append(.effects(old: editorDocument.effects, new: style.freshEffects))
        }
        editorDocument.apply(group: ops)
        documentChanged()
        return true
    }

    /// Undoes a style `applyAppStyle` put on, while that is still the last change and the document
    /// still looks like it. False otherwise (later edits are the user's and stay).
    @discardableResult
    public func undoAppStyle(_ style: AppStyle) -> Bool {
        guard appStyle.sameLook(as: style) else { return false }
        switch editorDocument.nextUndo {
        case .backdrop(_, let new)? where new == style.backdrop: break
        case .effects?: break
        default: return false
        }
        editorUndo(nil)
        return true
    }
}
