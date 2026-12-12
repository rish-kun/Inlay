#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor

/// `make uxshots ONLY=text`: text being typed in each style, as it will look (the canvas draws the
/// pill or outline under the entry), with the options panel showing the Text tool's options
/// (`text-typing-<plain|background|outline>.png`).
extension AppDelegate {
    func snapTextTyping(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        for kind in [TextStyle.plain, .background, .outline] {
            let editor = coordinator!.openEditor(Self.mockAccountPage(dark: false), scale: 2)
            editor.window?.appearance = NSAppearance(named: .aqua)
            editor.currentTool = .text
            var s = editor.currentStyle
            s.text = kind
            s.color = .palette[3]
            s.sizeStep = 4
            editor.currentStyle = s
            try? await Task.sleep(for: .milliseconds(400))
            editor.typeTextForSelfTest(at: CGPoint(x: 240, y: 260), "Typed in \(kind)")
            try? await Task.sleep(for: .milliseconds(500))
            note("text-typing-\(kind): editing=\(editor.isTypingTextForSelfTest) style=\(editor.currentStyle.text) size=\(editor.currentStyle.sizeStep)")
            if let win = editor.window,
               let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                write(shot, "text-typing-\(kind).png")
            }
            editor.window?.close()
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}
#endif
