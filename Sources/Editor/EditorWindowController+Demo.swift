#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import SnaplineUI

/// What the scripted product demo (`make demovideo`) aims the pointer at.
public enum DemoTarget {
    /// A tool's button in the bar; a tool in the "…" menu: its row while the menu is open, else the "…".
    case tool(Tool)
    /// The toolbar's Copy button.
    case copyButton
    case textStyle(TextStyle)
    case concealMode(ConcealMode)
    /// The Backdrop options' fill well, and a gradient chip in the presets grid it opens.
    case backdropFill
    case backdropPreset(Int)
    /// An image pixel on the canvas.
    case image(CGPoint)
}

/// Hooks for the scripted product demo: where its controls are on screen, so the demo's pointer
/// can move to them and click them through the views' own mouse handling.
extension EditorWindowController {
    /// `target`'s centre on screen (global AppKit points), nil when it isn't showing.
    public func screenPointForSelfTest(_ target: DemoTarget) -> CGPoint? {
        window?.contentView?.layoutSubtreeIfNeeded()
        func onScreen(_ view: NSView?, _ rect: CGRect? = nil) -> CGPoint? {
            guard let view, let w = view.window, w.isVisible, !view.isHiddenOrHasHiddenAncestor else { return nil }
            let r = rect ?? view.bounds
            return w.convertPoint(toScreen: view.convert(CGPoint(x: r.midX, y: r.midY), to: nil))
        }
        switch target {
        case .tool(let tool):
            if let i = topBar.inlineEntries.firstIndex(of: .tool(tool)) { return onScreen(topBar.tools, topBar.tools.rect(forItem: i)) }
            if let menu = topBar.overflowMenu, menu.window?.isVisible == true {
                let rows = EditorToolbar.entries.filter { !topBar.inlineEntries.contains($0) }
                guard let row = rows.firstIndex(of: .tool(tool)) else { return nil }
                // Aimed at the row's title, a little in from its icon.
                let h = SLMenuPanel.rowHeight
                return onScreen(menu, CGRect(x: 0, y: menu.bounds.height - CGFloat(row + 1) * h, width: min(menu.bounds.width, 130), height: h))
            }
            return onScreen(topBar.tools, topBar.tools.rect(forItem: topBar.inlineCount))
        case .copyButton:
            return onScreen(topBar.actions, topBar.actions.rect(forItem: EditorToolbar.Action.copy.rawValue))
        case .textStyle(let s):
            guard let i = TextStyle.allCases.firstIndex(of: s) else { return nil }
            return onScreen(builtOptionsBar?.textStyle, builtOptionsBar?.textStyle.rect(forItem: i))
        case .concealMode(let m):
            return onScreen(builtOptionsBar?.concealMode, builtOptionsBar?.concealMode.rect(forItem: OptionsBar.concealIndex(m)))
        case .backdropFill:
            return onScreen(backdropBar.fillWell)
        case .backdropPreset(let i):
            guard let grid = backdropBar.presetGrid, grid.gradients.indices.contains(i) else { return nil }
            return onScreen(grid.gradients[i])
        case .image(let p):
            guard let w = window else { return nil }
            return w.convertPoint(toScreen: canvas.convert(canvas.viewPoint(fromImage: p), to: nil))
        }
    }

    /// Types `text` into the text entry the Text tool opened, as the keyboard would insert it.
    public func typeIntoTextForSelfTest(_ text: String) {
        textEditorForTests?.textView.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Copied annotations go to `pb` rather than the user's clipboard.
    public func setAnnotationPasteboardForSelfTest(_ pb: NSPasteboard) { annotationPasteboard = pb }
}
#endif
