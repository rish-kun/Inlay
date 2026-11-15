import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

@Test func measuresPanelWidthAndHeight() {
    let img = TestImages.panels()
    let a = TestImages.panelA
    #expect(RulerScanner.measure(img, at: CGPoint(x: 100, y: 70), axis: .horizontal) == Int(a.minX)...Int(a.maxX) - 1)
    #expect(RulerScanner.measure(img, at: CGPoint(x: 100, y: 70), axis: .vertical) == Int(a.minY)...Int(a.maxY) - 1)
    // From the page between the panels, horizontally: from panel A's right edge to panel B's left.
    #expect(RulerScanner.measure(img, at: CGPoint(x: 180, y: 70), axis: .horizontal) == Int(a.maxX)...Int(TestImages.panelB.minX) - 1)
}

@Test func stopsAtImageEdge() {
    let img = TestImages.solid(width: 120, height: 50, rgba: (10, 200, 10, 255))
    #expect(RulerScanner.measure(img, at: CGPoint(x: 30, y: 10), axis: .horizontal) == 0...119)
    #expect(RulerScanner.measure(img, at: CGPoint(x: 500, y: 10), axis: .horizontal) == nil)
}

@Test func rulerLabelFormats() {
    #expect(RulerScanner.label(pixels: 101, scale: 2, points: false) == "101 px")
    #expect(RulerScanner.label(pixels: 101, scale: 2, points: true) == "50.5 pt")
    #expect(RulerScanner.label(pixels: 100, scale: 2, points: true) == "50 pt")
}
