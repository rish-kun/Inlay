import AppKit
import Testing
import TestSupport
@testable import AppShell
import Capture
import Overlay

// Final review, Important 2: closing the window mid-recording must resume global hotkeys.
@Test @MainActor func recorderResumesHotkeysWhenItsWindowCloses() {
    _ = NSApplication.shared
    let center = HotkeyCenter()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let rec = ShortcutRecorderView(frame: NSRect(x: 10, y: 10, width: 150, height: 24))
    rec.center = center
    window.contentView?.addSubview(rec)
    rec.beginRecording()
    #expect(center.isPaused)
    window.close()
    #expect(!center.isPaused)
}

// Final review, Important 3: copy/save must not delay presenting the capture.
@Test @MainActor func deliverDoesNotWaitForCopyAndSave() async {
    _ = NSApplication.shared
    let s = Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!)
    s.afterCaptureShow = false
    s.afterCaptureCopy = true
    s.afterCaptureSave = true
    let capture = CaptureService()
    let coordinator = CaptureCoordinator(settings: s, capture: capture, overlay: OverlayController(capture: capture))
    final class Box: @unchecked Sendable { var started = false }
    let box = Box()
    coordinator.runOutputs = { _, _, _, _ in
        box.started = true
        try? await Task.sleep(for: .seconds(2))
    }
    let start = ContinuousClock.now
    await coordinator.deliver(TestImages.solid(width: 10, height: 10, rgba: (1, 2, 3, 255)), scale: 1, kind: .fullscreen)
    #expect(ContinuousClock.now - start < .milliseconds(500))
    try? await Task.sleep(for: .milliseconds(50))
    #expect(box.started)
}
