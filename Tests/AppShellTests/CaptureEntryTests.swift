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
private func makeCoordinator(log: Log, settings s: Settings = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)) -> CaptureCoordinator {
    _ = NSApplication.shared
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

/// The real release: the cards step off the screen, letting go of every hot key they held (they
/// come back, settled, when the capture ends).
@Test @MainActor func releasingTheHUDsHidesTheCardsAndTheirHotKeys() async {
    _ = NSApplication.shared
    var held: Set<UInt32> = [], next: UInt32 = 1
    let saved = ThumbnailPanel.keyGrab
    defer { ThumbnailPanel.keyGrab = saved }
    ThumbnailPanel.keyGrab = ThumbnailKeyGrab(grab: { _, _ in next += 1; held.insert(next); return next },
                                              release: { held.remove($0) })
    ThumbnailPanel.show(image: TestImages.solid(width: 40, height: 30, rgba: (9, 9, 9, 255)), scale: 1, hide: .manual,
                        fileName: { "t" }, actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
    #expect(ThumbnailPanel.isShowing && !held.isEmpty)
    defer { ThumbnailPanel.dismiss() }
    let release = Task { await CaptureCoordinator.dismissHUDs() }
    for _ in 0..<50 where ThumbnailPanel.isShowing { await Task.yield() }
    // Hidden at once, before the pause for the screen to update (another test's capture ending
    // during that pause may bring them back, as the end of a capture does).
    #expect(!ThumbnailPanel.isShowing && held.isEmpty)
    await release.value
    #expect(held.isEmpty)
}

/// A window on a 1× display captured while the pointer sits on a 2× one (or the reverse): the
/// image keeps the scale ScreenCaptureKit rendered it at, through every background.
@Test @MainActor func windowCapturesKeepTheScaleTheyWereRenderedAt() async throws {
    for bg in WindowBackground.allCases where bg != .wallpaper {
        for scale in [CGFloat(1), 2, 3] {
            let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
            s.windowBackground = bg
            let c = makeCoordinator(log: Log(), settings: s)
            c.captureWindow = { _, _, _ in
                CapturedWindow(image: TestImages.solid(width: 300, height: 200, rgba: (9, 9, 9, 255)), scale: scale)
            }
            let shot = try await c.windowImage(42, kind: .anyWindow)
            #expect(shot.scale == scale, "\(bg) at \(scale)x")
            #expect(shot.image.width == 300 && shot.image.height == 200, "\(bg)")
        }
    }
}

/// End to end: a window picked in the overlay is delivered at the window's scale, not the pointer display's.
@Test @MainActor func aPickedWindowIsDeliveredAtItsOwnScale() async {
    let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    s.afterCaptureShow = false
    s.afterCaptureCopy = true
    let c = makeCoordinator(log: Log(), settings: s)
    c.selectOnScreen = { _, _, _, _ in .window(42) }
    let odd: CGFloat = 1.5   // no real display has it, so it can only come from the capture
    c.captureWindow = { id, _, _ in
        #expect(id == 42)
        return CapturedWindow(image: TestImages.solid(width: 30, height: 20, rgba: (9, 9, 9, 255)), scale: odd)
    }
    let delivered: CGFloat = await withCheckedContinuation { done in
        c.runOutputs = { _, scale, _, _ in done.resume(returning: scale) }
        Task { await c.perform(.anyWindow) }
    }
    #expect(delivered == odd)
}
