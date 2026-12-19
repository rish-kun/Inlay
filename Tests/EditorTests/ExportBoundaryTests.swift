import SnaplineUI
import AppKit
import Testing
import TestSupport
import Annotations
import Imaging
@testable import Editor

/// Every export path hands out what the user sees, including text still being typed.
@MainActor private final class Exports {
    var images: [String: CGImage] = [:]
    lazy var actions = EditorActions(copy: { png in
        // The snapshot, composed now (the app does it off the main thread).
        self.images["copy"] = png.file().flatMap { try? Data(contentsOf: $0) }.flatMap { NSBitmapImageRep(data: $0)?.cgImage }
        return Task { true }
    }, save: { self.images["save"] = $0 },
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

/// The pixel at (`x`, `y`) (top-left origin), on an sRGB copy.
private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> RGBA8 {
    PixelReader.sample(image, pixelRect: CGRect(x: x, y: y, width: 1, height: 1), convertToSRGB: true)[0]
}

private func near(_ p: RGBA8, _ hex: UInt32, tolerance: Int = 24) -> Bool {
    abs(Int(p.r) - Int(hex >> 16 & 255)) <= tolerance && abs(Int(p.g) - Int(hex >> 8 & 255)) <= tolerance
        && abs(Int(p.b) - Int(hex & 255)) <= tolerance
}

@Test @MainActor func anAnnotatedDocumentsExportHoldsEachAnnotationsPixels() {
    let e = makeEditor(Exports())
    func add(_ shape: Shape, color: Int = 0, fill: FillMode = .none, text: TextStyle = .plain) {
        let style = AnnotationStyle(color: RGBAColor.palette[color], sizeStep: 2, line: .solid, fill: fill, text: text)
        e.apply(.add(Annotation(id: UUID(), shape: shape, style: style)))
    }
    add(.rect(CGRect(x: 20, y: 20, width: 100, height: 60)))                          // red outline
    add(.oval(CGRect(x: 150, y: 20, width: 100, height: 60)), color: 2, fill: .opaque) // blue disc
    add(.arrow(from: CGPoint(x: 150, y: 150), to: CGPoint(x: 260, y: 150)))
    add(.counter(center: CGPoint(x: 50, y: 150), number: 1))
    add(.text(origin: CGPoint(x: 20, y: 220), string: "Hi"), color: 2, text: .background)
    e.apply(.add(Annotation(id: UUID(), shape: .highlight(CGRect(x: 300, y: 20, width: 80, height: 40)),
                            style: AnnotationStyle(color: RGBAColor.highlighterPalette[0], sizeStep: 2, line: .solid, fill: .none))))
    guard let img = e.exportImage() else { Issue.record("no export"); return }
    #expect(img.width == 400 && img.height == 300)
    #expect(near(pixel(img, 20, 50), 0xFF0C01))                     // the rectangle's left edge
    #expect(near(pixel(img, 70, 50), 0xFFFFFF))                     // its inside stays clear
    #expect(near(pixel(img, 200, 50), 0x00AFEE))                    // the oval's fill
    #expect(near(pixel(img, 190, 150), 0xFF0C01))                   // the arrow's shaft
    #expect(near(pixel(img, 42, 150), 0xFF0C01))                    // the counter's disc beside its digit
    #expect(near(pixel(img, 340, 40), 0xFFF68D))                    // the highlighter on white
    let label = PixelReader.sample(img, pixelRect: CGRect(x: 10, y: 210, width: 80, height: 50), convertToSRGB: true)
    #expect(label.filter { near($0, 0x00AFEE) }.count > 200)        // the text's background box
    #expect(near(pixel(img, 390, 290), 0xFFFFFF))                   // and nothing where there's nothing
}

@Test @MainActor func theSelectionOutlineKeepsItsScreenWeightAtAnyZoom() {
    let e = makeEditor(Exports())
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 20, y: 20, width: 100, height: 60)), style: .default)
    e.apply(.add(a))
    e.select(a)
    for m: CGFloat in [0.25, 1, 4] {
        e.canvas.setMagnification(m, backingScale: 2)
        #expect(e.canvas.selectionLineWidth.map { abs($0 - 1.5 / m) < 0.001 } == true, "\(m)")
    }
}

@Test @MainActor func aPictureBackdropStillLoadingIsInEveryExport() throws {
    // A picture fill just picked (it loads off the main thread): an export made at once draws the
    // picture, not the plain stand-in fill.
    let dir = FileManager.default.temporaryDirectory.appending(path: "snapline-backdrop-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "red.png")
    _ = try ImageEncoder.write(TestImages.solid(width: 64, height: 64, rgba: (255, 0, 0, 255)), as: .png, downscaleTo1x: false, scale: 1, to: url)
    let exports = Exports()
    let e = makeEditor(exports)
    e.backdropEdited(Backdrop(fill: .image(path: url.path), padding: 40, shadow: 0), final: true)
    #expect(e.canvas.wallpaper == nil)   // still loading
    e.saveImage(nil)
    let e2 = makeEditor(exports)
    e2.backdropEdited(Backdrop(fill: .image(path: url.path), padding: 40, shadow: 0), final: true)
    e2.copyImage(nil)
    for name in ["save", "copy"] {
        let img = try #require(exports.images[name], "\(name)")
        let px = PixelReader.sample(img, pixelRect: CGRect(x: 10, y: 150, width: 10, height: 10), convertToSRGB: true)
        #expect(!px.isEmpty && px.allSatisfy { $0.r > 240 && $0.g < 20 && $0.b < 20 }, "\(name)")
    }
}

@Test @MainActor func animationSheetDefaultsWithARedaction() throws {
    let editor = makeEditor(Exports())
    let sheet = AnimationSheet(editor: editor)
    let content = try #require(sheet.contentView)
    #expect(content.subviews.allSatisfy { content.bounds.contains($0.frame) })
    let groups = content.subviews.compactMap { $0 as? SLRadioGroup }
    #expect(groups.map { $0.options[$0.selectedIndex] } == ["MP4", "Normal"])
    #expect(content.subviews.compactMap { $0 as? SLCheckbox }.first?.isOn == true)
    editor.apply(.add(Annotation(id: UUID(), shape: .conceal(CGRect(x: 30, y: 20, width: 60, height: 30),
                                                          mode: .blur, regions: []), style: .default)))
    // Redactions show from the first frame, so there's nothing to warn about.
    let withRedaction = AnimationSheet(editor: editor)
    let labels = try #require(withRedaction.contentView).subviews.compactMap { $0 as? SLLabel }
    #expect(labels.contains { $0.text.contains("each annotation in order") && $0.frame.height >= $0.intrinsicContentSize.height })
    #expect(!labels.contains { $0.text.contains("Rasterize") })
}
