import AppKit
import Capture
import ImageIO
import Imaging
import InlayProtocol
import Overlay
import Testing
import TestSupport
@testable import AppShell

// `inlay diff` and `inlay capture after` through their handlers, as the server runs them: two
// generated files, two documents, and a second capture of the same area on a fake screen (the
// real screen is never read).

@MainActor private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let coordinator: CaptureCoordinator
    let sessions: CLISessions
    let ctx: CLIContext
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-clidiff-\(UUID().uuidString)")
    let handlers = CLIHandlers.merged().handlers

    init() {
        _ = NSApplication.shared
        let capture = CaptureService()
        coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
        coordinator.runOutputs = { _, _, _, _ in }
        coordinator.presentEditor = { _, _, _ in }
        coordinator.screenCaptureGranted = { true }
        sessions = CLISessions(coordinator: coordinator)
        ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: sessions)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func run(_ cmd: String, _ args: JSON) async throws(CLIError) -> JSON {
        guard let h = handlers[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r", cmd: cmd, args: args), ctx)
    }

    /// A light grey image with a dark box at `box` (pixels, y down), written to a PNG.
    func file(_ name: String, width: Int = 300, height: Int = 200, box: CGRect? = nil) throws -> String {
        let url = dir.appending(path: name)
        try ImageEncoder.write(Self.picture(width: width, height: height, box: box), as: .png, downscaleTo1x: false, scale: 1, to: url)
        return url.path
    }

    static func picture(width: Int, height: Int, box: CGRect?) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.94, green: 0.94, blue: 0.95, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let box {
            ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.3, blue: 0.8, alpha: 1))
            ctx.fill(CGRect(x: box.minX, y: CGFloat(height) - box.maxY, width: box.width, height: box.height))
        }
        return ctx.makeImage()!
    }

    func tearDown() {
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
    }
}

@Test @MainActor func diffOfTwoFilesReportsTheChangedBoxAndWritesAPicture() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let a = try rig.file("a.png"), b = try rig.file("b.png", box: CGRect(x: 100, y: 60, width: 40, height: 30))
    let r = try await rig.run("diff", ["file": [.string(a), .string(b)]])
    #expect(r["identical"] == false && r["size_mismatch"] == false && r["width"]?.int == 300 && r["height"]?.int == 200)
    #expect(r["regions"]?.array?.count == 1)
    #expect(r["regions"]?[0]?["x"]?.int == 100 && r["regions"]?[0]?["y"]?.int == 60 && r["regions"]?[0]?["w"]?.int == 40
            && r["regions"]?[0]?["h"]?.int == 30 && r["regions"]?[0]?["pixels"]?.int == 1200)
    #expect(r["changed_percent"]?.double == 2 && r["threshold"]?.int == 24 && r["align"]?.string == "top-left")
    // No picture unless asked.
    #expect(r["compare_doc"] == nil && rig.sessions.all.isEmpty)

    // Same file twice: identical.
    #expect(try await rig.run("diff", ["file": [.string(a), .string(a)]])["identical"] == true)

    // A difference picture: a new hidden document at the canvas size, exported, and a sweep GIF.
    let out = rig.dir.appending(path: "diff.png").path, gif = rig.dir.appending(path: "sweep.gif").path
    let p = try await rig.run("diff", ["file": [.string(a), .string(b)], "mode": "difference", "out": .string(out), "gif": .string(gif)])
    let doc = try #require(p["compare_doc"]?.string)
    #expect(p["compare_size"] == [300, 200] && rig.sessions.all.first { $0.id == doc }?.isShown == false)
    #expect(p["export"]?["path"]?.string == out && FileManager.default.fileExists(atPath: out))
    #expect(p["gif"]?["frames"]?.int ?? 0 > 10 && FileManager.default.fileExists(atPath: gif))
    // --out alone implies side by side, which is wider than either image.
    let side = try await rig.run("diff", ["file": [.string(a), .string(b)], "out": .string(rig.dir.appending(path: "side.png").path)])
    #expect((side["compare_size"]?[0]?.int ?? 0) > 600)
}

@Test @MainActor func diffOfTwoDocumentsAndMixedSides() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let a = try rig.file("a.png"), b = try rig.file("b.png", height: 240, box: CGRect(x: 10, y: 10, width: 20, height: 20))
    let d1 = try await rig.run("open", ["file": .string(a)])["doc"]?.string ?? ""
    let d2 = try await rig.run("open", ["file": .string(b)])["doc"]?.string ?? ""
    let r = try await rig.run("diff", ["before": .string(d1), "after": .string(d2)])
    #expect(r["before"]?.string == d1 && r["after"]?.string == d2)
    #expect(r["size_mismatch"] == true && r["before_size"] == [300, 200] && r["after_size"] == [300, 240] && r["height"]?.int == 240)
    // The box, and the 40 new rows at the bottom.
    #expect(r["regions"]?.array?.count == 2)
    // A document against a file; `last` is the document used last.
    let mixed = try await rig.run("diff", ["before": "last", "file": [.string(a)]])
    #expect(mixed["before"]?.string == "last" && mixed["size_mismatch"] == true)
    // Not a document or capture id: a usage error that points at --file.
    await #expect(throws: CLIError.self) { _ = try await rig.run("diff", ["before": "shot.png", "after": .string(d1)]) }
    await #expect(throws: CLIError.self) { _ = try await rig.run("diff", ["before": .string(d1)]) }
}

@Test @MainActor func captureAfterTakesTheSameAreaAgainAndDiffs() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    // A fake screen for this test's task only: the first shot is plain, every later one shows a box.
    let shots = Shots()
    try await CLIScreenCapture.$taskRegion.withValue({ rect, d in
        shots.rects.append(rect)
        let w = Int(rect.width * d.scale), h = Int(rect.height * d.scale)
        return Rig.picture(width: w, height: h, box: shots.rects.count == 1 ? nil : CGRect(x: 20, y: 10, width: 30, height: 12))
    }) {
        try await captureAfterSteps(rig, shots)
    }
}

@MainActor private final class Shots { var rects: [CGRect] = [] }

@MainActor private func captureAfterSteps(_ rig: Rig, _ shots: Shots) async throws {
    // Nothing captured yet (by this coordinator): nothing to compare with.
    await #expect(throws: CLIError.self) { _ = try await rig.run("capture.after", [:]) }

    let first = try await rig.run("capture.area", ["rect": [10, 20, 100, 50], "display": 1, "history": false, "file": false])
    let d1 = try #require(first["doc"]?.string)
    let r = try await rig.run("capture.after", ["file": false, "history": false, "mode": "difference"])
    // The same screen rect, captured again.
    #expect(shots.rects.count == 2 && shots.rects[0] == shots.rects[1])
    #expect(r["rect"] == first["rect"] && r["doc"]?.string != d1)
    #expect(r["before"]?["doc"]?.string == d1)
    let diff = try #require(r["diff"])
    #expect(diff["identical"] == false && diff["regions"]?.array?.count == 1 && diff["regions"]?[0]?["x"]?.int == 20)
    #expect(r["compare_doc"]?.string != nil)
    // --of names the earlier capture; the new one is remembered too.
    let again = try await rig.run("capture.after", ["of": .string(d1), "file": false, "history": false])
    #expect(again["before"]?["doc"]?.string == d1 && again["diff"]?["identical"] == false && again["compare_doc"] == nil)
    // A document that wasn't captured has no area to take again.
    let opened = try await rig.run("open", ["file": .string(try rig.file("x.png"))])["doc"]?.string ?? ""
    await #expect(throws: CLIError.self) { _ = try await rig.run("capture.after", ["of": .string(opened)]) }
}
