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

// `doc effect` and `doc effects` through their handlers, as the server runs them, on a hidden editor.

@MainActor private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let coordinator: CaptureCoordinator
    let sessions: CLISessions
    let ctx: CLIContext
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-clieffects-\(UUID().uuidString)")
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

    func open() async throws -> String {
        let url = dir.appending(path: "in.png")
        try ImageEncoder.write(TestImages.solid(width: 120, height: 80, rgba: (90, 160, 220, 255)), as: .png, downscaleTo1x: false, scale: 1, to: url)
        return try await run("open", ["file": .string(url.path)])["doc"]?.string ?? ""
    }

    func tearDown() {
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
    }
}

@Test @MainActor func anAgentAddsChangesAndClearsEffectsByType() async throws {
    let rig = Rig()
    defer { rig.tearDown() }
    let d = try await rig.open()
    // "Add motion blur, grain and dither": three calls, applied in that order.
    let blur = try await rig.run("doc.effect", ["doc": .string(d), "type": "motion-blur", "amount": 20, "angle": 30])
    #expect(blur["effect"]?["amount"]?.double == 20 && blur["effect"]?["angle"]?.double == 30 && blur["existed"] == false)
    _ = try await rig.run("doc.effect", ["doc": .string(d), "type": "grain"])
    let dither = try await rig.run("doc.effect", ["doc": .string(d), "type": "dither", "palette": "gray", "size": 2, "export": true])
    #expect(dither["effects"]?.array?.compactMap { $0["type"]?.string } == ["motion-blur", "grain", "dither"])
    #expect(dither["effect"]?["palette"]?.string == "gray" && dither["export"]?["path"]?.string != nil)
    // The same type again changes that effect, only in the fields given; --index moves it.
    let again = try await rig.run("doc.effect", ["doc": .string(d), "type": "motion-blur", "amount": 5, "index": 2])
    #expect(again["existed"] == true && again["effect"]?["angle"]?.double == 30 && again["effect"]?["index"]?.int == 2)
    // Out of the type's own range: refused, with the range.
    await #expect(throws: CLIError.self) { _ = try await rig.run("doc.effect", ["doc": .string(d), "type": "grain", "size": 9]) }
    // doc info and doc effects list the stack; off keeps an effect without drawing it.
    _ = try await rig.run("doc.effect", ["doc": .string(d), "type": "grain", "enabled": false])
    let info = try await rig.run("doc.info", ["doc": .string(d)])
    #expect(info["effects"]?.array?.count == 3 && info["effects"]?.array?[0]["enabled"] == false)
    // Each call is one undo step; --clear removes them all, in one more.
    _ = try await rig.run("doc.effect", ["doc": .string(d), "type": "dither", "remove": true])
    #expect(try await rig.run("doc.effects", ["doc": .string(d)])["effects"]?.array?.count == 2)
    _ = try await rig.run("doc.effect", ["doc": .string(d), "clear": true])
    #expect(try await rig.run("doc.effects", ["doc": .string(d)])["effects"]?.array?.isEmpty == true)
    let undone = try await rig.run("doc.undo", ["doc": .string(d), "steps": 2])
    #expect(undone["undone"]?.array?.allSatisfy { $0.string == "effects" } == true)
    #expect(try await rig.run("doc.effects", ["doc": .string(d)])["effects"]?.array?.count == 3)
    // Nothing came on screen.
    #expect(rig.sessions.all.allSatisfy { !$0.isShown })
}

@Test func theCommandTableNamesEveryEffectTypeAndOption() {
    #expect(Commands.effectTypes == ImageEffect.Kind.allCases.map(\.rawValue))
    #expect(Commands.ditherPalettes == ImageEffect.Palette.allCases.map(\.rawValue))
    #expect(Commands.ditherMethods == ImageEffect.DitherMethod.allCases.map(\.rawValue))
    let flags = Set(Commands.command(named: "doc effect")?.args.map(\.name) ?? [])
    #expect(ImageEffect.Parameter.allCases.allSatisfy { flags.contains($0.rawValue) })
}
