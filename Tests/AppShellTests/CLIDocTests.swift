import AppKit
import Annotations
import Capture
import Editor
import Imaging
import InlayProtocol
import Overlay
import Testing
import TestSupport
@testable import AppShell

// The CLI's document commands, driven through their handlers as the server would, on hidden
// editors (no screen access). Editors never come on screen: the coordinator's seam keeps them off.

@MainActor private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let coordinator: CaptureCoordinator
    let sessions: CLISessions
    let ctx: CLIContext
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-clidoc-\(UUID().uuidString)")
    var n = 0

    init() {
        _ = NSApplication.shared
        let capture = CaptureService()
        coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
        coordinator.runOutputs = { _, _, _, _ in }
        coordinator.presentEditor = { _, _, _ in }
        sessions = CLISessions(coordinator: coordinator)
        ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: sessions)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func run(_ cmd: String, _ args: JSON) async throws(CLIError) -> JSON {
        n += 1
        guard let h = CLIHandlers.doc[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r\(n)", cmd: cmd, args: args), ctx)
    }

    /// Opens a white `w`×`h` PNG as a document.
    func open(width w: Int = 200, height h: Int = 120) async throws -> String {
        let url = dir.appending(path: "in-\(n).png")
        try ImageEncoder.write(TestImages.solid(width: w, height: h, rgba: (255, 255, 255, 255)), as: .png, downscaleTo1x: false, scale: 1, to: url)
        let r = try await run("open", ["file": .string(url.path)])
        return r["doc"]?.string ?? ""
    }

    func editor(_ id: String) -> EditorWindowController? { sessions.all.first { $0.id == id }?.editor }

    func tearDown() {
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
    }
}

private func image(at path: String?) -> CGImage? {
    guard let path, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

private func isRed(_ p: RGBA8?) -> Bool { p.map { $0.r > 200 && $0.g < 80 && $0.b < 80 } ?? false }

@Test @MainActor func addExportUndoAndReorderThroughTheHandlers() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let d = try await rig.open()
    #expect(d.hasPrefix("d"))
    // An opaque red rect, an arrow and some text, then the export.
    let rect = try await rig.run("doc.add", ["doc": .string(d), "type": "rect", "rect": [20, 20, 60, 40], "fill": "opaque", "color": "red"])
    #expect(rect["annotation"]?["id"]?.string == "a1")
    _ = try await rig.run("doc.add", ["doc": .string(d), "type": "arrow", "from": [100, 100], "to": [180, 30]])
    let text = try await rig.run("doc.add", ["doc": .string(d), "type": "text", "at": [110, 10], "text": "Hi", "key": "t"])
    #expect(text["annotation"]?["id"]?.string == "a3")
    // The same key again: the same annotation, nothing added.
    let again = try await rig.run("doc.add", ["doc": .string(d), "type": "text", "at": [0, 0], "text": "x", "key": "t"])
    #expect(again["existing"] == true && again["annotation"]?["id"]?.string == "a3")

    let out = rig.dir.appending(path: "out.png").path
    let ex = try await rig.run("doc.export", ["doc": .string(d), "out": .string(out)])
    #expect(ex["width"]?.int == 200 && ex["height"]?.int == 120)
    let img = try #require(image(at: ex["path"]?.string))
    #expect(img.width == 200 && img.height == 120)
    #expect(isRed(PixelReader.color(img, at: CGPoint(x: 50, y: 40))))
    #expect(PixelReader.color(img, at: CGPoint(x: 10, y: 110)).map { $0.r > 240 && $0.g > 240 } == true)
    // Without --force the file isn't replaced.
    await #expect(throws: CLIError.self) { _ = try await rig.run("doc.export", ["doc": .string(d), "out": .string(out)]) }

    // Reorder: the rect to the front, then undo it and the text.
    let re = try await rig.run("doc.reorder", ["doc": .string(d), "annotation": "a1", "position": "front"])
    #expect(re["order"] == ["a2", "a3", "a1"])
    let undo = try await rig.run("doc.undo", ["doc": .string(d), "steps": 2])
    #expect(undo["undone"] == ["reorder", "add"])
    #expect(rig.editor(d)?.editorDocument.annotations.count == 2)
    let redo = try await rig.run("doc.redo", ["doc": .string(d)])
    #expect(redo["redone"] == ["add"])
    // Update and delete, by id.
    let up = try await rig.run("doc.update", ["doc": .string(d), "annotation": "a1", "color": "blue", "size": 4])
    #expect(up["annotation"]?["color"]?.string == "#00AFEE" && up["annotation"]?["size"]?.int == 4)
    await #expect(throws: CLIError.self) { _ = try await rig.run("doc.update", ["doc": .string(d), "annotation": "a1", "kind": "curved"]) }
    let del = try await rig.run("doc.delete", ["doc": .string(d), "annotation": ["a2", "a9"]])
    #expect(del["deleted"] == ["a2"])
    // A backdrop grows the export; the editor never came on screen.
    let bd = try await rig.run("doc.backdrop", ["doc": .string(d), "preset": "white", "padding": 10, "export": true])
    #expect(bd["backdrop"]?["preset"]?.string == "white")
    #expect((bd["export"]?["width"]?.int ?? 0) > 200)
    #expect(rig.editor(d)?.window?.isVisible == false)
}

@Test @MainActor func annotationJSONRoundTripsForEveryType() throws {
    let cases: [(String, JSON)] = [
        ("arrow", ["from": [1, 2], "to": [30, 40], "via": [10, 5], "kind": "curved", "line": "dashed", "color": "teal", "size": 3]),
        ("line", ["from": [1, 2], "to": [30, 40], "line": "solid", "color": "#11223380", "size": 0]),
        ("rect", ["rect": [5, 6, 70, 80], "fill": "translucent", "line": "dashed", "color": "navy", "size": 5]),
        ("oval", ["rect": [5, 6, 70, 80], "fill": "hand-drawn", "color": "purple", "size": 1]),
        ("text", ["at": [3, 4], "text": "Line one\nLine two", "style": "outline", "color": "pink", "size": 6]),
        ("counter", ["at": [50, 50], "number": 7, "color": "yellow", "size": 2]),
        ("highlight", ["rect": [0, 0, 100, 20], "color": "lime"]),
        ("spotlight", ["rect": [10, 10, 50, 50], "oval": true]),
        ("blur", ["rect": [10, 10, 50, 50], "mode": "pixelate", "size": 4]),
        ("magnifier", ["at": [60, 60], "radius": 30, "zoom": 3, "color": "red", "size": 2]),
        ("ruler", ["from": [0, 10], "to": [120, 10], "label": "120 px", "color": "blue"]),
        ("freehand", ["points": [[0, 0], [10, 12], [20, 5]], "line": "solid", "color": "cream", "size": 7]),
    ]
    for (type, args) in cases {
        let a = try CLIAnnotationCodec.make(type: type, DocArgs(json: args), scale: 2, nextCounter: 1)
        let json = CLIAnnotationCodec.json(a, id: "a1", scale: 2)
        #expect(json["type"]?.string == type)
        let b = try CLIAnnotationCodec.make(type: type, DocArgs(json: json), scale: 2, nextCounter: 1)
        #expect(a.shape == b.shape, "\(type) shape")
        #expect(a.style == b.style, "\(type) style")
    }
    // A backdrop's JSON feeds back too.
    let b = try CLIAnnotationCodec.backdrop(.default, DocArgs(json: ["gradient": ["#A1C4FD", "#C2E9FB"], "gradient_kind": "vertical",
                                                                    "padding": 24, "aspect": "16:9", "balance": true]))
    let back = try CLIAnnotationCodec.backdrop(.default, DocArgs(json: CLIAnnotationCodec.json(b)))
    #expect(b == back)
}

@Test @MainActor func previewLabelsAndGrid() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let d = try await rig.open(width: 400, height: 300)
    _ = try await rig.run("doc.add", ["doc": .string(d), "type": "rect", "rect": [100, 100, 80, 60]])
    let p = try await rig.run("doc.preview", ["doc": .string(d), "max_side": 200, "labels": true, "grid": 100,
                                              "out": .string(rig.dir.appending(path: "p.png").path)])
    #expect(p["width"]?.int == 200 && p["height"]?.int == 150)
    #expect(p["preview_scale"]?.double == 0.5)
    let img = try #require(image(at: p["path"]?.string))
    // The a1 tag sits just above the rect's top-left (preview pixels 50, 50): magenta.
    let tag = try #require(PixelReader.color(img, at: CGPoint(x: 52, y: 44)))
    #expect(tag.r > 150 && tag.g < 80 && tag.b > 60)
    // A grid line at document x = 200 (preview x = 100), away from labels: bluish.
    let gridPixel = try #require(PixelReader.color(img, at: CGPoint(x: 100, y: 120)))
    #expect(gridPixel.b > gridPixel.r + 40)
}

@Test @MainActor func scriptedEditsStayOffScreenAndSilent() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let visibleBefore = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
    let keyBefore = NSApp.keyWindow.map(ObjectIdentifier.init)
    let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let policyBefore = NSApp.activationPolicy()
    // Other tests run alongside and show toasts of their own: count only the ones raised inside
    // this test's own task (its scope).
    var toasts: [String] = []
    let listening = Toast.observe { text, _, scope in if scope == "cli-doc-silence" { toasts.append(text) } }
    defer { Toast.stopObserving(listening) }
    try await Toast.$scope.withValue("cli-doc-silence") {
    let d = try await rig.open()
    _ = try await rig.run("doc.info", ["doc": .string(d)])   // makes the (hidden) editor
    let window = try #require(rig.editor(d)?.window)
    _ = try await rig.run("doc.add", ["doc": .string(d), "type": "arrow", "from": [10, 10], "to": [150, 90], "select": true])
    _ = try await rig.run("doc.backdrop", ["doc": .string(d), "preset": "sonoma"])
    _ = try await rig.run("doc.crop", ["doc": .string(d), "rect": [0, 0, 160, 100]])
    _ = try await rig.run("doc.rotate", ["doc": .string(d), "direction": "cw"])
    _ = try await rig.run("doc.export", ["doc": .string(d), "out": .string(rig.dir.appending(path: "s.png").path)])
    _ = try await rig.run("doc.preview", ["doc": .string(d), "labels": true, "out": .string(rig.dir.appending(path: "sp.png").path)])
    #expect(!window.isVisible && !window.isKeyWindow)
    _ = try await rig.run("doc.close", ["doc": .string(d)])
    // Nothing came on screen (no editor, no toast), nothing took focus, nothing activated.
    let appeared = NSApp.windows.filter { $0.isVisible && !visibleBefore.contains(ObjectIdentifier($0)) }
    #expect(!appeared.contains(window))
    #expect(toasts.isEmpty, "toasts: \(toasts)")
    #expect(NSApp.keyWindow.map(ObjectIdentifier.init) == keyBefore)
    #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == frontBefore)
    #expect(NSApp.activationPolicy() == policyBefore)
    #expect(rig.sessions.count == 0)
    }
}

@Test @MainActor func aCancelledTextBlurChangesNothing() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let d = try await rig.open()
    _ = try await rig.run("doc.info", ["doc": .string(d)])
    // Cancelled before it runs (as by a timeout or a hang-up while the words are being found):
    // it says so, and the document is left alone.
    let task = Task { @MainActor () -> ErrorCode? in
        do throws(CLIError) {
            _ = try await rig.run("doc.add", ["doc": .string(d), "type": "blur", "rect": [10, 10, 100, 40], "mode": "blur-text"])
            return nil
        } catch {
            return error.code
        }
    }
    task.cancel()
    #expect(await task.value == .cancelled)
    #expect(rig.editor(d)?.editorDocument.annotations.count == 0)
}

@Test @MainActor func aHiddenDocumentsUnreadablePictureIsReportedNotToasted() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    var toasts: [String] = []
    let listening = Toast.observe { text, _, _ in if text.contains("open that picture") { toasts.append(text) } }
    defer { Toast.stopObserving(listening) }
    let d = try await rig.open()
    _ = try await rig.run("doc.info", ["doc": .string(d)])
    let e = try #require(rig.editor(d))
    // A picture that has gone since (a restored capture's, say): set past the CLI's own check.
    var b = Backdrop.default
    b.fill = .image(path: rig.dir.appending(path: "gone.png").path)
    e.scriptSetBackdrop(b)
    let ex = try await rig.run("doc.export", ["doc": .string(d), "out": .string(rig.dir.appending(path: "p.png").path)])
    #expect(ex["warnings"]?.array?.count == 1)
    #expect(e.scriptBackdropPictureUnreadable)
    try await Task.sleep(for: .milliseconds(200))   // the load's own callback, on the main queue
    #expect(toasts.isEmpty, "a hidden editor never toasts: \(toasts)")
}

@Test @MainActor func aZoomCalloutFromAnOCRBox() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let d = try await rig.open(width: 400, height: 300)
    // "Magnify the due date": the box `inlay ocr` gave for it, 2.5×; the lens goes beside it.
    let box = CGRect(x: 300, y: 140, width: 60, height: 16)
    let r = try await rig.run("doc.add", ["doc": .string(d), "type": "magnifier", "source": [300, 140, 60, 16], "zoom": 2.5])
    let a = try #require(r["annotation"])
    #expect(a["shape"]?.string == "rounded" && a["connector"]?.string == "lines" && a["look"]?.string == "ring" && a["smooth"] == true)
    let at = try #require(a["at"]?.doubles), radius = try #require(a["radius"]?.double), source = try #require(a["source"]?.doubles)
    #expect(a["zoom"]?.double == 2.5)
    let detail = CGRect(x: source[0], y: source[1], width: source[2], height: source[3])
    #expect(detail.contains(box))   // with a little room around the glyphs
    let lens = CGRect(x: at[0] - radius * detail.width / detail.height, y: at[1] - radius, width: 2 * radius * detail.width / detail.height, height: 2 * radius)
    #expect(CGRect(x: 0, y: 0, width: 400, height: 300).contains(lens) && !lens.intersects(detail), "\(lens)")
    // Lifted instead, it sits on its detail.
    let id = try #require(a["id"]?.string)
    let lifted = try await rig.run("doc.update", ["doc": .string(d), "annotation": .string(id), "look": "lift", "zoom": 1.2])
    let la = try #require(lifted["annotation"]?["at"]?.doubles)
    #expect(abs(la[0] - detail.midX) < 0.01 && abs(la[1] - detail.midY) < 0.01 && lifted["annotation"]?["connector"]?.string == "none")
    // A plain --at magnifier is still the in-place loupe.
    let loupe = try await rig.run("doc.add", ["doc": .string(d), "type": "magnifier", "at": [60, 60], "radius": 30])
    #expect(loupe["annotation"]?["source"] == nil)
}

@Test @MainActor func animateLastDocumentAndFile() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let d = try await rig.open()
    _ = try await rig.run("doc.add", ["doc": .string(d), "type": "arrow", "from": [20, 40], "to": [80, 90]])
    let gif = rig.dir.appending(path: "steps.gif")
    let clip = try await rig.run("animate", ["out": .string(gif.path), "zoom": false])
    #expect(clip["path"]?.string == gif.path && clip["format"] == "gif" && clip["fps"] == 15)
    #expect((clip["bytes"]?.int ?? 0) > 0 && clip["width"] == 200)
    #expect(rig.editor(d)?.scriptIsShown == false)
    let data = try Data(contentsOf: gif)
    await #expect(throws: CLIError.self) { _ = try await rig.run("animate", ["out": .string(gif.path)]) }
    #expect(try Data(contentsOf: gif) == data)
    let file = rig.dir.appending(path: "in-0.png")
    let video = try await rig.run("animate", ["file": .string(file.path), "format": "mp4", "out": .string(rig.dir.path)])
    #expect(video["format"] == "mp4" && video["fps"] == 30 && video["height"] == 120)
    #expect(rig.sessions.all.count == 1)
}
