import AppKit
import Capture
import Editor
import Overlay
import Testing
import TestSupport
@testable import AppShell

/// A coordinator whose screen is stood in for: the overlay is cancelled at once and every step
/// is logged, so a test can see that the HUDs were released before the overlay came up.
@MainActor
private func makeCoordinator(log: Log) -> CaptureCoordinator {
    _ = NSApplication.shared
    let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    let capture = CaptureService()
    let c = CaptureCoordinator(settings: s, capture: capture, overlay: OverlayController(capture: capture))
    c.screenCaptureGranted = { true }
    c.releaseHUDs = { log.steps.append("release") }
    c.selectOnScreen = { mode, _, _, _ in
        log.steps.append(mode == .window ? "overlay window" : "overlay area")
        return .cancelled
    }
    return c
}

@MainActor private final class Log { var steps: [String] = [] }

@Test @MainActor func everyOverlayEntryReleasesTheHUDsFirst() async {
    let entries: [(String, (CaptureCoordinator) async -> Void, String)] = [
        ("area", { await $0.perform(.area) }, "overlay area"),
        ("window", { await $0.perform(.anyWindow) }, "overlay window"),
        ("repeat with no stored area", { await $0.perform(.repeatArea) }, "overlay area"),
        ("manual scrolling", { await $0.perform(.manualScrolling) }, "overlay area"),
        ("OCR by shortcut", { await $0.recognizeText() }, "overlay area"),
        ("Add Capture from the editor", { _ = await $0.captureAreaOnly() }, "overlay area"),
    ]
    for (name, enter, overlay) in entries {
        let log = Log()
        await enter(makeCoordinator(log: log))
        #expect(log.steps == ["release", overlay], "\(name)")
    }
}

@Test @MainActor func aSecondCaptureWhileOneRunsIsIgnored() async {
    let log = Log()
    let c = makeCoordinator(log: log)
    var inner: [String] = []
    c.selectOnScreen = { _, _, _, _ in
        log.steps.append("overlay area")
        _ = await c.captureAreaOnly()   // e.g. the OCR shortcut pressed during an area capture
        inner = log.steps
        return .cancelled
    }
    await c.perform(.area)
    #expect(inner == ["release", "overlay area"])
}

/// The real release: the card goes, and with it every hot key it held.
@Test @MainActor func releasingTheHUDsDismissesTheCardAndItsHotKeys() async {
    _ = NSApplication.shared
    var held: Set<UInt32> = [], next: UInt32 = 1
    let saved = ThumbnailPanel.keyGrab
    defer { ThumbnailPanel.keyGrab = saved }
    ThumbnailPanel.keyGrab = ThumbnailKeyGrab(grab: { _, _ in next += 1; held.insert(next); return next },
                                              release: { held.remove($0) })
    ThumbnailPanel.show(image: TestImages.solid(width: 40, height: 30, rgba: (9, 9, 9, 255)), scale: 1, hide: .manual,
                        fileName: { "t" }, actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
    #expect(ThumbnailPanel.isShowing && !held.isEmpty)
    await CaptureCoordinator.dismissHUDs()
    #expect(!ThumbnailPanel.isShowing)
    #expect(held.isEmpty)
}
