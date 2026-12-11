import AppKit
import Testing
import SnaplineUI
@testable import Editor

// MARK: Kind

@Test func toastKindFollowsTheWording() {
    let expected: [(String, ToastKind)] = [
        ("Copied", .success), ("Saved", .success), ("Copied #FF0C01", .success), ("Copied text (3 lines)", .success),
        // A copied value cut with "…" is still a success, not work under way.
        ("Copied QR code: https://example.com/a-long-addre…", .success),
        ("Recognizing text…", .progress), ("Working...", .progress),
        ("No text found", .info), ("No text found in the selection", .info), ("No image on the clipboard", .info),
        ("No active window to capture", .info), ("No earlier capture", .info), ("Rasterized — undo history cleared", .info),
        ("Save folder unavailable — image copied instead", .warning), ("That size is too large to export", .warning),
        ("Capture failed", .error), ("Couldn't save the image", .error), ("Couldn’t rotate the image", .error),
        ("The selected area didn't show up", .error), ("Couldn't change the login item", .error),
    ]
    for (text, kind) in expected {
        #expect(ToastKind.inferred(from: text) == kind, "\(text)")
    }
}

@Test func everyToastKindHasItsOwnMark() {
    let kinds: [ToastKind] = [.success, .info, .warning, .error, .progress]
    #expect(Set(kinds.map(\.icon)).count == kinds.count)
    // A failure wears its own red (statusError); work under way and plain notes stay neutral.
    #expect(ToastKind.error.tint == SLTheme.statusError && ToastKind.progress.tint == SLTheme.info && ToastKind.info.tint == SLTheme.info)
}

// MARK: Size

@Test func toastHugsShortTextAndWrapsLongTextToTwoLines() {
    let short = ToastLayout.metrics(for: "Copied"), longer = ToastLayout.metrics(for: "Couldn't save the image")
    #expect(short.lines == 1 && short.size.height == 36 && longer.size.height == 36)
    #expect(short.size.width < 110 && longer.size.width > short.size.width && longer.size.width < 220)
    // The text's own width, between the mark's column and the trailing padding.
    let textWidth = ceil(("Copied" as NSString).size(withAttributes: [.font: ToastLayout.font]).width)
    #expect(short.size.width == textWidth + ToastLayout.textX + ToastLayout.trailingPadding)

    let two = ToastLayout.metrics(for: String(repeating: "recognised words ", count: 5))
    #expect(two.lines == 2 && two.size.height == 36 + ToastLayout.lineHeight && two.size.width <= ToastLayout.maxWidth)
    // However long: still two lines, as wide as its longest line within the limit; the rest is cut when drawn.
    let huge = ToastLayout.metrics(for: String(repeating: "recognised words ", count: 80))
    #expect(huge.lines == 2 && huge.size.height == two.size.height)
    #expect(huge.size.width <= ToastLayout.maxWidth && huge.size.width > ToastLayout.maxWidth - 60)
    // One unbroken run (an address) wraps too.
    let address = ToastLayout.metrics(for: "Copied " + String(repeating: "a", count: 300))
    #expect(address.lines == 2 && address.size.width <= ToastLayout.maxWidth)
}

@Test func toastKeepsToANarrowScreen() {
    let m = ToastLayout.metrics(for: String(repeating: "recognised words ", count: 5), availableWidth: 300)
    #expect(m.size.width <= 300 - 2 * ToastLayout.screenMargin && m.lines == 2)
}

@Test func toastMarkAndTextSitInsideThePill() {
    for text in ["Copied", String(repeating: "recognised words ", count: 9)] {
        let m = ToastLayout.metrics(for: text), pill = CGRect(origin: .zero, size: m.size)
        #expect(pill.contains(m.iconFrame) && pill.contains(m.textFrame))
        #expect(m.iconFrame.midY == pill.midY && m.textFrame.midY == pill.midY)
        #expect(m.iconFrame.maxX < m.textFrame.minX && m.textFrame.height == CGFloat(m.lines) * ToastLayout.lineHeight)
    }
}

@Test func toastTextIsOneRun() {
    #expect(ToastLayout.displayText("Copied  first line\nsecond\tline \n") == "Copied first line second line")
    #expect(ToastLayout.displayText("Saved") == "Saved")
}

// MARK: Time

@Test func toastStaysLongerForLongTextAndFailures() {
    #expect(ToastLayout.duration(for: "Copied", kind: .success) == 1.5)
    let note = ToastLayout.duration(for: "Rasterized — undo history cleared", kind: .info)
    #expect(note > 1.5 && note < 2.5)
    // Capped, however long the text.
    #expect(ToastLayout.duration(for: String(repeating: "x", count: 500), kind: .success) == 3.1)
    let failure = "Couldn't save the image"
    #expect(ToastLayout.duration(for: failure, kind: .error) == ToastLayout.duration(for: failure, kind: .info) + 1)
    #expect(ToastLayout.duration(for: failure, kind: .warning) == ToastLayout.duration(for: failure, kind: .error))
    // Work under way waits for its result.
    #expect(ToastLayout.duration(for: "Recognizing text…", kind: .progress) >= 10)
}

// MARK: Place

@Test func toastSitsLowOnTheScreenCentre() {
    let visible = CGRect(x: 0, y: 80, width: 1440, height: 800), size = CGSize(width: 100, height: 36)
    #expect(ToastLayout.origin(size: size, anchor: nil, visible: visible) == CGPoint(x: 670, y: 136))
    // A second display to the left, in negative coordinates.
    let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    #expect(ToastLayout.origin(size: size, anchor: nil, visible: left) == CGPoint(x: -1010, y: 56))
    // An anchor on another screen doesn't count.
    #expect(ToastLayout.origin(size: size, anchor: CGRect(x: 3000, y: 0, width: 500, height: 500), visible: visible) == CGPoint(x: 670, y: 136))
}

@Test func toastSitsOverTheEditorCanvasOrUnderAShortOne() {
    let visible = CGRect(x: 0, y: 80, width: 1440, height: 800), size = CGSize(width: 100, height: 36)
    // Low on the canvas's centre.
    let canvas = CGRect(x: 200, y: 300, width: 600, height: 400)
    #expect(ToastLayout.origin(size: size, anchor: canvas, visible: visible) == CGPoint(x: 450, y: 320))
    // A short canvas keeps its image clear: the pill goes just under it…
    let short = CGRect(x: 200, y: 300, width: 600, height: 120)
    #expect(ToastLayout.origin(size: size, anchor: short, visible: visible) == CGPoint(x: 450, y: 254))
    // …unless there is no room there.
    let low = CGRect(x: 200, y: 100, width: 600, height: 120)
    #expect(ToastLayout.origin(size: size, anchor: low, visible: visible) == CGPoint(x: 450, y: 120))
}

@Test func toastStaysOnScreen() {
    let visible = CGRect(x: 0, y: 80, width: 1440, height: 800), size = CGSize(width: 400, height: 52)
    // A canvas hanging off the screen's right and bottom edges.
    let off = CGRect(x: 1300, y: -200, width: 600, height: 400)
    let o = ToastLayout.origin(size: size, anchor: off, visible: visible)
    #expect(o == CGPoint(x: 1440 - 12 - 400, y: 80 + 12))
    // And off the left and top.
    let high = CGRect(x: -500, y: 860, width: 600, height: 400)
    #expect(ToastLayout.origin(size: size, anchor: high, visible: visible) == CGPoint(x: 12, y: 880 - 12 - 52))
    for anchor in [nil, off, high] {
        let frame = CGRect(origin: ToastLayout.origin(size: size, anchor: anchor, visible: visible), size: size)
        #expect(visible.contains(frame))
    }
}

// MARK: The panel

/// Runs `body` with the toast's seams replaced, and puts them back.
@MainActor private func withToast(reduceMotion: Bool = false, _ body: (_ spoken: () -> [String]) -> Void) {
    let announce = Toast.announce, motion = Toast.reduceMotion, anchor = Toast.anchorWindow
    final class Log { var lines: [String] = [] }
    let log = Log()
    Toast.announce = { text, kind in log.lines.append("\(kind): \(text)") }
    Toast.reduceMotion = { reduceMotion }
    Toast.anchorWindow = { nil }
    Toast.hideNow()
    body { log.lines }
    Toast.hideNow()
    Toast.announce = announce
    Toast.reduceMotion = motion
    Toast.anchorWindow = anchor
}

@Test @MainActor func toastShowsItsMessageAndSpeaksIt() {
    withToast { spoken in
        Toast.show("Copied")
        #expect(Toast.isVisible && Toast.content == ToastView.Content(text: "Copied", kind: .success, swatch: nil))
        Toast.show("Couldn't save\nthe image")
        #expect(Toast.content?.kind == .error && Toast.content?.text == "Couldn't save the image")
        Toast.show("Saved to disk", kind: .info)
        #expect(Toast.content?.kind == .info)
        #expect(spoken() == ["success: Copied", "error: Couldn't save the image", "info: Saved to disk"])
        #expect(Toast.hideNow() && Toast.content == nil && !Toast.isVisible)
    }
}

@Test @MainActor func toastPillIsSizedToItsTextAndInsideItsWindow() {
    withToast { _ in
        for text in ["Copied", "Save folder unavailable — image copied instead", String(repeating: "recognised words ", count: 30)] {
            Toast.hideNow()
            Toast.show(text)
            guard let pill = Toast.pillFrame, let window = Toast.window else {
                Issue.record("no toast for \(text)"); continue
            }
            #expect(pill.width <= ToastLayout.maxWidth && pill.height <= 36 + ToastLayout.lineHeight)
            // Room around the pill for its shadow.
            #expect(window.frame == pill.insetBy(dx: -ToastLayout.shadowMargin, dy: -ToastLayout.shadowMargin))
            #expect(!window.isKeyWindow && !window.canBecomeKey && !window.canBecomeMain && !window.hasShadow)
        }
    }
}

/// A window that says where its messages go, as the editor does.
@MainActor private final class AnchoringDelegate: NSObject, NSWindowDelegate, ToastAnchoring {
    let toastAnchorView: NSView?
    init(_ view: NSView?) { toastAnchorView = view }
}

@Test @MainActor func toastSitsOverTheKeyEditorsCanvasWhileItIsOnScreen() {
    withToast { _ in
        // The screen a toast with no anchor goes to: the pointer's.
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main else { return }
        let vf = screen.visibleFrame
        let window = NSWindow(contentRect: CGRect(x: vf.minX + 40, y: vf.minY + 120, width: 520, height: 320), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let delegate = AnchoringDelegate(window.contentView)
        window.delegate = delegate
        Toast.anchorWindow = { window }
        defer { window.close() }

        // Not on screen yet: low on the screen's centre, as without an editor.
        Toast.show("Copied")
        guard let size = Toast.pillFrame?.size else { Issue.record("no toast"); return }
        #expect(Toast.pillFrame?.minY == vf.minY + ToastLayout.screenLift)

        window.orderFront(nil)
        Toast.show("Copied")
        let canvas = window.frame
        #expect(Toast.pillFrame?.origin == ToastLayout.origin(size: size, anchor: canvas, visible: window.screen?.visibleFrame ?? vf))
        #expect(Toast.pillFrame.map { abs($0.midX - canvas.midX) <= 1 && $0.minY == canvas.minY + ToastLayout.anchorLift } == true)
        // The toast takes the window's appearance, as its popovers do.
        window.appearance = NSAppearance(named: .darkAqua)
        Toast.show("Saved")
        #expect(Toast.window?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)

        // A key window with nowhere of its own for messages (Settings): the screen again.
        window.delegate = nil
        Toast.show("Copied")
        #expect(Toast.pillFrame?.minY == vf.minY + ToastLayout.screenLift)
    }
}

@Test @MainActor func aNewToastReplacesTheOldOneInPlace() {
    for reduceMotion in [false, true] {
        withToast(reduceMotion: reduceMotion) { _ in
            Toast.show("Recognizing text…", kind: .progress)
            guard let spinner = Toast.pillFrame, let window = Toast.window else { Issue.record("no toast"); return }
            #expect(Toast.content?.kind == .progress)
            Toast.show("Copied text (3 lines)")
            // The same window and the same foot: one pill turned into the other.
            #expect(Toast.window === window && Toast.content?.kind == .success)
            guard let result = Toast.pillFrame else { Issue.record("no toast"); return }
            #expect(abs(result.midX - spinner.midX) <= 1 && result.minY == spinner.minY)
            // The window covers both pills while one becomes the other.
            #expect(window.frame.contains(result) && window.frame.contains(spinner))
            // A much shorter message after a long one still fits its window.
            Toast.show(String(repeating: "recognised words ", count: 30))
            Toast.show("Saved")
            #expect(Toast.pillFrame.map { window.frame.contains($0) && $0.width < 110 } == true)
        }
    }
}

@Test @MainActor func toastClickDismissesAndOnlyThePillTakesClicks() {
    withToast(reduceMotion: true) { _ in
        Toast.show("Saved")
        guard let view = Toast.window?.contentView as? ToastView else { Issue.record("no toast"); return }
        let pill = view.pillFrame
        #expect(view.hitTest(CGPoint(x: pill.midX, y: pill.midY)) === view)
        // The shadow's margin lets clicks through.
        #expect(view.hitTest(CGPoint(x: pill.minX - 10, y: pill.midY)) == nil && view.hitTest(CGPoint(x: pill.midX, y: pill.maxY + 10)) == nil)
        #expect(view.acceptsFirstMouse(for: nil))
        #expect(view.accessibilityRole() == .staticText && view.accessibilityValue() as? String == "Saved")
    }
}

@Test @MainActor func hoveringHoldsTheToast() {
    withToast { _ in
        Toast.show("Saved")
        guard let view = Toast.window?.contentView as? ToastView else { Issue.record("no toast"); return }
        var changes: [Bool] = []
        let forward = view.onHover
        view.onHover = { changes.append($0); forward?($0) }
        let event = NSEvent()
        view.mouseExited(with: event)   // never entered: nothing to report
        view.mouseEntered(with: event)
        view.mouseEntered(with: event)
        #expect(view.isHovered && changes == [true])
        view.mouseExited(with: event)
        #expect(!view.isHovered && changes == [true, false] && Toast.isVisible)
        // Moving while over a pill that appeared under the pointer counts too.
        view.mouseMoved(with: event)
        view.mouseMoved(with: event)
        #expect(view.isHovered && changes == [true, false, true])
    }
}

// Round 10: over an editor's canvas the pointer passes through the pill, so a stroke can start
// under it; elsewhere it takes clicks (and hover holds it).
@Test @MainActor func toastOverTheCanvasLetsThePointerThrough() {
    withToast { _ in
        Toast.show("Copied")
        #expect(Toast.isVisible && !Toast.passesPointer)
        guard let screen = NSScreen.main else { return }
        let vf = screen.visibleFrame
        let window = NSWindow(contentRect: CGRect(x: vf.minX + 40, y: vf.minY + 120, width: 520, height: 320), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let delegate = AnchoringDelegate(window.contentView)
        window.delegate = delegate
        window.orderFront(nil)
        defer { window.close() }
        Toast.anchorWindow = { window }
        Toast.show("Saved")
        #expect(Toast.passesPointer && (Toast.window?.contentView as? ToastView)?.isHovered == false)
        // Its editor gone: the next message takes clicks again.
        window.orderOut(nil)
        Toast.show("Copied")
        #expect(Toast.isVisible && !Toast.passesPointer)
    }
}

// Round 10: a replaced message's old mark and text leave the pill once they have faded.
@Test @MainActor func replacedMarksLeaveThePillAfterTheirFade() async {
    let announce = Toast.announce, anchor = Toast.anchorWindow
    Toast.announce = { _, _ in }
    Toast.anchorWindow = { nil }
    defer {
        Toast.hideNow()
        Toast.announce = announce
        Toast.anchorWindow = anchor
    }
    Toast.hideNow()
    Toast.show("Recognizing text…", kind: .progress)
    Toast.show("Copied text (3 lines)")
    guard let view = Toast.window?.contentView as? ToastView else { Issue.record("no toast"); return }
    #expect(view.pillContentCount == 4)   // the old pair fading, the new pair
    // The main actor free, the fades (and the pill's change of size, 0.24 s) run to their end.
    for _ in 0..<40 where view.pillContentCount > 2 { try? await Task.sleep(for: .milliseconds(50)) }
    #expect(view.pillContentCount == 2)
}

// MARK: Action

@Test func anActionSitsAtThePillsEndInAConcentricCapsuleAndHoldsTheToastLonger() throws {
    let plain = ToastLayout.metrics(for: "Using your Safari style")
    let m = ToastLayout.metrics(for: "Using your Safari style", action: "Undo")
    let capsule = try #require(m.actionFrame)
    #expect(plain.actionFrame == nil && m.size.width > plain.size.width && m.size.height == plain.size.height)
    // As far from the pill's end as from its top and bottom: the two curves share a centre.
    let inset = m.size.width - capsule.maxX
    #expect(abs(inset - capsule.minY) < 0.01 && abs(inset + capsule.height / 2 - ToastLayout.cornerRadius) < 0.01)
    // The text stops before the action; the word sits inside its capsule.
    #expect(m.textFrame.maxX + ToastLayout.actionGap <= capsule.minX + 0.01)
    #expect(capsule.contains(try #require(m.actionTextFrame).insetBy(dx: 0.5, dy: 0.5)))
    // Time to reach it.
    #expect(ToastLayout.duration(for: "Using your Safari style", kind: .info, hasAction: true)
            == ToastLayout.duration(for: "Using your Safari style", kind: .info) + 3)
}
