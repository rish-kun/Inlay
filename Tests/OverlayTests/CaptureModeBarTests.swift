import AppKit
import Testing
@testable import Overlay

@Test func modeBarKeysPickModesByPosition() {
    // 1–6 on the number row (by key position, so AZERTY's unshifted row works too) and the keypad.
    #expect(ModeBarKeys.item(keyCode: 18, letter: "&") == .mode(.area))
    #expect(ModeBarKeys.item(keyCode: 19, letter: "2") == .mode(.window))
    #expect(ModeBarKeys.item(keyCode: 20, letter: nil) == .mode(.fullscreen))
    #expect(ModeBarKeys.item(keyCode: 21, letter: nil) == .mode(.scrolling))
    #expect(ModeBarKeys.item(keyCode: 23, letter: nil) == .mode(.text))
    #expect(ModeBarKeys.item(keyCode: 87, letter: nil) == .mode(.text))   // keypad 5
    #expect(ModeBarKeys.item(keyCode: 22, letter: "6") == .mode(.record))
    #expect(ModeBarKeys.item(keyCode: 88, letter: nil) == .mode(.record))   // keypad 6
    // T and R go by the letter typed; the overlay's own letters are left alone.
    #expect(ModeBarKeys.item(keyCode: 17, letter: "t") == .timer)
    #expect(ModeBarKeys.item(keyCode: 15, letter: "r") == .recall)
    for (code, letter) in [(13, "w"), (0, "a"), (1, "s"), (2, "d"), (37, "l"), (6, "z")] as [(UInt16, Character)] {
        #expect(ModeBarKeys.item(keyCode: code, letter: letter) == nil)
    }
}

@Test func modeBarTimerCyclesAndRecallReturnsToArea() {
    var s = ModeBarState(mode: .window, timer: .off, canRecall: true)
    var seen: [CaptureTimer] = []
    for _ in 0..<4 { s = ModeBarKeys.apply(.timer, to: s); seen.append(s.timer) }
    #expect(seen == [.three, .five, .ten, .off])
    // Previous selects an area, so a window or fullscreen bar goes back to Area; Scrolling and Text keep theirs.
    #expect(ModeBarKeys.apply(.recall, to: s).mode == .area)
    #expect(ModeBarKeys.apply(.recall, to: ModeBarState(mode: .text, canRecall: true)).mode == .text)
    #expect(ModeBarKeys.apply(.recall, to: ModeBarState(mode: .window, canRecall: false)).mode == .window)
}

@Test func modeBarLayoutShowsPreviousOnlyWhenThereIsOne() {
    let width: (String) -> CGFloat = { CGFloat($0.count) * 7 }
    let without = ModeBarLayout(state: ModeBarState(canRecall: false), labelWidth: width)
    let with = ModeBarLayout(state: ModeBarState(canRecall: true), labelWidth: width)
    #expect(without.frame(of: .recall) == nil && with.frame(of: .recall) != nil)
    #expect(with.items.count == CaptureMode.allCases.count + 2)
    // Buttons run left to right without overlapping, inside the bar.
    let frames = with.items.map(\.frame)
    #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX <= $1.minX })
    #expect(frames.allSatisfy { CGRect(origin: .zero, size: with.size).contains($0) })
    #expect(with.item(at: CGPoint(x: frames[1].midX, y: frames[1].midY)) == .mode(.window))
    // Centred on its display, above the bottom edge, on whole points.
    let f = ModeBarLayout.frame(size: CGSize(width: 401, height: 46), in: CGRect(x: 0, y: 0, width: 1512, height: 982), bottom: 28)
    #expect(f.minY == 28 && f.minX == f.minX.rounded() && abs(f.midX - 756) <= 0.5)
}

@Test func crosshairLinesSitOnTheDevicePixelUnderThePointer() {
    let b = CGRect(x: 0, y: 0, width: 200, height: 100)
    let c = OverlayGeometry.crosshairLines(at: CGPoint(x: 50.7, y: 20.2), bounds: b, scale: 2)
    #expect(c.vertical == CGRect(x: 50.5, y: 0, width: 0.5, height: 100))
    #expect(c.horizontal == CGRect(x: 0, y: 20, width: 200, height: 0.5))
}

@Test @MainActor func modeBarButtonsAreVoiceOverElementsWhereTheyAreDrawn() throws {
    _ = NSApplication.shared
    let panel = OverlayPanel(frame: CGRect(x: 100, y: 200, width: 1200, height: 800))
    let view = panel.overlayView
    view.frame = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let bar = ModeBarLayer()
    // Normal use: nobody has asked, and no bar is reported.
    #expect(view.accessibilityChildren()?.contains { $0 is ModeBarElement } != true)
    let state = ModeBarState(mode: .window, timer: .five, canRecall: true)
    bar.show(ModeBarRenderer.Look(state: state, hovered: nil, pressed: nil, dark: false, scale: 2),
             bounds: CGRect(x: 0, y: 0, width: 1200, height: 800), bottom: 28, motion: false)
    view.modeBarItems = { bar.accessibilityItems }
    var pressed: [ModeBarItem] = []
    view.onModeBarPress = { pressed.append($0) }

    let elements = (view.accessibilityChildren() ?? []).compactMap { $0 as? ModeBarElement }
    #expect(elements.map { $0.accessibilityLabel() ?? "" }
            == ["Area, 1", "Window, 2", "Fullscreen, 3", "Scrolling, 4", "Text, 5", "Record, 6", "Timer: 5 seconds, T", "Previous area, R"])
    #expect(elements.map { $0.accessibilityRole() } == Array(repeating: .radioButton, count: 6) + [.button, .button])
    #expect(elements.map { $0.isAccessibilitySelected() } == [false, true, false, false, false, false, false, false])
    #expect(elements[6].accessibilityValue() as? String == "5 seconds")
    // On screen where they're drawn: the panel's origin, the bar's place on it, the button's in the bar.
    let layout = ModeBarRenderer.layout(state), barOrigin = bar.surface.frame.origin
    for (e, (_, frame)) in zip(elements, layout.items) {
        #expect(e.accessibilityFrame() == frame.offsetBy(dx: 100 + barOrigin.x, dy: 200 + barOrigin.y))
    }
    let mid = elements[2].accessibilityFrame()
    #expect(view.accessibilityHitTest(CGPoint(x: mid.midX, y: mid.midY)) as? ModeBarElement === elements[2])
    #expect(elements[2].accessibilityPerformPress() && pressed == [.mode(.fullscreen)])
    // The same elements on the next query; none once the bar is down.
    #expect((view.accessibilityChildren() ?? []).compactMap { $0 as? ModeBarElement }.first === elements[0])
    bar.hide()
    #expect(view.accessibilityChildren()?.contains { $0 is ModeBarElement } != true)
}
