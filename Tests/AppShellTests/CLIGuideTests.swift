import AppKit
import Capture
import ImageIO
import Imaging
import InlayProtocol
import Overlay
import Publish
import Testing
import TestSupport
@testable import AppShell

// `inlay guide …`, `store-image` and `brand` through their handlers, as the server would run them,
// on generated documents in temporary folders (the coordinator has no history, so its guides live
// in a temporary folder too).

@MainActor
private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let coordinator: CaptureCoordinator
    let sessions: CLISessions
    let ctx: CLIContext
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-cliguide-\(UUID().uuidString)")

    init() throws {
        _ = NSApplication.shared
        let capture = CaptureService()
        coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
        coordinator.runOutputs = { _, _, _, _ in }
        coordinator.presentEditor = { _, _, _ in }
        sessions = CLISessions(coordinator: coordinator)
        ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: sessions)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func run(_ cmd: String, _ args: JSON = .object([])) async throws(CLIError) -> JSON {
        guard let h = CLIHandlers.merged().handlers[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r", cmd: cmd, args: args), ctx)
    }

    func file(_ name: String, _ w: Int, _ h: Int, _ rgb: (UInt8, UInt8, UInt8)) throws -> String {
        let url = dir.appending(path: name)
        try ImageEncoder.write(TestImages.solid(width: w, height: h, rgba: (rgb.0, rgb.1, rgb.2, 255)), as: .png, downscaleTo1x: false, scale: 1, to: url)
        return url.path
    }

    func close() {
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.removeItem(at: coordinator.guides.store.directory)
    }
}

private func readImage(_ path: String) -> CGImage? {
    CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
}

@Test @MainActor func guideFlowFromStartToExport() async throws {
    let rig = try Rig()
    defer { rig.close() }
    // Nothing to add to before a guide starts.
    await #expect(throws: CLIError.self) { _ = try await rig.run("guide.add", ["file": .string(try rig.file("a.png", 10, 10, (1, 2, 3)))]) }

    let started = try await rig.run("guide.start", ["title": "Share a file"])
    let id = try #require(started["guide"]?["id"]?.string)
    #expect(started["guide"]?["active"]?.bool == true)
    await #expect(throws: CLIError.self) { _ = try await rig.run("guide.start") }

    // A document (generated, then annotated), a file, and the document again with a caption.
    let d1 = try await rig.run("open", ["file": .string(try rig.file("menu.png", 800, 500, (240, 80, 40)))])["doc"]?.string ?? ""
    _ = try await rig.run("doc.add", ["doc": .string(d1), "type": "rect", "rect": [100, 100, 200, 120]])
    let first = try await rig.run("guide.add", ["doc": .string(d1), "caption": "Open the Share menu."])
    #expect(first["step"]?["number"]?.int == 1 && first["step"]?["width"]?.int == 800)
    _ = try await rig.run("guide.add", ["file": .string(try rig.file("done.png", 300, 200, (30, 160, 90)))])
    let third = try await rig.run("guide.add", ["doc": .string(d1)])
    #expect(third["steps"]?.int == 3)

    let cap = try await rig.run("guide.caption", ["step": 2, "caption": "Click Copy Link."])
    #expect(cap["step"]?["caption"]?.string == "Click Copy Link.")
    await #expect(throws: CLIError.self) { _ = try await rig.run("guide.caption", ["step": 9, "caption": "x"]) }

    let list = try await rig.run("guide.list")
    #expect(list["guide"]?["id"]?.string == id)
    #expect(list["guide"]?["steps"]?[0]?["caption"]?.string == "Open the Share menu.")
    #expect(list["guide"]?["steps"]?[1]?["caption"]?.string == "Click Copy Link.")
    #expect(list["guides"]?[0]?["active"]?.bool == true)

    let ended = try await rig.run("guide.end")
    #expect(ended["guide"]?["active"]?.bool == false && ended["guide"]?["steps"]?[2]?["number"]?.int == 3)
    #expect(try await rig.run("guide.end")["guide"]?.isNull == true)

    // The exports still find it (the most recent guide), by default and by id.
    let png = rig.dir.appending(path: "guide.png").path
    let image = try await rig.run("guide.export", ["format": "image", "out": .string(png)])
    #expect(image["steps"]?.int == 3 && image["path"]?.string == png)
    let tall = try #require(readImage(png))
    #expect(tall.width == image["width"]?.int && tall.height > tall.width)
    await #expect(throws: CLIError.self) { _ = try await rig.run("guide.export", ["format": "image", "out": .string(png)]) }
    _ = try await rig.run("guide.export", ["format": "image", "out": .string(png), "force": true, "background": "sonoma"])

    let pdf = rig.dir.appending(path: "guide.pdf").path
    let p = try await rig.run("guide.export", ["format": "pdf", "out": .string(pdf), "guide": .string(id)])
    #expect(p["pages"]?.int == 3)
    let flow = try await rig.run("guide.export", ["format": "pdf", "pdf_layout": "flow", "out": .string(rig.dir.appending(path: "flow.pdf").path)])
    #expect((1...3).contains(flow["pages"]?.int ?? 0))   // two tall steps fill a page each; the unit tests check flowing

    let folder = rig.dir.appending(path: "share-a-file")
    let md = try await rig.run("guide.export", ["format": "markdown", "out": .string(folder.path)])
    #expect(md["files"]?.array?.count == 4)
    let text = try String(contentsOf: folder.appending(path: "guide.md"), encoding: .utf8)
    #expect(text.hasPrefix("# Share a file") && text.contains("images/step-03.png"))
    #expect(readImage(folder.appending(path: "images/step-02.png").path)?.width == 300)
}

@Test @MainActor func storeImageMakesExactSizesAndNumberedBatches() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let phone = try rig.file("phone.png", 590, 1280, (30, 160, 90))
    let mac = try rig.file("mac.png", 1440, 900, (40, 90, 220))
    let d1 = try await rig.run("open", ["file": .string(mac)])["doc"]?.string ?? ""

    let one = rig.dir.appending(path: "x.png").path
    let r = try await rig.run("store-image", ["doc": [.string(d1)], "preset": "x", "device": "laptop", "background": "sonoma",
                                              "caption": "Screenshots, finished", "out": .string(one)])
    #expect(r["width"]?.int == 1600 && r["images"]?[0]?["device"]?.string == "laptop")
    let img = try #require(readImage(one))
    #expect(img.width == 1600 && img.height == 900)
    // The headline sits above the device, apart.
    if case .array(let h)? = r["images"]?[0]?["headline"], case .array(let f)? = r["images"]?[0]?["device_frame"],
       let hy = h[1].double, let hh = h[3].double, let fy = f[1].double {
        #expect(hy + hh < fy)
    } else {
        Issue.record("no headline or device frame")
    }

    // A batch into a folder: numbered names, each at the exact size.
    let folder = rig.dir.appending(path: "shots").path + "/"
    let batch = try await rig.run("store-image", ["file": [.string(phone), .string(phone)], "doc": [.string(d1)], "preset": "appstore-6.9",
                                                  "caption": "Plan your week", "subcaption": "In one calm place", "out": .string(folder)])
    let paths = batch["images"]?.array?.compactMap { $0["path"]?.string } ?? []
    #expect(paths.map { URL(fileURLWithPath: $0).lastPathComponent } == ["store-01-appstore-6.9.png", "store-02-appstore-6.9.png", "store-03-appstore-6.9.png"])
    #expect(batch["images"]?[0]?["source"]?.string == d1)
    for p in paths { #expect(readImage(p).map { $0.width == 1320 && $0.height == 2868 } == true) }
    // Existing files are kept unless --force.
    await #expect(throws: CLIError.self) {
        _ = try await rig.run("store-image", ["file": [.string(phone)], "preset": "appstore-6.9", "out": .string(folder)])
    }
    // A custom size, and a bad one.
    let custom = try await rig.run("store-image", ["file": [.string(phone)], "preset": "1080x1350", "device": "none",
                                                   "out": .string(rig.dir.appending(path: "c.png").path)])
    #expect(custom["height"]?.int == 1350)
    await #expect(throws: CLIError.self) { _ = try await rig.run("store-image", ["file": [.string(phone)], "preset": "huge"]) }
}

@Test @MainActor func brandKitRoundTripsThroughSettings() async throws {
    let rig = try Rig()
    defer { rig.close() }
    #expect(try await rig.run("brand.get")["brand"]?["colors"]?.array?.isEmpty == true)
    let set = try await rig.run("brand.set", ["colors": "#0B1B3F, #3A5BD9", "font": "Avenir Next", "weight": "heavy", "align": "left",
                                              "watermark": "example.com", "watermark_opacity": 0.4])
    #expect(set["brand"]?["colors"]?.array?.compactMap(\.string) == ["#0B1B3F", "#3A5BD9"])
    // Settings made fresh on the same store read it back.
    let again = Settings(defaults: rig.settings.store)
    #expect(again.brandKit.font == "Avenir Next" && again.brandKit.weight == .heavy && again.brandKit.watermarkOpacity == 0.4)
    let got = try await rig.run("brand.get")
    #expect(got["brand"]?["watermark"]?.string == "example.com" && got["brand"]?["align"]?.string == "left")

    // --brand: the kit's gradient behind the device, its watermark drawn.
    let out = rig.dir.appending(path: "brand.png").path
    _ = try await rig.run("store-image", ["file": [.string(try rig.file("p.png", 590, 1280, (250, 250, 250)))], "preset": "og", "brand": true,
                                          "caption": "Ship it", "out": .string(out)])
    let img = try #require(readImage(out))
    #expect(PixelReader.color(img, at: CGPoint(x: 3, y: 3)).map { $0.b > $0.r && $0.r < 40 } == true)

    let reset = try await rig.run("brand.set", ["reset": true])
    #expect(reset["brand"]?["font"]?.isNull == true && reset["brand"]?["colors"]?.array?.isEmpty == true)
}

@Test @MainActor func humanCapturesBecomeStepsWhileAGuideIsOn() async throws {
    let rig = try Rig()
    defer { rig.close() }
    let image = TestImages.solid(width: 200, height: 100, rgba: (10, 20, 30, 255))
    #expect(rig.coordinator.addToGuide(image, scale: 2) == false)
    rig.coordinator.guides.start(title: "Steps")
    #expect(rig.coordinator.addToGuide(image, scale: 2))
    #expect(rig.coordinator.guides.active?.steps.first?.scale == 2)
}
