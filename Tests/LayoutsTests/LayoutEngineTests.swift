import Annotations
import CoreGraphics
import Imaging
import Testing
import TestSupport
@testable import Layouts

// Each kind's tile frames for small known inputs (all 1x, gap 10, padding 20, so points are pixels),
// mixed Retina scales, the output cap and a drawn picture.

private func opts(_ kind: LayoutKind, columns: Int? = nil) -> LayoutOptions {
    LayoutOptions(kind: kind, columns: columns, gap: 10, padding: 20, cornerRadius: 0, shadow: 0)
}

private func frames(_ p: LayoutPlan) -> [CGRect] { p.tiles.map(\.frame) }

@Test func gridCellsAreUniformAndTheLastRowIsCentred() {
    // Three 100×50 images, two columns: cells 100×50; the last row's one image centred under the two.
    let sizes = Array(repeating: CGSize(width: 100, height: 50), count: 3)
    let p = LayoutEngine.plan(sizes: sizes, scales: [1, 1, 1], options: opts(.grid, columns: 2))
    #expect(p.canvas == CGSize(width: 20 + 210 + 20, height: 20 + 110 + 20))
    #expect(frames(p) == [CGRect(x: 20, y: 20, width: 100, height: 50), CGRect(x: 130, y: 20, width: 100, height: 50),
                          CGRect(x: 75, y: 80, width: 100, height: 50)])
    #expect(p.columns == 2)
}

@Test func gridFitsAnOddShapeIntoItsCell() {
    // Cells take the middle aspect (100×50); the square image is fitted (50×50), centred or at the top.
    let sizes = [CGSize(width: 100, height: 50), CGSize(width: 100, height: 100), CGSize(width: 100, height: 50)]
    var o = opts(.grid, columns: 3)
    let p = LayoutEngine.plan(sizes: sizes, scales: [1, 1, 1], options: o)
    #expect(frames(p)[1] == CGRect(x: 20 + 110 + 25, y: 20, width: 50, height: 50))
    o.alignment = .bottom
    let tall = [CGSize(width: 100, height: 50), CGSize(width: 200, height: 50), CGSize(width: 100, height: 50)]
    // The wide one fits as 100×25, at the cell's bottom.
    #expect(frames(LayoutEngine.plan(sizes: tall, scales: [1, 1, 1], options: o))[1] == CGRect(x: 130, y: 45, width: 100, height: 25))
}

@Test func masonryPlacesEachImageInTheShortestColumn() {
    // All 100 wide, 200, 100, 100 and 50 tall: the second and third go down column 1 (shorter than
    // column 0's 210), the fourth back to column 0 (210 < 220).
    let sizes = [CGSize(width: 100, height: 200), CGSize(width: 100, height: 100), CGSize(width: 100, height: 100), CGSize(width: 100, height: 50)]
    let p = LayoutEngine.plan(sizes: sizes, scales: [1, 1, 1, 1], options: opts(.masonry, columns: 2))
    #expect(frames(p) == [CGRect(x: 20, y: 20, width: 100, height: 200), CGRect(x: 130, y: 20, width: 100, height: 100),
                          CGRect(x: 130, y: 130, width: 100, height: 100), CGRect(x: 20, y: 230, width: 100, height: 50)])
    #expect(p.canvas == CGSize(width: 250, height: 20 + 260 + 20))
}

@Test func rowSharesAHeightAndColumnAWidth() {
    let sizes = [CGSize(width: 200, height: 100), CGSize(width: 50, height: 100), CGSize(width: 100, height: 200)]
    // Row: the middle height (100); the tall one becomes 50×100.
    let row = LayoutEngine.plan(sizes: sizes, scales: [1, 1, 1], options: opts(.row))
    #expect(frames(row) == [CGRect(x: 20, y: 20, width: 200, height: 100), CGRect(x: 230, y: 20, width: 50, height: 100),
                            CGRect(x: 290, y: 20, width: 50, height: 100)])
    // Column: the middle width (100); the wide one becomes 100×50.
    let column = LayoutEngine.plan(sizes: sizes, scales: [1, 1, 1], options: opts(.column))
    #expect(frames(column) == [CGRect(x: 20, y: 20, width: 100, height: 50), CGRect(x: 20, y: 80, width: 100, height: 200),
                               CGRect(x: 20, y: 290, width: 100, height: 200)])
}

@Test func stackStepsBackUpAndRightAndTurns() {
    let sizes = Array(repeating: CGSize(width: 100, height: 100), count: 3)
    var o = opts(.stack)
    o.rotation = 0
    let flat = LayoutEngine.plan(sizes: sizes, scales: [1, 1, 1], options: o)
    // Step: gap 10 + 4% of 100 = 14 right, 60% of that (8.4) up; the front card at the bottom left.
    #expect(frames(flat)[0].origin == CGPoint(x: 20, y: 20 + 17))
    #expect(frames(flat)[2].origin == CGPoint(x: 48, y: 20))
    #expect(flat.tiles.allSatisfy { $0.rotation == 0 })
    o.rotation = 6
    let fanned = LayoutEngine.plan(sizes: sizes, scales: [1, 1, 1], options: o)
    #expect(fanned.tiles.map(\.rotation) == [0, 3, 6])
    // Turned corners stay inside the padding.
    #expect(fanned.canvas.width > flat.canvas.width && fanned.canvas.height > flat.canvas.height)
}

@Test func mixedScalesKeepTheRetinaPixels() {
    // A 2x capture (200×100 px = 100×50 pt) beside a 1x one of the same points: drawn at 2x, both 200 px wide.
    let p = LayoutEngine.plan(sizes: [CGSize(width: 200, height: 100), CGSize(width: 100, height: 50)], scales: [2, 1], options: opts(.row))
    #expect(p.scale == 2)
    #expect(frames(p).map(\.size) == [CGSize(width: 200, height: 100), CGSize(width: 200, height: 100)])
    #expect(p.canvas == CGSize(width: 2 * (20 + 100 + 10 + 100 + 20), height: 2 * (20 + 50 + 20)))
}

@Test func outputIsCappedAndMaxWidthShrinksTheTiles() {
    // 64 images of 4000×3000 at 2x would be far past 100 MP: the scale drops until it fits.
    let sizes = Array(repeating: CGSize(width: 4000, height: 3000), count: 64)
    let p = LayoutEngine.plan(sizes: sizes, scales: Array(repeating: 2, count: 64), options: opts(.grid))
    #expect(p.canvas.width * p.canvas.height <= LayoutEngine.maxOutputPixels * 1.001)
    #expect(p.scale < 2)
    // Max width 500 pt: four 200 pt images in a row shrink to (500 − 40 − 30) / 4.
    var o = opts(.row)
    o.maxWidth = 500
    let row = LayoutEngine.plan(sizes: Array(repeating: CGSize(width: 200, height: 100), count: 4), scales: [1, 1, 1, 1], options: o)
    #expect(abs(row.canvas.width - 500) <= 1)
    #expect(abs(row.tiles[0].frame.width - 107.5) <= 1)
}

@Test func aspectGrowsTheShortSideAndCentres() {
    var o = opts(.row)
    o.aspect = .square
    let p = LayoutEngine.plan(sizes: [CGSize(width: 200, height: 100)], scales: [1], options: o)
    #expect(p.canvas == CGSize(width: 240, height: 240))
    #expect(frames(p) == [CGRect(x: 20, y: 70, width: 200, height: 100)])
}

@Test func drawsTilesOnTheBackgroundDeterministically() throws {
    let red = TestImages.solid(width: 100, height: 50, rgba: (255, 0, 0, 255))
    let blue = TestImages.solid(width: 100, height: 50, rgba: (0, 0, 255, 255))
    var o = opts(.row)
    o.background = .fill(.solid(RGBAColor(r: 1, g: 1, b: 1, a: 1)))
    o.shadow = 0.4
    o.cornerRadius = 6
    let images = [LayoutImage(image: red, scale: 1), LayoutImage(image: blue, scale: 1)]
    let a = try #require(LayoutRenderer.render(images, options: o))
    #expect(a.image.width == 250 && a.image.height == 90)
    let mid = PixelReader.color(a.image, at: CGPoint(x: 70, y: 45))
    #expect(mid.map { $0.r > 240 && $0.g < 20 } == true)
    #expect(PixelReader.color(a.image, at: CGPoint(x: 180, y: 45)).map { $0.b > 240 && $0.r < 20 } == true)
    // The padding is the background; a rounded corner shows it too.
    #expect(PixelReader.color(a.image, at: CGPoint(x: 3, y: 3)).map { $0.r > 240 && $0.g > 240 && $0.b > 240 } == true)
    #expect(PixelReader.color(a.image, at: CGPoint(x: 20, y: 20)).map { $0.g > 150 } == true)
    // The same inputs, the same pixels.
    let b = try #require(LayoutRenderer.render(images, options: o))
    #expect(a.image.dataProvider?.data == b.image.dataProvider?.data)
    // A preview fits the longest side and scales the frames with it.
    let small = try #require(LayoutRenderer.render(images, options: o, fit: 125))
    #expect(small.image.width == 125 && small.plan.tiles[1].frame == CGRect(x: 65, y: 10, width: 50, height: 25))
}
