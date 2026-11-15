import AppKit
import SnaplineUI
import Testing
import TestSupport
@testable import Editor

// MARK: - Placement (pure)

private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1050)
private let card = CGSize(width: 202, height: 180)

@Test func cardSitsAboveLeftOfThePointer() {
    let o = ThumbnailPlacement.origin(at: CGPoint(x: 960, y: 500), size: card, visibleFrame: screen)
    #expect(o == CGPoint(x: 960 - 10 - 202, y: 510))
}

@Test func cardFlipsRightNearTheLeftEdge() {
    let o = ThumbnailPlacement.origin(at: CGPoint(x: 60, y: 300), size: card, visibleFrame: screen)
    #expect(o == CGPoint(x: 70, y: 310))
}

@Test func cardFlipsBelowNearTheTopAndClearsTheArrow() {
    // Top right: below and to the left of the pointer.
    let tr = ThumbnailPlacement.origin(at: CGPoint(x: 1890, y: 1030), size: card, visibleFrame: screen)
    #expect(tr == CGPoint(x: 1890 - 10 - 202, y: 1030 - 26 - 180))
    // Top left: below and right, past the arrow cursor.
    let tl = ThumbnailPlacement.origin(at: CGPoint(x: 30, y: 1030), size: card, visibleFrame: screen)
    #expect(tl == CGPoint(x: 30 + 26, y: 1030 - 26 - 180))
}

@Test func cardStaysInsideTheVisibleFrame() {
    // Bottom corners: above the pointer, so nothing to clamp.
    let bl = ThumbnailPlacement.origin(at: CGPoint(x: 20, y: 95), size: card, visibleFrame: CGRect(x: 0, y: 90, width: 1920, height: 960))
    #expect(bl == CGPoint(x: 30, y: 105))
    // A pointer on the menu bar's edge of a short screen: pinned to the margin.
    let small = CGRect(x: 0, y: 0, width: 400, height: 190)
    let o = ThumbnailPlacement.origin(at: CGPoint(x: 200, y: 180), size: card, visibleFrame: small)
    #expect(o.y == 8 && o.x >= 8 && o.x + card.width <= 392)
    // A screen left of the main one (negative x) works the same way.
    let left = CGRect(x: -1440, y: 0, width: 1440, height: 875)
    let p = ThumbnailPlacement.origin(at: CGPoint(x: -1430, y: 870), size: card, visibleFrame: left)
    #expect(left.insetBy(dx: 8, dy: 8).contains(CGRect(origin: p, size: card)))
    // Bigger than the screen: the bottom-left margin wins.
    #expect(ThumbnailPlacement.origin(at: .zero, size: CGSize(width: 900, height: 900), visibleFrame: small) == CGPoint(x: 8, y: 8))
}

@Test func nonAreaCapturesGoBottomRight() {
    #expect(ThumbnailPlacement.corner(size: card, visibleFrame: screen) == CGPoint(x: 1920 - 202 - 16, y: 16))
}

// MARK: - Card geometry

@MainActor @Test func cardIsFixedWidthAndFitsTheImage() {
    let wide = ThumbnailView.cardSize(forImage: CGSize(width: 2800, height: 260))
    let tall = ThumbnailView.cardSize(forImage: CGSize(width: 700, height: 2600))
    #expect(wide.width == 202 && tall.width == 202)
    #expect(wide.height == 8 + 72 + 46 && tall.height == 8 + 160 + 46)
    // Tall: full well height, centred, narrower than the well (aspect-fit, not cropped).
    let well = ThumbnailView.wellRect(cardSize: tall)
    let fit = ThumbnailView.fittedRect(forImage: CGSize(width: 700, height: 2600), in: well)
    #expect(fit.height == well.height && fit.width < 50 && abs(fit.midX - well.midX) <= 1)
    // An image the well was sized for fills it exactly.
    let m = ThumbnailView.cardSize(forImage: CGSize(width: 1686, height: 970))
    let mw = ThumbnailView.wellRect(cardSize: m)
    #expect(ThumbnailView.fittedRect(forImage: CGSize(width: 1686, height: 970), in: mw) == mw)
}

@MainActor @Test func extremeAspectsShowTheWholeImageLetterboxed() {
    // 2800x260: shown whole, 186x17, centred in the 72 pt well.
    let wideCard = ThumbnailView.cardSize(forImage: CGSize(width: 2800, height: 260))
    let well = ThumbnailView.wellRect(cardSize: wideCard)
    let wide = ThumbnailView.fittedRect(forImage: CGSize(width: 2800, height: 260), in: well)
    #expect(wide.minX == well.minX && wide.width == well.width && (17...19).contains(wide.height))
    #expect(abs(wide.midY - well.midY) <= 1)
    // 3000x150: about 9 pt, still whole.
    let ultra = ThumbnailView.fittedRect(forImage: CGSize(width: 3000, height: 150), in: well)
    #expect(ultra.width == well.width && (9...11).contains(ultra.height))
    // 200x4000: 8 pt wide when fitted, the edge of readable: whole, centred across.
    let tallCard = ThumbnailView.cardSize(forImage: CGSize(width: 200, height: 4000))
    let tw = ThumbnailView.wellRect(cardSize: tallCard)
    let tall = ThumbnailView.fittedRect(forImage: CGSize(width: 200, height: 4000), in: tw)
    #expect(tall.minY == tw.minY && tall.maxY == tw.maxY && (8...10).contains(tall.width) && abs(tall.midX - tw.midX) <= 1)
}

@MainActor @Test func sliversTooThinToLetterboxKeepAReadableShortSide() {
    // 6000x100: 3 pt when fitted; shown 36 tall instead, from its left edge, cropped by the well.
    let well = ThumbnailView.wellRect(cardSize: ThumbnailView.cardSize(forImage: CGSize(width: 6000, height: 100)))
    let wide = ThumbnailView.fittedRect(forImage: CGSize(width: 6000, height: 100), in: well)
    #expect(wide.height == 36 && wide.minX == well.minX && wide.width > well.width && abs(wide.midY - well.midY) <= 1)
    #expect(abs(wide.width / wide.height - 6000 / 100) < 1)
    // 120x4000: under 5 pt wide; shown 36 wide from its top, centred across.
    let tw = ThumbnailView.wellRect(cardSize: ThumbnailView.cardSize(forImage: CGSize(width: 120, height: 4000)))
    let tall = ThumbnailView.fittedRect(forImage: CGSize(width: 120, height: 4000), in: tw)
    #expect(tall.width == 36 && tall.maxY == tw.maxY && tall.height > tw.height && abs(tall.midX - tw.midX) <= 1)
    // A well shorter than the minimum caps the short side at the well.
    let low = ThumbnailView.fittedRect(forImage: CGSize(width: 9000, height: 10), in: CGRect(x: 0, y: 0, width: 186, height: 20))
    #expect(low.height == 20 && low.minX == 0)
}

// MARK: - Input

@MainActor @Test func onlyReturnEnterAndEscAreTheCards() {
    #expect(ThumbnailView.action(forKey: 36) == .edit)
    #expect(ThumbnailView.action(forKey: 76) == .edit)
    #expect(ThumbnailView.action(forKey: 53) == .close)
    // Everything else (⌘C, ⌘V, letters, Tab) belongs to the app the user is in.
    for code: UInt16 in [8, 9, 0, 1, 48, 49, 51] { #expect(ThumbnailView.action(forKey: code) == nil) }
    #expect(ThumbnailPanel.keyCodes.allSatisfy { ThumbnailView.action(forKey: $0) != nil })
}

@MainActor private func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                       eventNumber: 0, clickCount: 1, pressure: 1)!
}

@MainActor private func makeView() -> (ThumbnailView, CGPoint) {
    let img = TestImages.solid(width: 400, height: 300, rgba: (9, 9, 9, 255))
    let size = ThumbnailView.cardSize(forImage: CGSize(width: 400, height: 300))
    let view = ThumbnailView(preview: img, imageSize: CGSize(width: 400, height: 300), size: size)
    let well = ThumbnailView.wellRect(cardSize: size)
    return (view, CGPoint(x: well.midX, y: well.midY))
}

@MainActor @Test func singleClickEdits() {
    let (view, p) = makeView()
    var got: [ThumbnailView.Action] = []
    view.onAction = { got.append($0) }
    view.mouseDown(with: mouse(.leftMouseDown, p))
    view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 3, y: p.y)))   // a wobble, not a drag
    view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: p.x + 3, y: p.y)))
    #expect(got == [.edit])
}

@MainActor @Test func dragPastThresholdDragsOutInsteadOfEditing() {
    let (view, p) = makeView()
    var got: [ThumbnailView.Action] = []
    var drags = 0
    view.onAction = { got.append($0) }
    view.onDragOut = { _ in drags += 1 }
    view.mouseDown(with: mouse(.leftMouseDown, p))
    view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 5, y: p.y)))
    view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: p.x + 5, y: p.y)))
    #expect(drags == 1 && got.isEmpty)
}

@MainActor @Test func clickOnTheButtonRowBackgroundDoesNothing() {
    let (view, _) = makeView()
    var got: [ThumbnailView.Action] = []
    view.onAction = { got.append($0) }
    view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 3, y: 3)))
    view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 3, y: 3)))
    #expect(got.isEmpty)
}

@MainActor @Test func longPressEditsWhileStillHeld() async {
    let (view, p) = makeView()
    var got: [ThumbnailView.Action] = []
    var drags = 0
    view.onAction = { got.append($0) }
    view.onDragOut = { _ in drags += 1 }
    view.mouseDown(with: mouse(.leftMouseDown, p))
    #expect(view.isPressed)   // the shade is on at once
    view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 3, y: p.y)))   // a wobble under 4 pt
    #expect(ThumbnailView.longPressDelay == .milliseconds(350))
    try? await Task.sleep(for: .milliseconds(700))
    #expect(got == [.edit] && !view.isPressed)
    // A drag or the release after that changes nothing.
    view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 30, y: p.y)))
    view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: p.x + 30, y: p.y)))
    #expect(got == [.edit] && drags == 0)
}

@MainActor @Test func dragBeforeTheLongPressDragsOutAndNeverEdits() async {
    let (view, p) = makeView()
    var got: [ThumbnailView.Action] = []
    var drags = 0
    view.onAction = { got.append($0) }
    view.onDragOut = { _ in drags += 1 }
    view.mouseDown(with: mouse(.leftMouseDown, p))
    try? await Task.sleep(for: .milliseconds(100))
    view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 12, y: p.y)))
    #expect(drags == 1 && !view.isPressed)
    try? await Task.sleep(for: .milliseconds(600))   // well past the long-press delay
    view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: p.x + 12, y: p.y)))
    #expect(got.isEmpty)
}

@MainActor @Test func buttonsDrawTheirOwnTooltips() {
    let (view, _) = makeView()
    // No AppKit tooltips (they never show while Snapline is inactive): the card draws its own.
    #expect(view.subviews.compactMap { $0 as? SLIconButton }.allSatisfy { $0.toolTip == nil })
    view.showTip(3)
    let tip = view.subviews.compactMap { $0 as? SLTip }.first { $0 !== view.keyHint }
    #expect(tip?.text == "Recognize Text/QR" && tip?.isShown == true)
    if let tip { #expect(view.bounds.contains(tip.frame)) }
    // The key hint starts hidden; the panel shows it while Return and Esc are the card's.
    #expect(!view.keyHint.isShown)
    view.showKeyHint(true, animated: false)
    #expect(view.keyHint.isShown && view.bounds.contains(view.keyHint.frame))
}

@MainActor @Test func dismissForgetsAPress() {
    let (view, p) = makeView()
    var got: [ThumbnailView.Action] = []
    view.onAction = { got.append($0) }
    view.mouseDown(with: mouse(.leftMouseDown, p))
    view.endPress()
    #expect(!view.isPressed)
    view.mouseUp(with: mouse(.leftMouseUp, p))
    #expect(got.isEmpty)
}

// MARK: - Panel: hot keys and the hint

@MainActor private final class FakeHotKeys {
    var held: Set<UInt32> = []
    var next: UInt32 = 0
    var grab: ThumbnailKeyGrab {
        ThumbnailKeyGrab(grab: { [unowned self] _, _ in next += 1; held.insert(next); return next },
                         release: { [unowned self] in held.remove($0) })
    }
}

// Synchronous on purpose: the card is global, and other tests show and dismiss it in between awaits.
// (The hint, a frame later, is checked by the flow self-test's `key-hint=true`.)
@MainActor @Test func showHoldsTheKeysAtOnceAndDismissReleasesThem() {
    let keys = FakeHotKeys()
    ThumbnailPanel.keyGrab = keys.grab
    defer { ThumbnailPanel.keyGrab = nil }
    ThumbnailPanel.show(image: TestImages.solid(width: 40, height: 30, rgba: (1, 2, 3, 255)), scale: 1, anchor: CGPoint(x: 400, y: 400),
                        hide: .manual, fileName: { "x" }, actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
    #expect(keys.held.count == ThumbnailPanel.keyCodes.count)
    ThumbnailPanel.dismiss()
    #expect(keys.held.isEmpty)
}
