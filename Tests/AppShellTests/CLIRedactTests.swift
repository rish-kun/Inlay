import AppKit
import Annotations
import Capture
import CoreText
import Editor
import Imaging
import InlayProtocol
import Overlay
import Recognition
import Testing
import TestSupport
@testable import AppShell

// `doc redact` through its handler, as the server runs it, on a hidden editor and the real OCR:
// a dry run changes nothing, a run adds one conceal per finding as one undo step, and no result
// ever carries a whole secret. Every "secret" here is made up and assembled at run time.

@MainActor private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let coordinator: CaptureCoordinator
    let sessions: CLISessions
    let ctx: CLIContext
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-cliredact-\(UUID().uuidString)")
    let handlers = CLIHandlers.merged().handlers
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
        guard let h = handlers[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r\(n)", cmd: cmd, args: args), ctx)
    }

    func open(_ image: CGImage) async throws -> String {
        let url = dir.appending(path: "in.png")
        try ImageEncoder.write(image, as: .png, downscaleTo1x: false, scale: 1, to: url)
        return try await run("open", ["file": .string(url.path)])["doc"]?.string ?? ""
    }

    func tearDown() {
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
    }
}

private let key = "sk-" + "proj-" + "q7Rk2PzX9mWb4TfLs8JdN3vYc6HgE5uKa1"

/// Two lines of text, black on white, large enough for Vision to read reliably.
private func page() -> CGImage {
    let ctx = CGContext(data: nil, width: 1600, height: 260, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 1600, height: 260))
    let font = CTFontCreateWithName("Menlo" as CFString, 40, nil)
    for (i, text) in ["Email jane.doe@example.com", "Key \(key)"].enumerated() {
        let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]
        ctx.textPosition = CGPoint(x: 30, y: 170 - CGFloat(i) * 100)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs)), ctx)
    }
    return ctx.makeImage()!
}

@Test @MainActor func aDryRunReportsAndARunHidesAsOneStep() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let d = try await rig.open(page())
    // Vision's reading varies between runs on macOS 27: up to three dry runs for both findings.
    var dry = JSON.null
    for _ in 0..<3 {
        dry = try await rig.run("doc.redact", ["doc": .string(d), "dry_run": true])
        let kinds = Set(dry["findings"]?.array?.compactMap { $0["kind"]?.string } ?? [])
        if kinds.isSuperset(of: ["email", "key"]) { break }
    }
    let findings = dry["findings"]?.array ?? []
    let found: Set<String> = Set(findings.compactMap { $0["kind"]?.string })
    #expect(found.isSuperset(of: ["email", "key"]), "\(dry)")
    #expect(dry["dry_run"] == true && dry["added"]?.array?.isEmpty == true, "\(dry)")
    #expect(findings.allSatisfy { $0["annotation"] == .null && $0["rect"]?.array?.count == 4 })
    #expect(try await rig.run("doc.annotations", ["doc": .string(d)])["annotations"]?.array?.isEmpty == true)

    // Masked: the key's prefix and last four, never the key; the email's first letter and domain.
    let previews = findings.compactMap { $0["text_preview"]?.string }
    #expect(previews.contains("sk-…" + key.suffix(4)) || previews.contains { $0.hasPrefix("sk-…") })
    #expect(previews.contains("j…@example.com"))
    let wire = String(describing: dry)
    #expect(!wire.contains(key) && !wire.contains("jane.doe"))

    let run = try await rig.run("doc.redact", ["doc": .string(d), "style": "pixelate"])
    let added = run["added"]?.array ?? []
    #expect(!added.isEmpty && run["dry_run"] == false)
    let list = try await rig.run("doc.annotations", ["doc": .string(d)])["annotations"]?.array ?? []
    #expect(list.count == added.count && list.allSatisfy { $0["type"]?.string == "blur" && $0["mode"]?.string == "pixelate" }, "\(list)")
    // Again: what's hidden is reported, not covered twice.
    let again = try await rig.run("doc.redact", ["doc": .string(d)])
    #expect(again["added"]?.array?.isEmpty == true)
    #expect((again["findings"]?.array ?? []).allSatisfy { $0["already_hidden"] == true })
    // One undo step takes back every conceal.
    _ = try await rig.run("doc.undo", ["doc": .string(d)])
    #expect(try await rig.run("doc.annotations", ["doc": .string(d)])["annotations"]?.array?.isEmpty == true)
}

@Test @MainActor func kindsAreCheckedAndAllIncludesNames() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let all = try RedactHandlers.kinds(DocArgs(json: ["kinds": ["all"]]), default: [])
    #expect(all == Set(SensitiveKind.allCases))
    let some = try RedactHandlers.kinds(DocArgs(json: ["kinds": ["email", "key"]]), default: [])
    #expect(some.map(\.rawValue).sorted() == ["email", "key"])
    // Settings' kinds when none are given: everything but names at first.
    #expect(try RedactHandlers.kinds(DocArgs(json: [:]), default: rig.settings.redactKinds) == Set(SensitiveKind.allCases).subtracting([.name]))
    #expect(throws: CLIError.self) { try RedactHandlers.kinds(DocArgs(json: ["kinds": ["ssn"]]), default: []) }
}

/// With "Redact before Copy or Save" on, `animate` hides what it finds before the first frame, for
/// an open document (as conceals in it, like the editor's Copy) and for a plain file.
@Test @MainActor func animateRedactsFirstWhenSettingsSaySo() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    rig.settings.redactBeforeOutput = true
    rig.settings.redactKinds = [.email, .key]
    let d = try await rig.open(page())
    let clip = try await rig.run("animate", ["doc": .string(d), "out": .string(rig.dir.appending(path: "doc.mp4").path), "zoom": false])
    #expect((clip["redacted"]?.int ?? 0) >= 1, "\(clip)")
    let list = try await rig.run("doc.annotations", ["doc": .string(d)])["annotations"]?.array ?? []
    #expect(!list.isEmpty && list.allSatisfy { $0["type"]?.string == "blur" }, "\(list)")

    let file = rig.dir.appending(path: "in.png")
    let fromFile = try await rig.run("animate", ["file": .string(file.path), "out": .string(rig.dir.appending(path: "file.mp4").path),
                                                 "zoom": false])
    #expect((fromFile["redacted"]?.int ?? 0) >= 1, "\(fromFile)")

    rig.settings.redactBeforeOutput = false
    let plain = try await rig.run("animate", ["file": .string(file.path), "out": .string(rig.dir.appending(path: "plain.mp4").path)])
    #expect(plain["redacted"] == nil)
}
