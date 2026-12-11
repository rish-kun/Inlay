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

// Backgrounds from the command line: a photo file, a scene, an Unsplash photo (through a stand-in
// network) and finishes, on `doc backdrop`, `layout` and `mockup`; focus and fade on `doc effect`.

@Test @MainActor func backgroundsAndFinishesFromTheCommandLine() async throws {
    _ = NSApplication.shared
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let capture = CaptureService()
    let coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
    coordinator.runOutputs = { _, _, _, _ in }
    coordinator.presentEditor = { _, _, _ in }
    let sessions = CLISessions(coordinator: coordinator)
    let ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: sessions)
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-clibg-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let storeBefore = BackgroundStore.override, makeClient = Unsplash.makeClient
    BackgroundStore.override = BackgroundStore(directory: dir.appending(path: "store"))
    defer {
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        BackgroundStore.override = storeBefore
        Unsplash.makeClient = makeClient
        try? FileManager.default.removeItem(at: dir)
    }
    func run(_ cmd: String, _ args: JSON) async throws(CLIError) -> JSON {
        guard let h = CLIHandlers.merged().handlers[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r", cmd: cmd, args: args), ctx)
    }

    let shot = dir.appending(path: "shot.png"), photo = dir.appending(path: "beach.png")
    try ImageEncoder.write(TestImages.solid(width: 160, height: 100, rgba: (255, 0, 0, 255)), as: .png, downscaleTo1x: false, scale: 1, to: shot)
    try ImageEncoder.write(TestImages.horizontalGradient(width: 120, height: 80), as: .png, downscaleTo1x: false, scale: 1, to: photo)
    let d1 = try await run("open", ["file": .string(shot.path)])["doc"]?.string ?? ""

    // A photo of the user's, copied into the store, with a finish; the screenshot keeps its pixels.
    let r = try await run("doc.backdrop", ["doc": .string(d1), "background_image": .string(photo.path), "background_finish": "watercolor",
                                           "finish_amount": 80, "padding": 20, "shadow": 0, "inner_radius": 0])
    #expect(r["backdrop"]?["photo"]?["name"]?.string == "beach.png", "\(r)")
    #expect(r["backdrop"]?["background_finish"]?["type"]?.string == "watercolor" && r["backdrop"]?["background_finish"]?["amount"]?.double == 80)
    let out = dir.appending(path: "out.png").path
    let exported = try await run("doc.export", ["doc": .string(d1), "out": .string(out)])
    #expect(exported["width"]?.int == 200 && exported["warnings"] == nil)
    let img = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: out) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    #expect(PixelReader.color(img, at: CGPoint(x: 100, y: 70)) == RGBA8(r: 255, g: 0, b: 0, a: 255))
    // The amount alone, then a scene, then no finish: the rest is kept each time.
    let amount = try await run("doc.backdrop", ["doc": .string(d1), "finish_amount": 30])
    #expect(amount["backdrop"]?["background_finish"]?["amount"]?.double == 30 && amount["backdrop"]?["photo"] != nil)
    let scene = try await run("doc.backdrop", ["doc": .string(d1), "background": "builtin:ridges", "background_finish": "none"])
    #expect(scene["backdrop"]?["background"]?.string == "builtin:ridges" && scene["backdrop"]?["background_finish"] == nil)
    await #expect(throws: CLIError.self) { _ = try await run("doc.backdrop", ["doc": .string(d1), "background": "builtin:volcano"]) }

    // Unsplash: with no key, a plain refusal; with one, the photo and its attribution, its download counted.
    Unsplash.makeClient = { nil }
    await #expect(throws: CLIError.self) { _ = try await run("doc.backdrop", ["doc": .string(d1), "unsplash": "palm shadows"]) }
    let fake = FakeUnsplashCLI()
    Unsplash.makeClient = { UnsplashClient(accessKey: "k", transport: fake.transport) }
    let u = try await run("doc.backdrop", ["doc": .string(d1), "unsplash": "palm shadows", "background_finish": "dither"])
    #expect(u["backdrop"]?["attribution"]?["text"]?.string == "Photo by Jane Doe on Unsplash")
    #expect(u["backdrop"]?["attribution"]?["photo_url"]?.string?.hasSuffix("utm_source=inlay&utm_medium=referral") == true)
    #expect(fake.downloads == 1)
    let info = try await run("doc.info", ["doc": .string(d1)])
    #expect(info["backdrop"]?["attribution"]?["photographer"]?.string == "Jane Doe")

    // Layout and mockup take the same backgrounds.
    let layout = try await run("layout", ["file": [.string(shot.path), .string(shot.path)], "kind": "row", "background": "builtin:paper",
                                          "background_finish": "newsprint"])
    #expect(layout["width"]?.int ?? 0 > 0)
    let mock = try await run("mockup", ["doc": [.string(d1)], "unsplash": "id:AAA111", "width": 800])
    #expect(mock["attribution"]?["photo_id"]?.string == "AAA111" && fake.downloads == 2)
    await #expect(throws: CLIError.self) {
        _ = try await run("mockup", ["file": [.string(shot.path)], "background": "transparent", "background_finish": "oil"])
    }

    // Focus and fade are effects: one keeps an area sharp, the other fades toward an edge.
    let focus = try await run("doc.effect", ["doc": .string(d1), "type": "focus", "rect": [10, 10, 60, 40], "amount": 14])
    #expect(focus["effect"]?["rect"]?[2]?.double == 60 && focus["effect"]?["amount"]?.double == 14)
    let fade = try await run("doc.effect", ["doc": .string(d1), "type": "fade", "color": "dark", "size": 40])
    #expect(fade["effect"]?["color"]?.string == "#0F1117" && fade["effects"]?.array?.count == 2)
    await #expect(throws: CLIError.self) { _ = try await run("doc.effect", ["doc": .string(d1), "type": "grain", "color": "dark"]) }
}

/// The stand-in network for these tests: one search result, a photo by id, a tiny image.
final class FakeUnsplashCLI: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var downloads: Int { lock.withLock { count } }

    var transport: UnsplashClient.Transport {
        { [self] request in
            let url = request.url!
            func photo(_ id: String) -> [String: Any] {
                ["id": id, "width": 4000, "height": 3000,
                 "urls": ["raw": "https://images.unsplash.com/photo-\(id)", "small": "https://images.unsplash.com/photo-\(id)?w=400"],
                 "links": ["html": "https://unsplash.com/photos/\(id)", "download_location": "https://api.unsplash.com/photos/\(id)/download"],
                 "user": ["name": "Jane Doe", "links": ["html": "https://unsplash.com/@jane"]]]
            }
            let body: Data
            if url.host == "images.unsplash.com" {
                body = try ImageEncoder.encode(TestImages.horizontalGradient(width: 64, height: 40), as: .png, downscaleTo1x: false, scale: 1)
            } else if url.path.hasSuffix("/download") {
                lock.withLock { count += 1 }
                body = Data("{}".utf8)
            } else if url.path == "/search/photos" {
                body = try JSONSerialization.data(withJSONObject: ["results": [photo("PALM01")]])
            } else {
                body = try JSONSerialization.data(withJSONObject: photo(String(url.path.split(separator: "/").last ?? "")))
            }
            return (body, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
}
