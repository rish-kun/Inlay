import CoreGraphics
import Testing
@testable import Pin

@Test func zoomKeepsAnchorFixed() {
    let old = CGRect(x: 100, y: 100, width: 200, height: 100)
    let f = PinGeometry.frame(imagePixels: CGSize(width: 200, height: 100), scale: 1, zoom: 2, anchor: CGPoint(x: 200, y: 150), oldFrame: old)
    #expect(f == CGRect(x: 0, y: 50, width: 400, height: 200))
    // Anchored at the top-left corner, the corner stays put.
    let g = PinGeometry.frame(imagePixels: CGSize(width: 200, height: 100), scale: 1, zoom: 0.5, anchor: CGPoint(x: 100, y: 200), oldFrame: old)
    #expect(g == CGRect(x: 100, y: 150, width: 100, height: 50))
}

@Test func zoomClamps() {
    #expect(PinGeometry.clampedZoom(10) == 4)
    #expect(PinGeometry.clampedZoom(0.01) == 0.1)
    #expect(PinGeometry.clampedZoom(1.5) == 1.5)
}

@Test func pinFramePointsFromPixels() {
    #expect(PinGeometry.size(imagePixels: CGSize(width: 400, height: 200), scale: 2, zoom: 1) == CGSize(width: 200, height: 100))
    #expect(PinGeometry.zoomLabel(1.5) == "150%")
}
