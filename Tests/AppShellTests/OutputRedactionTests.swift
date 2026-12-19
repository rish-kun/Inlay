import AppKit
import Capture
import Editor
import Overlay
import Recognition
import Testing
import TestSupport
@testable import AppShell

// Settings ▸ Privacy's "Redact before Copy or Save" outside the editor: the automatic copy and
// save after a capture, and the capture card's drag-out. Made-up findings stand in for OCR.

/// White, with a black bar where the made-up key is: covering it with a solid fill turns it white.
private func shot() -> CGImage {
    let ctx = CGContext(data: nil, width: 400, height: 120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 120))
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    // Image coordinates are top-left; the bar is at y 40…60 from the top.
    ctx.fill(CGRect(x: 40, y: 120 - 60, width: 200, height: 20))
    return ctx.makeImage()!
}

private let key = SensitiveFinding(kind: .key, text: "sk-" + "proj-" + "q7Rk2PzX9mWb4TfLs8JdN3vYc6", box: CGRect(x: 40, y: 40, width: 200, height: 20))

/// The grey level at (x, y) from the top left.
private func grey(_ image: CGImage, _ x: Int, _ y: Int) -> Int {
    var px = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return Int(px[0])
}

@MainActor private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-redact-\(UUID())")!)
    let coordinator: CaptureCoordinator
    var outputs: [CGImage] = []
    var scans = 0
    var found: [SensitiveFinding]? = [key]

    init(on: Bool) {
        _ = NSApplication.shared
        settings.afterCaptureShow = false
        settings.afterCaptureCopy = true
        settings.redactBeforeOutput = on
        settings.redactStyle = .solid
        settings.redactKinds = [.key, .email]
        let capture = CaptureService()
        coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
        coordinator.runOutputs = { [weak self] image, _, _, _ in self?.outputs.append(image) }
        coordinator.sensitiveScanner = { [weak self] _, _ in
            self?.scans += 1
            return self?.found
        }
    }

    /// Waits (briefly) for the automatic outputs' task.
    func settle(_ done: () -> Bool) async {
        for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }
}

@Suite(.serialized) @MainActor struct OutputRedactionTests {
    @Test func theAutomaticCopyIsRedactedFirst() async {
        let rig = Rig(on: true)
        let image = shot()
        #expect(grey(image, 100, 50) < 20)
        await rig.coordinator.deliver(image, scale: 1, kind: .area)
        await rig.settle { !rig.outputs.isEmpty }
        #expect(rig.scans == 1 && rig.outputs.count == 1)
        let out = rig.outputs.first
        #expect(out !== image && out.map { grey($0, 100, 50) > 200 } == true, "the key is covered")
        #expect(out.map { $0.width == 400 && $0.height == 120 } == true)
    }

    @Test func anUnreadableCaptureIsntCopiedAndTheUserIsTold() async {
        let rig = Rig(on: true)
        rig.found = nil
        var toasts: [String] = []
        let listening = Toast.observe { text, _, _ in if text.contains("sensitive info") { toasts.append(text) } }
        defer { Toast.stopObserving(listening) }
        await rig.coordinator.deliver(shot(), scale: 1, kind: .area)
        await rig.settle { !toasts.isEmpty }
        #expect(rig.outputs.isEmpty, "nothing unredacted goes out")
        #expect(toasts == ["Couldn't check the image for sensitive info, so it wasn't copied"])
    }

    @Test func withTheSettingOffNothingIsReadOrChanged() async {
        let rig = Rig(on: false)
        let image = shot()
        await rig.coordinator.deliver(image, scale: 1, kind: .area)
        await rig.settle { !rig.outputs.isEmpty }
        #expect(rig.scans == 0 && rig.outputs.first === image)
        #expect(rig.coordinator.cardActions(image, scale: 1, historyID: nil).dragContent == nil)
    }

    @Test func aCardsDragOutDropsTheRedactedImageAndReadsItOnce() async throws {
        let rig = Rig(on: true)
        let image = shot()
        let actions = rig.coordinator.cardActions(image, scale: 1, historyID: nil)
        let drag = try #require(actions.dragContent)
        let first = await drag().value
        #expect(first.map { grey($0, 100, 50) > 200 } == true)
        _ = await drag().value
        #expect(rig.scans == 1, "one reading per capture")

        rig.found = nil
        let unreadable = rig.coordinator.cardActions(image, scale: 1, historyID: nil)
        #expect(await unreadable.dragContent?().value == nil, "nothing is dropped when the image couldn't be checked")
    }
}

/// A capture is read once however its outputs ask: reading ahead (the card appearing), the
/// findings an editor opened on it shares, and the redacted image all use that one reading, and
/// the redacted copy is drawn off the main thread.
@Test @MainActor func aCaptureIsReadOnceAheadAndShared() async {
    var scans = 0
    let image = shot()
    let redaction = OutputRedaction(image: image, scale: 1, preferences: RedactionPreferences(kinds: [.key], beforeOutput: true)) { _, _ in
        scans += 1
        try? await Task.sleep(for: .milliseconds(30))
        return [key]
    }
    #expect(redaction.lookingFor == [.key])
    redaction.prefetch()
    redaction.prefetch()
    #expect(await redaction.findings() == [key])
    guard case .redacted(let out, let count) = await redaction.outcome() else { Issue.record("not redacted"); return }
    #expect(count == 1 && out.width == image.width && grey(out, 100, 50) > 20)
    #expect(scans == 1)
}

@Test @MainActor func dismissingACardStopsItsAbandonedReading() async {
    let rig = Rig(on: true)
    let image = shot()
    var cancelled = false
    let (gate, release) = AsyncStream<Void>.makeStream()
    defer { release.finish() }
    let check = OutputRedaction(image: image, scale: 1, preferences: rig.settings.redaction) { _, _ in
        for await _ in gate {}
        cancelled = Task.isCancelled
        return nil
    }
    let actions = rig.coordinator.cardActions(image, scale: 1, historyID: nil, redaction: check)
    check.prefetch()
    actions.cancel()
    await rig.settle { cancelled }
    #expect(cancelled)
}

@Test @MainActor func aPendingOutputKeepsTheReadingAfterDismissal() async {
    let rig = Rig(on: true)
    let image = shot()
    var scans = 0
    var resume: CheckedContinuation<Void, Never>?
    let check = OutputRedaction(image: image, scale: 1, preferences: rig.settings.redaction) { _, _ in
        scans += 1
        await withCheckedContinuation { resume = $0 }
        return Task.isCancelled ? nil : [key]
    }
    check.prefetch()
    let pending = Task.immediate { await check.outcome() }
    check.cancel()
    await Task.yield()
    resume?.resume()
    guard case .redacted(let out, _) = await pending.value else { Issue.record("lost the output"); return }
    #expect(scans == 1 && grey(out, 100, 50) > 200)
}

@Test @MainActor func anEditorTakesOverTheCardReadingAndReleasesItOnClose() async throws {
    let rig = Rig(on: true)
    let image = shot()
    var scans = 0, cancelled = false
    let (gate, release) = AsyncStream<Void>.makeStream()
    defer { release.finish() }
    let check = OutputRedaction(image: image, scale: 1, preferences: rig.settings.redaction) { _, _ in
        scans += 1
        for await _ in gate {}
        cancelled = Task.isCancelled
        return nil
    }
    var opened: EditorWindowController?
    rig.coordinator.presentEditor = { editor, _, _ in opened = editor }
    let actions = rig.coordinator.cardActions(image, scale: 1, historyID: nil, redaction: check)
    check.prefetch()
    actions.cancel() // the card leaves before invoking Edit
    actions.edit()
    let editor = try #require(opened)
    await Task.yield()
    #expect(scans == 1 && !cancelled)
    editor.windowWillClose(Notification(name: NSWindow.willCloseNotification))
    await rig.settle { cancelled }
    #expect(scans == 1 && cancelled)
}
