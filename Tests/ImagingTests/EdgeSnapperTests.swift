import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

@Test func snapsToPanelEdges() {
    let img = TestImages.panels()
    let a = TestImages.panelA
    // Every edge 4 px off moves exactly onto the panel.
    #expect(EdgeSnapper.snap(a.insetBy(dx: 4, dy: 4), in: img, radius: 6) == a)
    #expect(EdgeSnapper.snap(a.insetBy(dx: -3, dy: -3), in: img, radius: 6) == a)
    // 10 px off is outside a 6 px radius: nothing moves.
    let far = a.insetBy(dx: 10, dy: 10)
    #expect(EdgeSnapper.snap(far, in: img, radius: 6) == far)
}

@Test func flatAreaDoesNotSnap() {
    let img = TestImages.solid(width: 200, height: 200, rgba: (200, 200, 200, 255))
    let r = CGRect(x: 30, y: 30, width: 50, height: 50)
    #expect(EdgeSnapper.snap(r, in: img, radius: 6) == r)
}

@Test func floodBoundsFindsPanel() {
    let img = TestImages.panels()
    #expect(EdgeSnapper.floodBounds(at: CGPoint(x: 100, y: 70), in: img) == TestImages.panelA)
    #expect(EdgeSnapper.floodBounds(at: CGPoint(x: 230, y: 150), in: img) == TestImages.panelB)
    // The page background touches the image edge: no bounded object there.
    #expect(EdgeSnapper.floodBounds(at: CGPoint(x: 5, y: 5), in: img) == nil)
    #expect(EdgeSnapper.floodBounds(at: CGPoint(x: 20, y: 20), in: TestImages.noise(width: 100, height: 100)) == nil)
}
