import CoreGraphics
import QuartzCore
import Testing
import TestSupport
import Capture
import Imaging
@testable import Overlay

@Test func dimCoversEverythingWithoutSelection() {
    let b = CGRect(x: 0, y: 0, width: 100, height: 80)
    let r = OverlayGeometry.dimRects(bounds: b, hole: nil)
    #expect(r.count == 4 && r[0] == b && r[1...].allSatisfy { $0.isEmpty })
}

@Test func dimSurroundsHoleExactly() {
    let b = CGRect(x: 0, y: 0, width: 100, height: 80)
    let hole = CGRect(x: 10, y: 20, width: 30, height: 40)
    let r = OverlayGeometry.dimRects(bounds: b, hole: hole)
    #expect(r[0] == CGRect(x: 0, y: 60, width: 100, height: 20))   // top
    #expect(r[1] == CGRect(x: 0, y: 0, width: 100, height: 20))    // bottom
    #expect(r[2] == CGRect(x: 0, y: 20, width: 10, height: 40))    // left
    #expect(r[3] == CGRect(x: 40, y: 20, width: 60, height: 40))   // right
    let area = r.reduce(0) { $0 + $1.width * $1.height } + hole.width * hole.height
    #expect(area == b.width * b.height)
}

@Test func loupeSitsBelowRightAndFlipsAtEdges() {
    let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let size = CGSize(width: 120, height: 140)
    #expect(OverlayGeometry.loupeFrame(cursor: CGPoint(x: 100, y: 500), size: size, bounds: b, safeTop: 0)
            == CGRect(x: 120, y: 340, width: 120, height: 140))
    let nearRightBottom = OverlayGeometry.loupeFrame(cursor: CGPoint(x: 990, y: 10), size: size, bounds: b, safeTop: 0)
    #expect(nearRightBottom.maxX <= 990 && nearRightBottom.minY >= 10)
}

@Test func loupeStaysBelowNotch() {
    let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
    // Cursor just under a 40 pt notch: the loupe must not reach into the notch band.
    let f = OverlayGeometry.loupeFrame(cursor: CGPoint(x: 500, y: 795), size: CGSize(width: 120, height: 140), bounds: b, safeTop: 40)
    #expect(f.maxY <= 760)
}

@Test func sizeLabelGoesBelowSelectionOrInsideAtBottomEdge() {
    let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let s = CGSize(width: 80, height: 18)
    let below = OverlayGeometry.sizeLabelFrame(selection: CGRect(x: 100, y: 300, width: 200, height: 100), labelSize: s, bounds: b)
    #expect(below.maxY <= 300 && below.maxX == 300)
    let inside = OverlayGeometry.sizeLabelFrame(selection: CGRect(x: 100, y: 2, width: 200, height: 100), labelSize: s, bounds: b)
    #expect(inside.minY >= 2 && inside.minY >= b.minY)
}

/// contentsRect must show the 15×15-pixel window around the cursor, with the image's top row at the top.
@Test @MainActor func loupeContentsRectShowsTopRowAtTop() {
    let img = TestImages.topRowRed(width: 30, height: 30)
    let layer = CALayer()
    layer.frame = CGRect(x: 0, y: 0, width: 15, height: 15)
    layer.contents = img
    layer.magnificationFilter = .nearest
    layer.contentsRect = OverlayGeometry.loupeContentsRect(cursorPixel: CGPoint(x: 7, y: 7), imageSize: CGSize(width: 30, height: 30))
    let ctx = CGContext(data: nil, width: 15, height: 15, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    layer.render(in: ctx)
    let out = ctx.makeImage()!
    #expect(PixelReader.color(out, at: CGPoint(x: 7, y: 0))?.g == 0)    // top row of the window = image row 0 = red
    #expect(PixelReader.color(out, at: CGPoint(x: 7, y: 5))?.g == 255)  // further down = white
}

@Test func pixelAlignedGrowsToWholeDevicePixels() {
    let r = CGRect(x: 10.3, y: 20.6, width: 100.2, height: 50.1)   // maxX 110.5, maxY 70.7
    #expect(OverlayGeometry.pixelAligned(r, scale: 2) == CGRect(x: 10, y: 20.5, width: 100.5, height: 50.5))
    #expect(OverlayGeometry.pixelAligned(r, scale: 1) == CGRect(x: 10, y: 20, width: 101, height: 51))
    let exact = CGRect(x: 4.5, y: 8, width: 12.5, height: 3)
    #expect(OverlayGeometry.pixelAligned(exact, scale: 2) == exact)
}

@Test func pixelAlignedSelectionMatchesCapturedPixels() {
    let d = DisplayInfo(id: 1, appKitFrame: CGRect(x: 0, y: 0, width: 1470, height: 956), scale: 2, safeTopInset: 0)
    let local = CGRect(x: 224.68, y: 272.19, width: 513.47, height: 294.69)
    let shown = OverlayGeometry.pixelAligned(local, scale: d.scale)
    let px = ScreenGeometry.pixelRect(forLocal: local, in: d)
    #expect(px.width == shown.width * 2 && px.height == shown.height * 2)
    #expect(ScreenGeometry.pixelRect(forLocal: shown, in: d) == px)
}

@Test func pixelSnappedRoundsToNearestPixelCorner() {
    #expect(OverlayGeometry.pixelSnapped(CGPoint(x: 10.3, y: 7.76), scale: 2) == CGPoint(x: 10.5, y: 8))
    #expect(OverlayGeometry.pixelSnapped(CGPoint(x: 10.3, y: 7.76), scale: 1) == CGPoint(x: 10, y: 8))
}
