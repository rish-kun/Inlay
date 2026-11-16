import AppKit
import Testing
import TestSupport
import Annotations
import Imaging
@testable import Editor

/// Every export path hands out what the user sees, including text still being typed.
@MainActor private final class Exports {
    var images: [String: CGImage] = [:]
    lazy var actions = EditorActions(copy: { self.images["copy"] = $0 }, save: { self.images["save"] = $0 },
                                     saveAs: { self.images["saveAs"] = $0 }, pin: { self.images["pin"] = $0 })
}

@MainActor private func makeEditor(_ exports: Exports) -> EditorWindowController {
    _ = NSApplication.shared
    return EditorWindowController(image: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), scale: 1,
                                  escCopies: true, actions: exports.actions)
}

private func texts(_ d: EditorDocument) -> [String] {
    d.annotations.compactMap { if case .text(_, let s) = $0.shape { s } else { nil } }
}

/// Non-white pixels of `image` inside `r` (top-left origin), counted on an sRGB copy.
private func inkPixels(_ image: CGImage, in r: CGRect) -> Int {
    let px = PixelReader.sample(image, pixelRect: r, convertToSRGB: true)
    return px.filter { Int($0.r) + Int($0.g) + Int($0.b) < 600 }.count
}

@Test @MainActor func newTextBeingTypedIsInEveryExport() {
    let exports = Exports()
    let e = makeEditor(exports)
    e.currentTool = .text
    for (i, export) in [e.saveImage(_:), e.copyImage(_:), e.pinImage(_:), e.saveImageAs(_:)].enumerated() {
        e.canvas.onMouse?(.down(CGPoint(x: 20, y: 20 + CGFloat(i) * 60), shift: false, clicks: 1))
        e.textEditorForTests?.textView.insertText("Hi\(i)", replacementRange: NSRange(location: NSNotFound, length: 0))
        export(nil)
        #expect(e.textEditorForTests == nil)
    }
    #expect(texts(e.editorDocument) == ["Hi0", "Hi1", "Hi2", "Hi3"])
    for name in ["save", "copy", "pin", "saveAs"] {
        guard let img = exports.images[name] else { Issue.record("no \(name)"); continue }
        #expect(inkPixels(img, in: CGRect(x: 20, y: 20, width: 60, height: 230)) > 0, "\(name)")
    }
    // The last export holds all four lines.
    if let img = exports.images["saveAs"] {
        for i in 0..<4 { #expect(inkPixels(img, in: CGRect(x: 20, y: 20 + i * 60, width: 60, height: 40)) > 0, "line \(i)") }
    }
}

@Test @MainActor func editedTextExportsItsNewContents() {
    let exports = Exports()
    let e = makeEditor(exports)
    e.apply(.add(Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 20, y: 20), string: "Old"), style: .default)))
    e.canvas.onMouse?(.down(CGPoint(x: 24, y: 26), shift: false, clicks: 2))
    guard let tv = e.textEditorForTests?.textView else { Issue.record("not editing"); return }
    tv.string = "New text"
    e.copyImage(nil)
    #expect(texts(e.editorDocument) == ["New text"])
    #expect(exports.images["copy"] != nil)
}

@Test @MainActor func dragOutImageFinishesTyping() {
    let exports = Exports()
    let e = makeEditor(exports)
    e.currentTool = .text
    e.canvas.onMouse?(.down(CGPoint(x: 20, y: 20), shift: false, clicks: 1))
    e.textEditorForTests?.textView.insertText("Drag", replacementRange: NSRange(location: NSNotFound, length: 0))
    let img = e.exportImage()
    #expect(texts(e.editorDocument) == ["Drag"])
    #expect(img.map { inkPixels($0, in: CGRect(x: 20, y: 20, width: 60, height: 30)) > 0 } == true)
}

@Test @MainActor func typingAToolsLetterAtTheOverflowMenuPicksThatTool() {
    let e = makeEditor(Exports())
    e.topBar.fit(width: e.topBar.minimumWidth)
    e.topBar.tools.press(at: e.topBar.inlineCount)          // "…"
    guard let menu = e.topBar.overflowMenu else { Issue.record("no overflow menu"); return }
    func typed(_ c: String, _ code: UInt16) -> Bool {
        menu.popoverKeyDown(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                             characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
    }
    #expect(typed("s", 1) && e.currentTool == .spotlight)
    for (c, code, tool) in [("d", 2, Tool.freehand), ("b", 11, .blur), ("l", 37, .line), ("k", 40, .backdrop), ("c", 8, .counter),
                            ("o", 31, .oval), ("m", 46, .magnifier), ("1", 18, .ruler)] as [(String, UInt16, Tool)] {
        e.topBar.tools.press(at: e.topBar.inlineCount)
        guard let m = e.topBar.overflowMenu else { Issue.record("no menu for \(c)"); continue }
        #expect(m.popoverKeyDown(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                  characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!))
        #expect(e.currentTool == tool, "\(c)")
    }
}
