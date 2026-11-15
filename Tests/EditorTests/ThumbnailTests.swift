import AppKit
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

// MARK: - Input

@MainActor @Test func keysMapToActions() {
    #expect(ThumbnailView.action(forKey: 36, characters: "\r", command: false) == .edit)
    #expect(ThumbnailView.action(forKey: 76, characters: "\u{3}", command: false) == .edit)
    #expect(ThumbnailView.action(forKey: 53, characters: "\u{1b}", command: false) == .close)
    #expect(ThumbnailView.action(forKey: 8, characters: "c", command: true) == .copy)
    #expect(ThumbnailView.action(forKey: 1, characters: "s", command: true) == .save)
    #expect(ThumbnailView.action(forKey: 8, characters: "c", command: false) == nil)
    #expect(ThumbnailView.action(forKey: 36, characters: "\r", command: true) == nil)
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

@MainActor @Test func longPressEditsOnceWithoutWaitingForMouseUp() async {
    let (view, p) = makeView()
    var got: [ThumbnailView.Action] = []
    view.onAction = { got.append($0) }
    let start = ContinuousClock.now
    view.mouseDown(with: mouse(.leftMouseDown, p))
    #expect(got.isEmpty)
    while got.isEmpty, ContinuousClock.now - start < .seconds(5) { try? await Task.sleep(for: .milliseconds(20)) }
    #expect(got == [.edit] && ContinuousClock.now - start >= .milliseconds(350))
    view.mouseUp(with: mouse(.leftMouseUp, p))
    #expect(got == [.edit])
}

@MainActor @Test func dismissStopsAPendingLongPress() async {
    let (view, p) = makeView()
    var got: [ThumbnailView.Action] = []
    view.onAction = { got.append($0) }
    view.mouseDown(with: mouse(.leftMouseDown, p))
    view.endPress()
    try? await Task.sleep(for: .milliseconds(450))
    #expect(got.isEmpty)
}
