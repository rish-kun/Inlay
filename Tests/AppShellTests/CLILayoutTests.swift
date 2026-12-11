import AppKit
import Capture
import Imaging
import InlayProtocol
import Overlay
import Testing
import TestSupport
@testable import AppShell

// `inlay layout` through its handler, as the server would run it: a document and a file in, a new
// hidden document out, with its size and tile frames, and an export in the same call.

@Test @MainActor func layoutCombinesADocumentAndAFileIntoANewDocument() async throws {
    _ = NSApplication.shared
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let capture = CaptureService()
    let coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
    coordinator.runOutputs = { _, _, _, _ in }
    coordinator.presentEditor = { _, _, _ in }
    let sessions = CLISessions(coordinator: coordinator)
    let ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: sessions)
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-clilayout-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer {
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
    }
    func run(_ cmd: String, _ args: JSON) async throws(CLIError) -> JSON {
        guard let h = CLIHandlers.merged().handlers[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r", cmd: cmd, args: args), ctx)
    }

    // A red 200×100 document and a blue 100×100 file.
    let red = dir.appending(path: "red.png"), blue = dir.appending(path: "blue.png")
    try ImageEncoder.write(TestImages.solid(width: 200, height: 100, rgba: (255, 0, 0, 255)), as: .png, downscaleTo1x: false, scale: 1, to: red)
    try ImageEncoder.write(TestImages.solid(width: 100, height: 100, rgba: (0, 0, 255, 255)), as: .png, downscaleTo1x: false, scale: 1, to: blue)
    let d1 = try await run("open", ["file": .string(red.path)])["doc"]?.string ?? ""

    // A row: both 100 tall, 10 apart, 20 from the edges, on white.
    let out = dir.appending(path: "row.png").path
    let r = try await run("layout", ["doc": [.string(d1)], "file": [.string(blue.path)], "kind": "row", "gap": 10, "padding": 20,
                                     "radius": 0, "shadow": 0, "background": "white", "out": .string(out)])
    #expect(r["width"]?.int == 20 + 200 + 10 + 100 + 20 && r["height"]?.int == 140)
    #expect(r["tiles"]?[0]?["source"]?.string == d1 && r["tiles"]?[1]?["source"]?.string == blue.path)
    #expect(r["tiles"]?[0]?["rect"] == [20, 20, 200, 100] && r["tiles"]?[1]?["rect"] == [230, 20, 100, 100])
    // A new hidden document of that size, and its export.
    let id = try #require(r["doc"]?.string)
    #expect(id != d1 && sessions.all.first { $0.id == id }?.isShown == false)
    let info = try await run("doc.info", ["doc": .string(id)])
    #expect(info["width"]?.int == 350 && info["height"]?.int == 140)
    #expect(r["export"]?["path"]?.string == out)
    let src = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: out) as CFURL, nil))
    let img = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    #expect(PixelReader.color(img, at: CGPoint(x: 100, y: 70)).map { $0.r > 240 && $0.b < 20 } == true)
    #expect(PixelReader.color(img, at: CGPoint(x: 280, y: 70)).map { $0.b > 240 && $0.r < 20 } == true)
    #expect(PixelReader.color(img, at: CGPoint(x: 5, y: 5)).map { $0.r > 240 && $0.g > 240 && $0.b > 240 } == true)

    // A background that isn't one is refused before anything is made.
    await #expect(throws: CLIError.self) { _ = try await run("layout", ["file": [.string(blue.path)], "background": "desktop"]) }
    await #expect(throws: CLIError.self) { _ = try await run("layout", ["file": [.string(blue.path)], "background": "nope"]) }
}
