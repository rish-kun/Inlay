import AppKit
import Annotations
import CoreText
import Imaging
import Recognition
import Testing
import TestSupport
@testable import Editor

// Redact Sensitive Info in a real (hidden) editor: one undo step, the toast's Undo, the review's
// toggles, the style it draws in, and the toasts it shows. The made-up findings stand in for OCR
// where the test is about the editor; one test reads a rendered email with the real OCR.

@MainActor private func makeEditor(_ image: CGImage = TestImages.solid(width: 600, height: 200, rgba: (250, 250, 250, 255))) -> EditorWindowController {
    _ = NSApplication.shared
    let noop: @MainActor (CGImage) -> Void = { _ in }
    return EditorWindowController(image: image, scale: 1, escCopies: true, actions: EditorActions(copy: { _ in nil }, save: noop, saveAs: noop, pin: noop))
}

private let findings = [
    SensitiveFinding(kind: .email, text: "jane.doe@example.com", box: CGRect(x: 20, y: 20, width: 200, height: 24)),
    SensitiveFinding(kind: .email, text: "ops@example.org", box: CGRect(x: 20, y: 60, width: 160, height: 24)),
    SensitiveFinding(kind: .key, text: "sk-" + "proj-" + "q7Rk2PzX9mWb4TfLs8JdN3vYc6", box: CGRect(x: 20, y: 100, width: 320, height: 24)),
]

@MainActor private func redactAll(_ e: EditorWindowController) {
    let mode = e.redactionMode()
    e.applyRedaction(findings.compactMap { f in e.redactionAnnotation(f, mode: mode).map { RedactionState.Item(finding: f, annotation: $0) } })
}

@MainActor private func conceals(_ e: EditorWindowController) -> [Annotation] { e.editorDocument.annotations.filter(\.shape.isConceal) }

@Test @MainActor func aRedactionIsOneUndoStep() {
    let e = makeEditor()
    redactAll(e)
    #expect(conceals(e).count == 3)
    // Strong enough to read nothing back, whatever the shared size was.
    #expect(conceals(e).allSatisfy { $0.style.sizeStep >= 3 })
    e.editorUndo(nil)
    #expect(conceals(e).isEmpty)
    e.editorRedo(nil)
    #expect(conceals(e).count == 3)
}

@Test @MainActor func theToastsUndoKeepsLaterEdits() {
    let e = makeEditor()
    redactAll(e)
    e.undoRedaction()
    #expect(e.editorDocument.annotations.isEmpty && e.editorDocument.canRedo)
    e.editorRedo(nil)
    // An edit after the redaction stays when its Undo is clicked: only the conceals go.
    let box = Annotation(id: UUID(), shape: .rect(CGRect(x: 400, y: 20, width: 80, height: 40)), style: .default)
    e.apply(.add(box))
    e.undoRedaction()
    #expect(e.editorDocument.annotations.map(\.id) == [box.id])
}

@Test @MainActor func theReviewShowsAndHidesItemsAndKinds() {
    let e = makeEditor()
    redactAll(e)
    e.setRedacted([0], false)
    #expect(e.redactionItemsOn == [false, true, true])
    // A kind (both emails) as one step.
    e.setRedacted([0, 1], false)
    #expect(e.redactionItemsOn == [false, false, true])
    e.editorUndo(nil)
    #expect(e.redactionItemsOn == [false, true, true])
    e.setRedacted([0, 1, 2], true)
    #expect(e.redactionItemsOn == [true, true, true] && conceals(e).count == 3)

    let view = RedactionReviewView(entries: findings.map { .init(kind: $0.kind, preview: $0.preview, on: true) })
    #expect(view.kindBoxes.map(\.kind) == [.email, .key])
    // Only masked previews are on screen.
    #expect(view.itemBoxes.values.allSatisfy { box in !findings.contains { $0.text == box.title } })
    var toggled: [([Int], Bool)] = []
    view.onToggle = { toggled.append(($0, $1)) }
    view.kindBoxes.first { $0.kind == .email }?.box.performPress()
    #expect(toggled.count == 1 && toggled[0].0 == [0, 1] && toggled[0].1 == false)
    view.update(on: [false, false, true])
    #expect(view.kindBoxes.first { $0.kind == .email }?.box.isOn == false && view.itemBoxes[2]?.isOn == true)
}

@Test @MainActor func theStyleComesFromSettingsElseTheBlurTool() {
    let e = makeEditor()
    e.currentStyle.conceal = .pixelateText
    #expect(e.redactionMode() == .pixelate)
    e.preferences.redaction.style = .solid
    #expect(e.redactionMode() == .erase)
    #expect(e.redactionMode(.blur) == .blur)
}

@Test @MainActor func textAlreadyUnderAConcealIsntCoveredTwice() {
    let e = makeEditor()
    e.apply(.add(Annotation(id: UUID(), shape: .conceal(CGRect(x: 10, y: 10, width: 300, height: 50), mode: .blur, regions: []), style: .default)))
    #expect(e.isHidden(findings[0].box))
    #expect(!e.isHidden(findings[2].box))
}

@Test @MainActor func aBlankImageSaysNothingWasFound() async {
    let e = makeEditor()
    let said = await e.redactInteractively(kinds: [.email])?.value
    #expect(said == "Nothing sensitive found")
    #expect(e.editorDocument.annotations.isEmpty)
}

private func rendered(_ text: String) -> CGImage {
    let ctx = CGContext(data: nil, width: 1400, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: 1400, height: 160))
    let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(.system, 48, nil)!,
                                                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]
    ctx.textPosition = CGPoint(x: 30, y: 55)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs)), ctx)
    return ctx.makeImage()!
}

@Test @MainActor func redactFindsHidesAndSaysHowMany() async {
    let e = makeEditor(rendered("Write to jane.doe@example.com today"))
    // Vision's reading varies between runs on macOS 27: up to three tries.
    var said: String?
    for _ in 0..<3 where conceals(e).isEmpty { said = await e.redactInteractively(kinds: [.email])?.value }
    #expect(conceals(e).count == 1)
    #expect(said == "Redacted 1 item")
    // Running it again adds nothing: the email is already hidden (or, if Vision misread it this
    // time, nothing is found; never a second conceal).
    said = await e.redactInteractively(kinds: [.email])?.value
    #expect(conceals(e).count == 1 && ["Nothing new to redact", "Nothing sensitive found"].contains(said))
}

@Test @MainActor func wideningTheCropBeforeTheNextCopyHidesWhatItNowShows() async throws {
    var copies = 0
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: TestImages.solid(width: 600, height: 200, rgba: (250, 250, 250, 255)), scale: 1, escCopies: true,
                                   actions: EditorActions(copy: { _ in copies += 1; return nil }, save: noop, saveAs: noop, pin: noop))
    e.preferences.redaction.beforeOutput = true
    e.preferences.redaction.kinds = [.email, .key]
    var scans = 0
    e.redaction.scanner = { _, _ in scans += 1; return findings }
    // Cropped to the two emails: the key (y 100…124) is outside.
    e.apply(.crop(old: e.editorDocument.cropRect, new: CGRect(x: 0, y: 0, width: 600, height: 90)))
    e.copyImage(nil)
    _ = await e.redactionStore?.task?.value
    #expect(copies == 1 && scans == 1)
    #expect(conceals(e).count == 2 && !e.isHidden(findings[2].box))
    // Widened to the whole image: the key is hidden before the second copy, without reading the image again.
    e.apply(.crop(old: e.editorDocument.cropRect, new: CGRect(x: 0, y: 0, width: 600, height: 200)))
    e.copyImage(nil)
    #expect(copies == 2 && scans == 1)
    #expect(e.isHidden(findings[2].box) && conceals(e).count == 3)
    // What the user shows again stays shown at the next copy.
    e.setRedacted([0], false)
    e.copyImage(nil)
    #expect(copies == 3 && conceals(e).count == 2)
}

@Test @MainActor func aDragOutIsRedactedFirstAndDropsNothingWhenTheImageCantBeRead() async throws {
    let e = makeEditor()
    e.preferences.redaction.beforeOutput = true
    e.preferences.redaction.kinds = [.email, .key]
    e.redaction.scanner = { _, _ in findings }
    // Not read yet: the drag's image comes once the redaction is done.
    let content = try #require(e.dragOutContent())
    #expect(await content.value != nil)
    #expect(conceals(e).count == 3)
    // Read already: nothing to wait for (the drag's own image is redacted).
    #expect(e.dragOutContent() == nil)

    let unreadable = makeEditor()
    unreadable.preferences.redaction.beforeOutput = true
    unreadable.redaction.scanner = { _, _ in nil }
    #expect(await unreadable.dragOutContent()?.value == nil, "a failed reading drops nothing")
    #expect(makeEditor().dragOutContent() == nil, "the setting off: the drag goes as it always has")
    let nothingChosen = makeEditor()
    nothingChosen.preferences.redaction.beforeOutput = true
    nothingChosen.preferences.redaction.kinds = []
    #expect(nothingChosen.dragOutContent() == nil, "no kinds to look for: the drag goes as it is")
}

/// With "Redact before Copy or Save" on, the editor reads the image as it opens, and the Copy that
/// follows uses that reading instead of reading the image again.
@Test @MainActor func theImageIsReadOnceAheadOfTheFirstCopy() async throws {
    var copies = 0
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let e = EditorWindowController(image: TestImages.solid(width: 600, height: 200, rgba: (250, 250, 250, 255)), scale: 1, escCopies: true,
                                   actions: EditorActions(copy: { _ in copies += 1; return nil }, save: noop, saveAs: noop, pin: noop))
    e.preferences.redaction.beforeOutput = true
    e.preferences.redaction.kinds = [.email, .key]
    var scans = 0
    e.redaction.scanner = { _, _ in
        scans += 1
        try? await Task.sleep(for: .milliseconds(50))
        return findings
    }
    let ahead = e.prefetchSensitiveReading()
    #expect(ahead != nil && e.prefetchSensitiveReading() == nil)   // a second call shares the first reading
    e.copyImage(nil)                                   // while the reading is still running
    _ = await e.redactionStore?.task?.value
    #expect(scans == 1 && copies == 1 && conceals(e).count == 3)
    // Off, or with nothing to look for: no reading ahead.
    let off = makeEditor()
    var offScans = 0
    off.redaction.scanner = { _, _ in offScans += 1; return [] }
    #expect(off.prefetchSensitiveReading() == nil)
    off.preferences.redaction.beforeOutput = true
    off.preferences.redaction.kinds = []
    #expect(off.prefetchSensitiveReading() == nil && offScans == 0)
}

/// A reading already under way for the capture (its automatic copy, or its card) is the editor's
/// reading too; a failed one isn't kept, so the next output tries again.
@Test @MainActor func aSharedReadingIsUsedAndAFailedOneIsntKept() async throws {
    let e = makeEditor()
    let image = e.baseImage
    e.preferences.redaction.beforeOutput = true
    e.preferences.redaction.kinds = [.email]
    var own = 0, shared = 0
    e.redaction.scanner = { _, _ in own += 1; return findings }
    let failed = try #require(e.shareSensitiveReading(of: image, kinds: [.email]) { shared += 1; return nil })
    await failed.value
    #expect(shared == 1 && !e.redaction.hasReading(of: image, kinds: [.email]))
    let found = await e.redaction.read(image, kinds: [.email])
    #expect(found?.count == 3 && own == 1)
    #expect(e.redaction.hasReading(of: image, kinds: [.email]))
    // Already read, another image, or other kinds: nothing shared.
    #expect(e.shareSensitiveReading(of: image, kinds: [.email]) { shared += 1; return [] } == nil)
    #expect(e.shareSensitiveReading(of: TestImages.solid(width: 10, height: 10, rgba: (0, 0, 0, 255)), kinds: [.email]) { [] } == nil)
    #expect(e.shareSensitiveReading(of: image, kinds: [.key]) { [] } == nil)
    #expect(shared == 1)
}

/// The dark panel on the paste should be replaced with its light border, even if there's
/// already a conceal at the same coordinates underneath it.
@Test @MainActor func copyChecksPastedPixelsAndRemapsThemWithoutRepeatingOCR() async throws {
    var copied: SharedPNG?
    let noop: @MainActor (CGImage) -> Void = { _ in }
    let base = TestImages.solid(width: 600, height: 200, rgba: (0, 0, 0, 255))
    let e = EditorWindowController(image: base, scale: 1, escCopies: true,
                                   actions: EditorActions(copy: { copied = $0; return nil }, save: noop, saveAs: noop, pin: noop))
    let pb = NSPasteboard.withUniqueName()
    defer { pb.releaseGlobally() }
    e.annotationPasteboard = pb
    e.preferences.redaction = RedactionPreferences(kinds: [.key], style: .solid, beforeOutput: true)
    let paste = TestImages.panels()
    var scans = 0
    e.redaction.scanner = { image, kinds in
        scans += 1
        #expect(kinds == [.key])
        if image === base { return [] }
        #expect(image === paste)
        return [SensitiveFinding(kind: .key, text: "fake", box: TestImages.panelA.insetBy(dx: -4, dy: -4))]
    }
    e.copyImage(nil)
    _ = await e.redaction.task?.value
    #expect(scans == 1 && copied != nil)
    copied = nil
    let center = CGPoint(x: 150, y: 60)
    try e.scriptErase(CGRect(x: 100, y: 20, width: 120, height: 90))
    let a = e.scriptInsertImage(paste, sourceScale: 1, rect: CGRect(x: 100, y: 20, width: 150, height: 120), select: true)
    let before = try #require(e.exportImage())
    #expect(PixelReader.color(before, at: center)!.r < 70)
    e.copy(nil) // ⌘C while the paste is selected mustn't include a raw annotation PNG.
    _ = await e.redaction.task?.value
    #expect(pb.data(forType: AnnotationClip.type) == nil)
    let data = try #require(copied?.pngData(waitingAtMost: 5))
    let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let out = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    #expect(PixelReader.color(out, at: center)!.r > 220)
    #expect(scans == 2 && conceals(e).count == 2 && !e.redactsBeforeOutput)

    // The same image past the base's edge is visible on the extended canvas.
    e.apply(.update(old: a, new: AnnotationEditing.moved(a, dx: 520, dy: 0)))
    let drag = try #require(e.dragOutContent())
    let extended = try #require(await drag.value)
    #expect(PixelReader.color(extended, at: CGPoint(x: 670, y: 60))!.r > 220)
    #expect(scans == 2)
}

@Test @MainActor func anUnreadablePasteBlocksAllOutputsAndCanBeRetried() async throws {
    let e = makeEditor()
    e.preferences.redaction = RedactionPreferences(kinds: [.key], beforeOutput: true)
    let paste = TestImages.panels()
    var reads = 0, outputs = 0
    e.redaction.scanner = { image, _ in
        guard image === paste else { return [] }
        reads += 1
        return reads < 3 ? nil : []
    }
    _ = try await e.scanSensitive(kinds: [.key])
    e.scriptInsertImage(paste, sourceScale: 1)
    e.redactingFirst { outputs += 1 }
    _ = await e.redaction.task?.value
    #expect(outputs == 0 && e.redactsBeforeOutput)
    let drag = try #require(e.dragOutContent())
    #expect(await drag.value == nil)
    e.redactingFirst { outputs += 1 }
    _ = await e.redaction.task?.value
    #expect(outputs == 1 && reads == 3)
}

@Test @MainActor func insertingAnImageDuringAReadBlocksThePendingOutput() async {
    let e = makeEditor()
    e.preferences.redaction.beforeOutput = true
    var outputs = 0
    e.redaction.scanner = { [weak e] _, _ in
        e?.scriptInsertImage(TestImages.panels(), sourceScale: 1)
        return []
    }
    e.redactingFirst { outputs += 1 }
    _ = await e.redaction.task?.value
    #expect(outputs == 0 && e.redactsBeforeOutput)
}

@Test @MainActor func cancellingOneReaderLeavesTheOtherReaderAndTheCacheAlone() async {
    let e = makeEditor()
    var scans = 0
    var resume: CheckedContinuation<Void, Never>?
    e.redaction.scanner = { _, _ in
        scans += 1
        await withCheckedContinuation { resume = $0 }
        return Task.isCancelled ? nil : findings
    }
    let first = Task.immediate { await e.redaction.read(e.baseImage, kinds: [.key]) }
    let second = Task.immediate { await e.redaction.read(e.baseImage, kinds: [.key]) }
    first.cancel()
    #expect(await first.value == nil)
    resume?.resume()
    #expect(await second.value == findings)
    #expect(await e.redaction.read(e.baseImage, kinds: [.key]) == findings)
    #expect(scans == 1)
}
