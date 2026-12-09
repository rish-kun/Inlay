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

@Test func nonAreaCapturesGoBottomRightWithEvenInsets() {
    let p = ThumbnailPlacement.corner(size: card, visibleFrame: screen)
    #expect(p == CGPoint(x: 1920 - 202 - 24, y: 24))
    #expect(screen.maxX - (p.x + card.width) == p.y - screen.minY)
}

// MARK: - Card geometry

@MainActor @Test func cardIsFixedWidthAndFitsTheImage() {
    let wide = ThumbnailView.cardSize(forImage: CGSize(width: 2800, height: 260))
    let tall = ThumbnailView.cardSize(forImage: CGSize(width: 700, height: 2600))
    #expect(wide.width == 202 && tall.width == 202)
    #expect(wide.height == 8 + 72 + 54 && tall.height == 8 + 160 + 54)
    // Tall but not extreme (a phone screenshot, 1170x2532 at 3x): whole, full well height, centred.
    let well = ThumbnailView.wellRect(cardSize: tall)
    let phone = ThumbnailView.fittedRect(forImage: CGSize(width: 1170, height: 2532), in: well, scale: 3)
    #expect(phone.height == well.height && (73...75).contains(phone.width) && abs(phone.midX - well.midX) <= 1)
    // An image the well was sized for fills it exactly.
    let m = ThumbnailView.cardSize(forImage: CGSize(width: 1686, height: 970))
    let mw = ThumbnailView.wellRect(cardSize: m)
    #expect(ThumbnailView.fittedRect(forImage: CGSize(width: 1686, height: 970), in: mw, scale: 2) == mw)
}

@MainActor @Test func veryTallCapturesShowTheirTopReadably() {
    // 700x2600 at 2x: fitted whole it would be 43 pt wide. It fills the well's width from its top
    // instead, and the well crops the rest.
    let tw = ThumbnailView.wellRect(cardSize: ThumbnailView.cardSize(forImage: CGSize(width: 700, height: 2600)))
    let tall = ThumbnailView.fittedRect(forImage: CGSize(width: 700, height: 2600), in: tw, scale: 2)
    #expect(tall.minX == tw.minX && tall.width == tw.width && tall.maxY == tw.maxY && tall.height > tw.height * 3)
    #expect(abs(tall.height / tall.width - 2600.0 / 700) < 0.02)
    // 200x4000 at 2x: no wider than its own 100 pt, centred across, from its top.
    let uw = ThumbnailView.wellRect(cardSize: ThumbnailView.cardSize(forImage: CGSize(width: 200, height: 4000)))
    let ultra = ThumbnailView.fittedRect(forImage: CGSize(width: 200, height: 4000), in: uw, scale: 2)
    #expect(ultra.width == 100 && ultra.maxY == uw.maxY && abs(ultra.midX - uw.midX) <= 1)
    // 120x4000: 60 pt of its own; 40x4000: 20 pt, raised to the 36 pt floor.
    #expect(ThumbnailView.fittedRect(forImage: CGSize(width: 120, height: 4000), in: uw, scale: 2).width == 60)
    #expect(ThumbnailView.fittedRect(forImage: CGSize(width: 40, height: 4000), in: uw, scale: 2).width == 36)
}

@MainActor @Test func veryWideCapturesShowTheirLeftReadably() {
    // 2800x260 at 2x: fitted whole it would be a 17 pt strip. It fills the well's height from its
    // left edge instead.
    let well = ThumbnailView.wellRect(cardSize: ThumbnailView.cardSize(forImage: CGSize(width: 2800, height: 260)))
    let wide = ThumbnailView.fittedRect(forImage: CGSize(width: 2800, height: 260), in: well, scale: 2)
    #expect(wide.minX == well.minX && wide.height == well.height && wide.minY == well.minY && wide.width > well.width * 3)
    // 6000x100: its own 50 pt, centred down the well; 20000x60: the 36 pt floor.
    let sliver = ThumbnailView.fittedRect(forImage: CGSize(width: 6000, height: 100), in: well, scale: 2)
    #expect(sliver.height == 50 && sliver.minX == well.minX && abs(sliver.midY - well.midY) <= 1)
    #expect(ThumbnailView.fittedRect(forImage: CGSize(width: 20000, height: 60), in: well, scale: 2).height == 36)
    // Wide but not extreme (1920x400, 39 pt fitted): whole, letterboxed.
    let banner = ThumbnailView.fittedRect(forImage: CGSize(width: 1920, height: 400), in: well, scale: 2)
    #expect(banner.width == well.width && (38...40).contains(banner.height) && abs(banner.midY - well.midY) <= 1)
    // A well shorter than the floor caps the short side at the well.
    let low = ThumbnailView.fittedRect(forImage: CGSize(width: 9000, height: 10), in: CGRect(x: 0, y: 0, width: 186, height: 20), scale: 2)
    #expect(low.height == 20 && low.minX == 0)
}

@MainActor @Test func smallTallCapturesAreNeverShrunkToBeCropped() {
    // 100x300 at 2x is 50x150 pt: it fits the 160 pt well whole, so it isn't cropped (or shrunk).
    let well = ThumbnailView.wellRect(cardSize: ThumbnailView.cardSize(forImage: CGSize(width: 100, height: 300)))
    let r = ThumbnailView.fittedRect(forImage: CGSize(width: 100, height: 300), in: well, scale: 2)
    #expect(well.contains(r) && r.height == well.height)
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


/// A clock the test moves by hand: delayed actions run inside `advance`, never on real time.
@MainActor final class ManualClock: ThumbnailClock {
    private var time = ContinuousClock.now
    private var pending: [(due: ContinuousClock.Instant, timer: ThumbnailTimer, action: @MainActor () -> Void)] = []
    override var now: ContinuousClock.Instant { time }

    override func after(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> ThumbnailTimer {
        let timer = ThumbnailTimer()
        pending.append((time + delay, timer, action))
        return timer
    }

    /// Moves time on, running what falls due in order.
    func advance(_ d: Duration) {
        let target = time + d
        while let next = pending.enumerated().filter({ $0.element.due <= target }).min(by: { $0.element.due < $1.element.due }) {
            pending.remove(at: next.offset)
            time = next.element.due
            if !next.element.timer.isCancelled { next.element.action() }
        }
        time = target
    }
}

@MainActor private func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                       eventNumber: 0, clickCount: 1, pressure: 1)!
}

/// A real enter or exit event for `area`, as AppKit sends it (the event carries the area).
@MainActor private func crossing(_ type: NSEvent.EventType, _ area: NSTrackingArea) -> NSEvent {
    NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                           trackingNumber: Int(bitPattern: Unmanaged.passUnretained(area).toOpaque()), userData: nil)!
}

@MainActor private func makeView(clock: ThumbnailClock = .system) -> (ThumbnailView, CGPoint) {
    let size = ThumbnailView.cardSize(forImage: CGSize(width: 400, height: 300))
    let part = ThumbnailView.visiblePart(ofImage: CGSize(width: 400, height: 300), inWell: ThumbnailView.wellRect(cardSize: size).size, scale: 2)
    let view = ThumbnailView(imageFrame: part.frame, size: size, clock: clock)
    view.preview = TestImages.solid(width: 400, height: 300, rgba: (9, 9, 9, 255))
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

@MainActor @Test func longPressEditsWhileStillHeld() {
    let clock = ManualClock()
    let (view, p) = makeView(clock: clock)
    var got: [ThumbnailView.Action] = []
    var drags = 0
    view.onAction = { got.append($0) }
    view.onDragOut = { _ in drags += 1 }
    view.mouseDown(with: mouse(.leftMouseDown, p))
    #expect(view.isPressed)   // the shade is on at once
    view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 3, y: p.y)))   // a wobble under 4 pt
    #expect(ThumbnailView.longPressDelay == .milliseconds(350))
    clock.advance(.milliseconds(349))
    #expect(got.isEmpty && view.isPressed)
    clock.advance(.milliseconds(1))
    #expect(got == [.edit] && !view.isPressed)
    // A drag or the release after that changes nothing.
    view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 30, y: p.y)))
    view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: p.x + 30, y: p.y)))
    #expect(got == [.edit] && drags == 0)
}

@MainActor @Test func dragBeforeTheLongPressDragsOutAndNeverEdits() {
    let clock = ManualClock()
    let (view, p) = makeView(clock: clock)
    var got: [ThumbnailView.Action] = []
    var drags = 0
    view.onAction = { got.append($0) }
    view.onDragOut = { _ in drags += 1 }
    view.mouseDown(with: mouse(.leftMouseDown, p))
    clock.advance(.milliseconds(100))
    view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: p.x + 12, y: p.y)))
    #expect(drags == 1 && !view.isPressed)
    clock.advance(.milliseconds(600))   // well past the long-press delay
    view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: p.x + 12, y: p.y)))
    #expect(got.isEmpty)
}

@MainActor @Test func buttonsSpreadEvenlyAcrossTheCardAsInShottr() {
    let (view, _) = makeView()
    let buttons = view.subviews.compactMap { $0 as? SLIconButton }.filter { $0 !== view.closeBadge }.map(\.frame)
    #expect(buttons.count == 5)
    // A 32 pt pitch, centred: Edit and Pin the same distance from the card's edges.
    #expect(zip(buttons, buttons.dropFirst()).allSatisfy { $1.midX - $0.midX == ThumbnailView.buttonPitch })
    #expect(buttons[0].minX == view.bounds.maxX - buttons[4].maxX && buttons[2].midX == view.bounds.midX)
    #expect(buttons.allSatisfy { $0.minY == ThumbnailView.buttonY && $0.height == ThumbnailView.buttonSide })
    // With no hint showing (most of the card's life), the icons sit midway between the image and
    // the card's bottom edge, as in Shottr.
    let well = ThumbnailView.wellRect(cardSize: view.bounds.size)
    let iconBottom = buttons[0].midY - ThumbnailView.buttonIconSide / 2, iconTop = buttons[0].midY + ThumbnailView.buttonIconSide / 2
    #expect(well.minY - iconTop == iconBottom - view.bounds.minY && iconBottom == 18)
}

@MainActor @Test func keycapsSitInAStripUnderTheImageAndNeverMoveTheRow() {
    let (view, _) = makeView()
    let well = ThumbnailView.wellRect(cardSize: view.bounds.size)
    let buttonViews = view.subviews.compactMap { $0 as? SLIconButton }.filter { $0 !== view.closeBadge }
    let rowBefore = buttonViews.map(\.frame)
    // They start hidden; the panel shows them while Return and Esc are the card's.
    #expect(!view.isKeyHintShown)
    view.showKeyHint(true, animated: false)
    #expect(view.isKeyHintShown)
    let buttons = buttonViews.map(\.frame)
    for cap in [view.returnCap, view.escCap] {
        // On the card's chrome between the image and the buttons, clear of both.
        #expect(view.bounds.contains(cap.frame) && cap.frame.maxY == well.minY - ThumbnailView.hintGap)
        #expect(buttons.allSatisfy { !$0.intersects(cap.frame) && $0.maxY <= cap.frame.minY })
    }
    // "↩ Edit" from the well's left edge; "Close esc" out to its right edge, the esc cap outermost,
    // past Pin's icon, and labelled, so it can't pass for Pin's key.
    #expect(view.returnCap.frame.minX == well.minX && view.escCap.frame.maxX == well.maxX)
    #expect(view.returnCap.caption == "Edit" && view.escCap.caption == "Close")
    let escKey = view.escCap.capFrame.offsetBy(dx: view.escCap.frame.minX, dy: view.escCap.frame.minY)
    #expect(escKey.maxX == well.maxX && escKey.minX >= buttons[4].midX + ThumbnailView.buttonIconSide / 2)
    #expect(view.returnCap.capFrame.minX == 0 && view.returnCap.frame.maxX < view.escCap.frame.minX)
    // Showing and hiding the hint leaves the row where it was.
    view.showKeyHint(false, animated: false)
    #expect(buttonViews.map(\.frame) == rowBefore && buttons == rowBefore)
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

// MARK: - Previews

@MainActor @Test func croppedPreviewsKeepOnlyWhatTheWellShows() {
    let wellSize = ThumbnailView.wellRect(cardSize: ThumbnailView.cardSize(forImage: CGSize(width: 20000, height: 60))).size
    // 20000x60: shown 36 pt tall from its left edge; only the well's 186 pt of it is kept; cut on the right.
    let wide = ThumbnailView.visiblePart(ofImage: CGSize(width: 20000, height: 60), inWell: wellSize, scale: 2)
    #expect(CGRect(origin: .zero, size: wellSize).contains(wide.frame) && wide.frame.width == wellSize.width && wide.frame.height == 36)
    #expect(wide.pixels.minX == 0 && wide.pixels.minY == 0 && wide.pixels.height == 60 && (309...311).contains(wide.pixels.width))
    #expect(wide.cropped == .right)
    // 700x2600: the well's width from its top; the top of the image (pixel row 0) is what's kept; cut at the bottom.
    let tallWell = ThumbnailView.wellRect(cardSize: ThumbnailView.cardSize(forImage: CGSize(width: 700, height: 2600))).size
    let tall = ThumbnailView.visiblePart(ofImage: CGSize(width: 700, height: 2600), inWell: tallWell, scale: 2)
    #expect(tall.frame == CGRect(origin: .zero, size: tallWell))
    #expect(tall.pixels.minY == 0 && tall.pixels.width == 700 && abs(tall.pixels.height - 700 * tallWell.height / tallWell.width) <= 1)
    #expect(tall.cropped == .bottom)
    // Anything shown whole keeps the whole image, uncut.
    let whole = ThumbnailView.visiblePart(ofImage: CGSize(width: 1686, height: 970), inWell: CGSize(width: 186, height: 107), scale: 2)
    #expect(whole.pixels == CGRect(x: 0, y: 0, width: 1686, height: 970) && whole.cropped == nil)
}

@MainActor @Test func aSliverCardBuildsASmallPreview() {
    ThumbnailPanel.show(image: TestImages.solid(width: 20000, height: 60, rgba: (1, 2, 3, 255)), scale: 2, anchor: CGPoint(x: 400, y: 400),
                        hide: .manual, fileName: { "x" }, actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
    defer { ThumbnailPanel.dismiss() }
    let view = ThumbnailPanel.currentView!
    let well = ThumbnailView.wellRect(cardSize: view.bounds.size)
    // At most 2x the well's points, where the strip once gave a preview of about 24000x72.
    let px = view.previewPixels
    #expect(px.width <= well.width * 2 && px.height <= well.height * 2 && px.width > 0)
    #expect(well.contains(view.imageFrame))
}

// MARK: - Tooltips

@MainActor @Test func tooltipsGoBelowTheCardOrAboveItNeverBesideItOrOverTheImage() {
    let vf = CGRect(x: 0, y: 0, width: 1920, height: 1050)
    let tip = CGSize(width: 60, height: 18)
    let card = CGRect(x: 800, y: 500, width: 202, height: 226)
    let button = CGRect(x: 830, y: 509, width: 28, height: 28)
    // Centred under the button, 4 pt below the card.
    #expect(ThumbnailView.tipOrigin(size: tip, button: button, card: card, visibleFrame: vf) == CGPoint(x: 814, y: 478))
    // Under the first button at the screen's left edge: pulled in.
    let left = ThumbnailView.tipOrigin(size: tip, button: CGRect(x: 2, y: 509, width: 28, height: 28),
                                       card: card.offsetBy(dx: -798, dy: 0), visibleFrame: vf)
    #expect(left.x == 4)
    // The card in the bottom-right corner (where `ThumbnailPlacement.corner` puts it) leaves room
    // for the real tooltip's height under itself: the tooltip goes below, centred on the button,
    // on screen, 4 pt from the card as everywhere else.
    let tall = CGSize(width: 60, height: SLTip.height)
    for screen in [vf, CGRect(x: -1440, y: 90, width: 1440, height: 875)] {
        let corner = CGRect(origin: ThumbnailPlacement.corner(size: card.size, visibleFrame: screen), size: card.size)
        let pin = CGRect(x: corner.minX + 152, y: corner.minY + 14, width: 26, height: 26)
        let o = ThumbnailView.tipOrigin(size: tall, button: pin, card: corner, visibleFrame: screen)
        #expect(o == CGPoint(x: pin.midX - 30, y: corner.minY - 4 - SLTip.height), "\(screen)")
        #expect(screen.contains(CGRect(origin: o, size: tall)), "\(screen)")
    }
    // A card on the screen's bottom edge (a selection that ended there): no room below, so just
    // above the card, still centred on the button; never beside the card.
    let low = CGRect(x: 1700, y: 8, width: 202, height: 226)
    let pin = CGRect(x: low.minX + 152, y: low.minY + 14, width: 26, height: 26)
    let o = ThumbnailView.tipOrigin(size: tip, button: pin, card: low, visibleFrame: vf)
    #expect(o == CGPoint(x: pin.midX - 30, y: low.maxY + 4))
    #expect(CGRect(origin: o, size: tip).minX >= low.minX && CGRect(origin: o, size: tip).maxX <= low.maxX)
    // The same on the bottom-left, with the tooltip kept on screen.
    let lowLeft = CGRect(x: 0, y: 16, width: 202, height: 226)
    #expect(ThumbnailView.tipOrigin(size: tip, button: CGRect(x: 0, y: 30, width: 26, height: 26), card: lowLeft, visibleFrame: vf)
            == CGPoint(x: 4, y: 246))
}

/// Shows a card on a manual clock, for the panel tests below.
@MainActor private func showCard(_ clock: ManualClock, keys: FakeHotKeys? = nil, hide: ThumbnailHide = .manual) -> ThumbnailPanel {
    ThumbnailPanel.clock = clock
    ThumbnailPanel.keyGrab = keys?.grab
    ThumbnailPanel.accessibilityTrusted = { false }
    ThumbnailPanel.show(image: TestImages.solid(width: 400, height: 300, rgba: (1, 2, 3, 255)), scale: 1, anchor: CGPoint(x: 600, y: 600),
                        hide: hide, fileName: { "x" }, actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
    return ThumbnailPanel.currentPanel!
}

@MainActor private func resetCard() {
    ThumbnailPanel.dismiss()
    ThumbnailPanel.clock = .system
    ThumbnailPanel.keyGrab = nil
    ThumbnailPanel.accessibilityTrusted = { AXIsProcessTrusted() }
}

@MainActor @Test func tooltipsHandOffAlongTheRowAndHideOnPress() {
    let clock = ManualClock()
    _ = showCard(clock)
    defer { resetCard() }
    let view = ThumbnailPanel.currentView!
    let areas = (0..<5).map { i in view.trackingAreas.first { $0.userInfo?["tip"] as? Int == i }! }
    view.mouseEntered(with: crossing(.mouseEntered, areas[0]))
    clock.advance(.milliseconds(599))
    #expect(view.tipIndex == nil)
    clock.advance(.milliseconds(1))
    #expect(view.tipIndex == 0)
    // Outside the card, under it, and clear of the image.
    let tipFrame = view.tipWindow!.frame
    let card = view.window!.convertToScreen(view.convert(view.bounds, to: nil))   // the card, not its window's shadow margin
    #expect(tipFrame.maxY <= card.minY && (view.tipWindow!.contentView as? SLTip)?.text == "Edit")
    // Along the row: the exit comes first, then the next enter; the next tooltip shows at once.
    view.mouseExited(with: crossing(.mouseExited, areas[0]))
    #expect(view.tipIndex == nil)
    clock.advance(.milliseconds(40))
    view.mouseEntered(with: crossing(.mouseEntered, areas[1]))
    #expect(view.tipIndex == 1 && (view.tipWindow!.contentView as? SLTip)?.text == "Copy")
    // Past the warm-up, the pause applies again.
    view.mouseExited(with: crossing(.mouseExited, areas[1]))
    clock.advance(.milliseconds(301))
    view.mouseEntered(with: crossing(.mouseEntered, areas[2]))
    #expect(view.tipIndex == nil)
    clock.advance(.milliseconds(600))
    #expect(view.tipIndex == 2)
    // Pressing the button hides its tooltip, and it stays hidden while the pointer rests there.
    let save = view.subviews.compactMap { $0 as? SLIconButton }.first { $0.accessibilityLabel() == "Save" }!
    save.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: save.frame.midX, y: save.frame.midY)))
    #expect(view.tipIndex == nil && view.tipWindow == nil)
    clock.advance(.seconds(2))
    #expect(view.tipIndex == nil)
    // No warm-up after a press: the next button waits for the pause.
    view.mouseExited(with: crossing(.mouseExited, areas[2]))
    view.mouseEntered(with: crossing(.mouseEntered, areas[3]))
    #expect(view.tipIndex == nil)
    // AppKit tooltips stay off (they never show while Snapline is inactive).
    #expect(view.subviews.compactMap { $0 as? SLIconButton }.allSatisfy { $0.toolTip == nil })
}

// MARK: - Panel: hot keys, the hint and the claim's lifecycle, through the installed hooks

@MainActor final class FakeHotKeys {
    var held: Set<UInt32> = []
    var next: UInt32 = 0
    var grab: ThumbnailKeyGrab {
        ThumbnailKeyGrab(grab: { [unowned self] _, _ in next += 1; held.insert(next); return next },
                         release: { [unowned self] in held.remove($0) })
    }
}

private let claimWatches: Set<ThumbnailKeyClaim.Watch> = [.outsideClicks, .ownClicks, .appSwitch, .ownTyping]

// Synchronous on purpose: the card is global, and other tests show and dismiss it in between awaits.
@MainActor @Test func showHoldsTheKeysAtOnceAndDismissReleasesThem() {
    let keys = FakeHotKeys()
    let card = showCard(ManualClock(), keys: keys)
    defer { resetCard() }
    #expect(keys.held.count == ThumbnailPanel.keyCodes.count)
    // Monitors and the hint wait for the first frame's commit.
    #expect(card.installedWatches.isEmpty && !ThumbnailPanel.currentView!.isKeyHintShown)
    card.firstFrameDone()
    #expect(card.installedWatches == claimWatches && ThumbnailPanel.currentView!.isKeyHintShown)
    ThumbnailPanel.dismiss()
    #expect(keys.held.isEmpty && card.installedWatches.isEmpty)
}

@MainActor @Test func aReplacedCompletionBlockStillInstallsTheMonitorsOnce() {
    // Stands in for the run-loop observer that runs just after the turn's commit.
    let original = ThumbnailPanel.afterCommit
    var afterCommit: [@MainActor () -> Void] = []
    ThumbnailPanel.afterCommit = { afterCommit.append($0) }
    let keys = FakeHotKeys(), clock = ManualClock()
    let card = showCard(clock, keys: keys)
    defer { resetCard(); ThumbnailPanel.afterCommit = original }
    // Code later in the same turn sets its own completion block, replacing the card's.
    CATransaction.setCompletionBlock {}
    #expect(afterCommit.count == 1 && card.installedWatches.isEmpty && !ThumbnailPanel.currentView!.isKeyHintShown)
    // The turn's commit: the backstop installs them all the same.
    afterCommit.forEach { $0() }
    #expect(card.installedWatches == claimWatches && ThumbnailPanel.currentView!.isKeyHintShown)
    // Only once: after the claim is over, a late call (the completion block, or the backstop) puts nothing back.
    clock.advance(ThumbnailKeyClaim.shortClaim)
    #expect(card.installedWatches.isEmpty && !card.holdsKeys)
    card.firstFrameDone()
    afterCommit.forEach { $0() }
    #expect(card.installedWatches.isEmpty && !card.holdsKeys && !ThumbnailPanel.currentView!.isKeyHintShown)
}

@MainActor @Test func theShortClaimTimesOutAndLeavesNothingRunning() {
    let keys = FakeHotKeys(), clock = ManualClock()
    let card = showCard(clock, keys: keys)
    defer { resetCard() }
    card.firstFrameDone()
    clock.advance(.milliseconds(1199))
    #expect(card.holdsKeys)
    clock.advance(.milliseconds(1))
    #expect(!card.holdsKeys && keys.held.isEmpty && card.installedWatches.isEmpty && ThumbnailPanel.isShowing)
}

@MainActor @Test func anAppSwitchEndsTheClaim() async {
    let keys = FakeHotKeys()
    let card = showCard(ManualClock(), keys: keys)
    defer { resetCard() }
    card.firstFrameDone()
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared)
    for _ in 0..<20 where card.holdsKeys { await Task.yield() }
    #expect(!card.holdsKeys && keys.held.isEmpty && card.installedWatches.isEmpty)
}

@MainActor @Test func typingInSnaplinesOwnWindowsEndsTheCardsClaim() {
    let keys = FakeHotKeys()
    let card = showCard(ManualClock(), keys: keys)
    defer { resetCard() }
    card.firstFrameDone()
    // A key typed into the card itself is no reason to let go.
    let window = ThumbnailPanel.currentView!.window!
    func key(_ window: Int) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window, context: nil,
                         characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
    }
    NSApp.sendEvent(key(window.windowNumber))
    #expect(card.holdsKeys)
    // Through the installed local monitor, as for a key typed into the editor or Settings.
    NSApp.sendEvent(key(0))
    #expect(!card.holdsKeys && keys.held.isEmpty && card.installedWatches.isEmpty)
}

@MainActor @Test func hoveringTheCardTakesTheKeysBackAndLeavingLetsThemGo() {
    let keys = FakeHotKeys(), clock = ManualClock()
    let card = showCard(clock, keys: keys)
    defer { resetCard() }
    card.firstFrameDone()
    clock.advance(.milliseconds(1200))
    #expect(!card.holdsKeys)
    let view = ThumbnailPanel.currentView!
    let hover = view.trackingAreas.first { $0.userInfo == nil }!
    view.mouseEntered(with: crossing(.mouseEntered, hover))
    #expect(card.holdsKeys && keys.held.count == 3 && card.installedWatches.isEmpty)
    view.mouseExited(with: crossing(.mouseExited, hover))
    #expect(!card.holdsKeys && keys.held.isEmpty)
}

@MainActor @Test func anOwnWindowClickHidesAnAutoHideCard() {
    let keys = FakeHotKeys()
    let card = showCard(ManualClock(), keys: keys, hide: .auto)
    defer { resetCard() }
    card.firstFrameDone()
    NSApp.sendEvent(mouse(.leftMouseDown, CGPoint(x: 5, y: 5)))
    #expect(!ThumbnailPanel.isShowing && card.installedWatches.isEmpty && keys.held.isEmpty)
}
