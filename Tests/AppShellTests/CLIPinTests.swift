import AppKit
import Capture
import Imaging
import InlayProtocol
import Overlay
import Pin
import Testing
import TestSupport
@testable import AppShell

// `doc pin --opacity/--click-through` and `pin list|set|close`, through their handlers as the
// server would. Pins are made but never put on screen (`showsWindows`).

@Test @MainActor func pinCommandsListSetAndClose() async throws {
    _ = NSApplication.shared
    let settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let capture = CaptureService()
    let coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
    coordinator.runOutputs = { _, _, _, _ in }
    coordinator.presentEditor = { _, _, _ in }
    let sessions = CLISessions(coordinator: coordinator)
    let ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: sessions)
    let m = PinManager.shared
    m.showsWindows = false
    m.wayBack.installsMonitors = false
    m.defaults = { settings.pinDefaults }
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-clipin-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer {
        m.closeAll()
        for d in sessions.all { _ = sessions.close(d, discard: true) }
        try? FileManager.default.removeItem(at: dir)
    }
    var n = 0
    func run(_ cmd: String, _ args: JSON) async throws(CLIError) -> JSON {
        n += 1
        let all = CLIHandlers.merged().handlers
        guard let h = all[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r\(n)", cmd: cmd, args: args), ctx)
    }
    let url = dir.appending(path: "in.png")
    try ImageEncoder.write(TestImages.solid(width: 200, height: 120, rgba: (255, 255, 255, 255)), as: .png, downscaleTo1x: false, scale: 1, to: url)
    let d = try await run("open", ["file": .string(url.path)])["doc"]?.string ?? ""

    // Settings' default (60%), then a pin made see-through and click-through by its flags.
    settings.pinOpacity = 60
    let first = try await run("doc.pin", ["doc": .string(d)])
    #expect(first["pinned"] == true)
    let p1 = first["pin"]?.string ?? ""
    let second = try await run("doc.pin", ["doc": .string(d), "opacity": 0.3, "click_through": true])
    let p2 = second["pin"]?.string ?? ""
    #expect(p1 != p2 && p2.hasPrefix("p"))

    let list = try await run("pin.list", [:])["pins"]?.array ?? []
    let ids = list.compactMap { $0["id"]?.string }
    #expect(ids.suffix(2) == [p1, p2])
    let a = list.first { $0["id"]?.string == p1 }, b = list.first { $0["id"]?.string == p2 }
    #expect(a?["opacity"]?.double == 0.6 && a?["click_through"] == false)
    #expect(b?["opacity"]?.double == 0.3 && b?["click_through"] == true && b?["frame"]?.array?.count == 4)
    #expect(m.wayBack.isActive)

    // Set: opacity clamps, position is the top-left in global points, lock and click-through toggle.
    let set = try await run("pin.set", ["id": .string(p2), "opacity": 0.75, "x": 40, "y": 60, "locked": true, "click_through": false])
    #expect(set["pin"]?["opacity"]?.double == 0.75 && set["pin"]?["locked"] == true && set["pin"]?["click_through"] == false)
    #expect(set["pin"]?["frame"]?.array?.prefix(2).compactMap(\.double) == [40, 60])
    #expect(!m.wayBack.isActive)   // no click-through pin left: the shortcut and monitors are gone
    // The menu bar's Pins section names it and what sets it apart.
    if let pin = m.pin(id: p2) {
        #expect(StatusMenu.pinTitle(pin) == "Pin \(p2.dropFirst())" && StatusMenu.pinDetail(pin) == "75%, locked")
    }

    do {
        _ = try await run("pin.set", ["id": "p999", "opacity": 0.5])
        Issue.record("an unknown pin should fail")
    } catch { #expect(error.code == .notFound) }

    let closed = try await run("pin.close", ["id": .string(p1)])
    #expect(closed["closed"]?.array?.compactMap(\.string) == [p1])
    _ = try await run("pin.close", ["id": "all"])
    #expect(m.count == 0)

    // The settings keys.
    _ = try await run("settings.set", ["key": "pin-click-through", "value": true])
    #expect(settings.pinClickThrough)
}
