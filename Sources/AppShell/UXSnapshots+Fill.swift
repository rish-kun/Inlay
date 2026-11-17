#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor
import Imaging

/// Round 14 (lane f) of `make uxshots`: the extended canvas filled with the image's background, at
/// 50% on 1686×970 mocks. Like the user's reference: a light app capture (no sidebar) with a box drawn
/// across its left edge, an arrow out past its bottom-left and one out past its bottom (the new area
/// is the capture's own grey); the same on the dark-sidebar mock (the left and the bottom-left corner
/// continue the sidebar, the bottom the light content); the light one in Transparent mode (the
/// checkerboard, as before); and the sidebar mock cropped to its content, then drawn on past the
/// crop's left (the cut sidebar shows the crop's light edge, not its dark pixels). Exports too.
extension AppDelegate {
    static let round14f = [("fill-light", 1686, 970), ("fill-sidebar", 1686, 970), ("fill-transparent", 1686, 970), ("fill-crop", 1686, 970)]

    /// The mock image for case `name`, when it isn't the standard one.
    static func round14fImage(_ name: String, _ w: Int, _ h: Int) -> CGImage? {
        name == "fill-light" || name == "fill-transparent" ? mockUI(width: w, height: h, sidebar: false) : nil
    }

    /// Sets up case `name` in `editor`; returns what the report notes about it.
    static func snapRound14f(_ name: String, _ editor: EditorWindowController) async -> String {
        try? await Task.sleep(for: .milliseconds(100))
        editor.setExtendedCanvasForSelfTest(name == "fill-transparent" ? .transparent : .imageBackground)
        editor.zoomForSelfTest(0.5)
        if name == "fill-crop" {
            editor.apply(.crop(old: editor.editorDocument.cropRect, new: CGRect(x: 520, y: 0, width: 1166, height: 970)))
            editor.dragForSelfTest(tool: .rectangle, from: CGPoint(x: 180, y: 300), to: CGPoint(x: 700, y: 560))
        } else {
            // As in the reference: a box across the left edge, an arrow out of its corner past the
            // bottom-left, and a long arrow out past the bottom.
            editor.dragForSelfTest(tool: .rectangle, from: CGPoint(x: -260, y: 150), to: CGPoint(x: 420, y: 470))
            editor.dragForSelfTest(tool: .arrow, from: CGPoint(x: 300, y: 430), to: CGPoint(x: -220, y: 1150))
            editor.dragForSelfTest(tool: .arrow, from: CGPoint(x: 1050, y: 250), to: CGPoint(x: 1500, y: 1180))
        }
        editor.currentTool = .crop
        let d = editor.editorDocument
        return " canvas=\(d.canvasRect) output=\(d.outputSize) \(editor.fillSummaryForSelfTest)"
    }
}
#endif
