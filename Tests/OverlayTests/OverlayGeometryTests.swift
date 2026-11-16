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
    let below = OverlayGeometry.sizeLabelFrame(selection: CGRect(x: 100, y: 300, width: 200, height: 100), labelSize: s, bounds: b,
                                               cursor: CGPoint(x: 300, y: 300))
    #expect(below.maxY <= 300 && below.maxX == 300)
    let inside = OverlayGeometry.sizeLabelFrame(selection: CGRect(x: 100, y: 2, width: 200, height: 100), labelSize: s, bounds: b,
                                                cursor: CGPoint(x: 300, y: 2))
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

// Round 8: window mode hit-tests a display-local point in global CoreGraphics points (y down from the primary's top).
@Test func localPointToCoreGraphicsOnASecondDisplay() {
    let frame = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
    #expect(OverlayGeometry.cgPoint(local: CGPoint(x: 10, y: 20), displayFrame: frame, primaryHeight: 900) == CGPoint(x: 1450, y: 1080))
    #expect(OverlayGeometry.cgPoint(local: CGPoint(x: 0, y: 900), displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                    primaryHeight: 900) == .zero)
    let list = [WindowCandidate(id: 7, cgFrame: CGRect(x: 1400, y: 1000, width: 200, height: 200), layer: 0, ownerPID: 9, alpha: 1)]
    let p = OverlayGeometry.cgPoint(local: CGPoint(x: 10, y: 20), displayFrame: frame, primaryHeight: 900)
    #expect(WindowHitTester.window(at: p, in: list, excludingPID: 1)?.id == 7)
}

// Round 8: the size label sits at the corner being dragged, outside the selection, never off screen.
@Test func sizeLabelFollowsTheActiveCorner() {
    let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let s = CGSize(width: 80, height: 18)
    let sel = CGRect(x: 300, y: 300, width: 200, height: 100)
    let br = OverlayGeometry.sizeLabelFrame(selection: sel, labelSize: s, bounds: b, cursor: CGPoint(x: 500, y: 300))
    #expect(br.maxX == sel.maxX && br.maxY <= sel.minY && br.maxY >= sel.minY - 6)
    let tl = OverlayGeometry.sizeLabelFrame(selection: sel, labelSize: s, bounds: b, cursor: CGPoint(x: 300, y: 400))
    #expect(tl.minX == sel.minX && tl.minY >= sel.maxY && tl.minY <= sel.maxY + 6)
    let tr = OverlayGeometry.sizeLabelFrame(selection: sel, labelSize: s, bounds: b, cursor: CGPoint(x: 500, y: 400))
    #expect(tr.maxX == sel.maxX && tr.minY >= sel.maxY)
}

@Test func sizeLabelIsNeverOffScreenAndClearsTheLoupe() {
    let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let s = CGSize(width: 80, height: 18), safeTop: CGFloat = 30
    let usable = CGRect(x: 0, y: 0, width: 1000, height: 770)
    var sels: [CGRect] = [b, CGRect(x: 0, y: 0, width: 40, height: 10), CGRect(x: 960, y: 760, width: 40, height: 40),
                          CGRect(x: 0, y: 700, width: 1000, height: 100), CGRect(x: 920, y: 0, width: 80, height: 800)]
    for x in stride(from: 0, through: 900, by: 150) {
        for y in stride(from: 0, through: 700, by: 140) { sels.append(CGRect(x: x, y: y, width: 100, height: 60)) }
    }
    var clear = 0, total = 0
    for sel in sels {
        for c in [CGPoint(x: sel.minX, y: sel.minY), CGPoint(x: sel.maxX, y: sel.minY), CGPoint(x: sel.minX, y: sel.maxY), CGPoint(x: sel.maxX, y: sel.maxY)] {
            let loupe = OverlayGeometry.loupeFrame(cursor: c, size: CGSize(width: 120, height: 140), bounds: b, safeTop: safeTop)
            let f = OverlayGeometry.sizeLabelFrame(selection: sel, labelSize: s, bounds: b, safeTop: safeTop, cursor: c, avoid: loupe)
            #expect(usable.contains(f), "label \(f) off screen for selection \(sel) cursor \(c)")
            total += 1
            if !f.intersects(loupe) { clear += 1 }
        }
    }
    // Away from the screen's edges the label always clears the loupe.
    #expect(clear >= total * 9 / 10, "\(clear)/\(total) clear of the loupe")
    let mid = CGRect(x: 300, y: 300, width: 200, height: 100)
    for c in [CGPoint(x: 300, y: 300), CGPoint(x: 500, y: 300), CGPoint(x: 300, y: 400), CGPoint(x: 500, y: 400)] {
        let loupe = OverlayGeometry.loupeFrame(cursor: c, size: CGSize(width: 120, height: 140), bounds: b, safeTop: 0)
        #expect(!OverlayGeometry.sizeLabelFrame(selection: mid, labelSize: s, bounds: b, cursor: c, avoid: loupe).intersects(loupe))
    }
}

// Round 8: the loupe's pixel grid: one line between each pair of zoomed pixels, centred on a device pixel.
@Test func loupeGridLinesSitBetweenZoomedPixels() {
    let xs = OverlayGeometry.loupeGridLines(side: 120, cells: 15, scale: 2)
    #expect(xs.count == 14)
    #expect(xs.first == 8.25 && xs.last == 112.25)
    #expect(OverlayGeometry.loupeGridLines(side: 120, cells: 15, scale: 1).first == 8.5)
}

// Round 8: holding Z zooms the whole frozen screen 10× about the pointer: the pixel under it stays under it.
@Test func zoomKeepsThePixelUnderThePointer() {
    let b = CGRect(x: 0, y: 0, width: 1000, height: 800)
    for c in [CGPoint(x: 0, y: 0), CGPoint(x: 1000, y: 800), CGPoint(x: 250, y: 600), CGPoint(x: 500, y: 400)] {
        let r = OverlayGeometry.zoomContentsRect(cursor: c, bounds: b, factor: 10)
        #expect(abs(r.width - 0.1) < 1e-9 && abs(r.height - 0.1) < 1e-9)
        #expect(r.minX >= 0 && r.maxX <= 1 + 1e-9 && r.minY >= 0 && r.maxY <= 1 + 1e-9)
        // Where the pointer is on screen (unit space), the zoom shows the image's same spot.
        let u = CGPoint(x: c.x / b.width, y: c.y / b.height)
        #expect(abs(r.minX + u.x * r.width - u.x) < 1e-9 && abs(r.minY + u.y * r.height - u.y) < 1e-9)
    }
    // A pointer just off the display (a stale position) is held to its edge.
    #expect(OverlayGeometry.zoomContentsRect(cursor: CGPoint(x: -50, y: 900), bounds: b, factor: 10).origin == CGPoint(x: 0, y: 0.9))
}

// Round 8: arrows and W/A/S/D nudge; other keys don't.
@Test func nudgeKeysMapToDirections() {
    #expect(OverlayGeometry.nudgeDirection(keyCode: 123, letter: nil) == CGVector(dx: -1, dy: 0))   // ←
    #expect(OverlayGeometry.nudgeDirection(keyCode: 124, letter: nil) == CGVector(dx: 1, dy: 0))    // →
    #expect(OverlayGeometry.nudgeDirection(keyCode: 125, letter: nil) == CGVector(dx: 0, dy: -1))   // ↓
    #expect(OverlayGeometry.nudgeDirection(keyCode: 126, letter: nil) == CGVector(dx: 0, dy: 1))    // ↑
    // W/A/S/D by the letter typed, wherever the key is: AZERTY's A and W sit at US Q and Z.
    #expect(OverlayGeometry.nudgeDirection(keyCode: 12, letter: "a") == CGVector(dx: -1, dy: 0))
    #expect(OverlayGeometry.nudgeDirection(keyCode: 2, letter: "d") == CGVector(dx: 1, dy: 0))
    #expect(OverlayGeometry.nudgeDirection(keyCode: 1, letter: "s") == CGVector(dx: 0, dy: -1))
    #expect(OverlayGeometry.nudgeDirection(keyCode: 6, letter: "w") == CGVector(dx: 0, dy: 1))
    // AZERTY's Z, at US W, doesn't nudge.
    #expect(OverlayGeometry.nudgeDirection(keyCode: 13, letter: "z") == nil)
    for code: UInt16 in [6, 37, 49, 53, 36] { #expect(OverlayGeometry.nudgeDirection(keyCode: code, letter: nil) == nil) }
}

// A whole-screen selection dragged at a corner: the label slides along the edge just past the loupe.
@Test func sizeLabelMovesToAnotherCornerWhenTheLoupeCoversItsOwn() {
    let b = CGRect(x: 0, y: 0, width: 1000, height: 800), s = CGSize(width: 80, height: 18)
    let c = CGPoint(x: 0, y: 0)
    let loupe = OverlayGeometry.loupeFrame(cursor: c, size: CGSize(width: 120, height: 140), bounds: b, safeTop: 0)
    let f = OverlayGeometry.sizeLabelFrame(selection: b, labelSize: s, bounds: b, cursor: c, avoid: loupe)
    #expect(b.contains(f) && !f.intersects(loupe))
    #expect(f.minY == 4 && f.minX == loupe.maxX + 4)
    // Without a loupe it stays at the dragged corner.
    #expect(OverlayGeometry.sizeLabelFrame(selection: b, labelSize: s, bounds: b, cursor: c).origin == CGPoint(x: 0, y: 4))
}
