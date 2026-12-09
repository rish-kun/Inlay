import CoreGraphics
import Testing
@testable import Overlay

@Test func modeBarKeysPickModesByPosition() {
    // 1–5 on the number row (by key position, so AZERTY's unshifted row works too) and the keypad.
    #expect(ModeBarKeys.item(keyCode: 18, letter: "&") == .mode(.area))
    #expect(ModeBarKeys.item(keyCode: 19, letter: "2") == .mode(.window))
    #expect(ModeBarKeys.item(keyCode: 20, letter: nil) == .mode(.fullscreen))
    #expect(ModeBarKeys.item(keyCode: 21, letter: nil) == .mode(.scrolling))
    #expect(ModeBarKeys.item(keyCode: 23, letter: nil) == .mode(.text))
    #expect(ModeBarKeys.item(keyCode: 87, letter: nil) == .mode(.text))   // keypad 5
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
