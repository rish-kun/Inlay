import AppKit
import Capture
import Imaging
import InlayProtocol
import Overlay
import Testing
import TestSupport
@testable import AppShell

// `inlay mockup` and `doc backdrop --device` through their handlers, as the server would run them.

@Test @MainActor func mockupShowsADocumentAndAFileOnDevices() async throws {
    _ = NSApplication.shared
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let capture = CaptureService()
    let coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
    coordinator.runOutputs = { _, _, _, _ in }
    coordinator.presentEditor = { _, _, _ in }
    let sessions = CLISessions(coordinator: coordinator)
    let ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: sessions)
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-climockup-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer {
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
    }
    func run(_ cmd: String, _ args: JSON) async throws(CLIError) -> JSON {
        guard let h = CLIHandlers.merged().handlers[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r", cmd: cmd, args: args), ctx)
    }

    // A wide red document and a tall blue file: auto makes them a laptop and a phone.
    let red = dir.appending(path: "mac.png"), blue = dir.appending(path: "phone.png")
    try ImageEncoder.write(TestImages.solid(width: 604, height: 392, rgba: (255, 0, 0, 255)), as: .png, downscaleTo1x: false, scale: 1, to: red)
    try ImageEncoder.write(TestImages.solid(width: 236, height: 512, rgba: (0, 0, 255, 255)), as: .png, downscaleTo1x: false, scale: 1, to: blue)
    let d1 = try await run("open", ["file": .string(red.path)])["doc"]?.string ?? ""
    let out = dir.appending(path: "devices.png").path
    let r = try await run("mockup", ["doc": [.string(d1)], "file": [.string(blue.path)], "finish": ["dark"], "background": "white",
                                     "width": 1600, "out": .string(out)])
    #expect(r["width"]?.int == 1600 && r["preset"]?.string == "laptop-phone")
    #expect(r["devices"]?[0]?["source"]?.string == d1 && r["devices"]?[0]?["device"]?.string == "laptop")
    #expect(r["devices"]?[1]?["device"]?.string == "phone" && r["devices"]?[1]?["finish"]?.string == "dark")
    let id = try #require(r["doc"]?.string)
    #expect(id != d1 && sessions.all.first { $0.id == id }?.isShown == false)
    // Each screen shows its picture in the export.
    let img = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: out) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    func centre(_ i: Int) -> CGPoint? {
        guard case .array(let v)? = r["devices"]?[i]?["screen"], v.count == 4, let x = v[0].double, let y = v[1].double,
              let w = v[2].double, let h = v[3].double else { return nil }
        return CGPoint(x: x + w / 2, y: y + h / 2)
    }
    #expect(PixelReader.color(img, at: try #require(centre(0))).map { $0.r > 240 && $0.b < 30 } == true)
    #expect(PixelReader.color(img, at: try #require(centre(1))).map { $0.b > 240 && $0.r < 30 } == true)

    // Per-image flags take one value or one per image.
    await #expect(throws: CLIError.self) { _ = try await run("mockup", ["file": [.string(blue.path)], "tilt": [1, 2]]) }

    // The editor's own device frame: on, then its finish, then off.
    let b = try await run("doc.backdrop", ["doc": .string(d1), "device": "phone", "finish": "dark"])
    #expect(b["backdrop"]?["device"]?.string == "phone" && b["backdrop"]?["finish"]?.string == "dark")
    let none = try await run("doc.backdrop", ["doc": .string(d1), "device": "none"])
    #expect(none["backdrop"]?["device"] == nil)
}
