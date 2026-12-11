import CoreGraphics
import Foundation
import ImageIO
import Imaging
import Testing
import TestSupport
@testable import Layouts

// The before/after picture in each mode: its size, and a pixel or two where each image should be.

private let red = TestImages.solid(width: 200, height: 100, rgba: (255, 0, 0, 255))
private let blue = TestImages.solid(width: 200, height: 100, rgba: (0, 0, 255, 255))

private func isRed(_ img: CGImage, _ x: Int, _ y: Int) -> Bool {
    PixelReader.color(img, at: CGPoint(x: x, y: y)).map { $0.r > 200 && $0.b < 60 } == true
}
private func isBlue(_ img: CGImage, _ x: Int, _ y: Int) -> Bool {
    PixelReader.color(img, at: CGPoint(x: x, y: y)).map { $0.b > 200 && $0.r < 60 } == true
}

@Test func sideBySideAndStackedPlaceEachImageWithPaddingAndCaptions() throws {
    // 1 pixel per point: padding and gap 24, no captions.
    var o = CompareOptions(mode: .side, labels: false, scale: 1)
    let side = try #require(CompareRenderer.render(before: red, after: blue, options: o)).image
    #expect(side.width == 24 + 200 + 24 + 200 + 24 && side.height == 24 + 100 + 24)
    #expect(isRed(side, 124, 74) && isBlue(side, 348, 74))
    o.mode = .stacked
    let stacked = try #require(CompareRenderer.render(before: red, after: blue, options: o)).image
    #expect(stacked.width == 248 && stacked.height == 24 + 100 + 24 + 100 + 24)
    #expect(isRed(stacked, 124, 74) && isBlue(stacked, 124, 198))
    // Captions add a line above each image.
    o.labels = true
    let captioned = CompareRenderer.size(before: CGSize(width: 200, height: 100), after: CGSize(width: 200, height: 100), options: o)
    #expect(captioned.height > CGFloat(stacked.height) + 20)
}

@Test func overlayModesUseTheAlignedCanvas() throws {
    var o = CompareOptions(mode: .slider, labels: false, position: 0.25, scale: 1)
    let slider = try #require(CompareRenderer.render(before: red, after: blue, options: o)).image
    #expect(slider.width == 200 && slider.height == 100)
    // Before left of the divider (at x 50), after right of it.
    #expect(isRed(slider, 20, 20) && isBlue(slider, 120, 20))

    o.mode = .onion
    o.opacity = 1
    let onion = try #require(CompareRenderer.render(before: red, after: blue, options: o)).image
    #expect(onion.width == 200 && isBlue(onion, 100, 50))

    o.mode = .difference
    let after = TestImages.halves(width: 200, height: 100, top: (255, 0, 0), bottom: (0, 0, 255))
    let r = try #require(CompareRenderer.render(before: red, after: after, options: o))
    #expect(r.image.width == 200 && r.image.height == 100)
    #expect(r.diff?.regions.map(\.rect) == [CGRect(x: 0, y: 50, width: 200, height: 50)])
    // Unchanged (top) is grey; changed (bottom) keeps its blue.
    let top = try #require(PixelReader.color(r.image, at: CGPoint(x: 100, y: 20)))
    #expect(abs(Int(top.r) - Int(top.g)) < 12 && abs(Int(top.g) - Int(top.b)) < 12)
    #expect(isBlue(r.image, 100, 80))
}

@Test func differentSizesGrowTheCanvasAndPreviewsFit() throws {
    let tall = TestImages.solid(width: 120, height: 160, rgba: (0, 0, 255, 255))
    let o = CompareOptions(mode: .slider, labels: true, scale: 2)
    let r = try #require(CompareRenderer.render(before: red, after: tall, options: o))
    #expect(r.image.width == 200 && r.image.height == 160)
    let small = try #require(CompareRenderer.render(before: red, after: tall, options: o, fit: 80))
    #expect(max(small.image.width, small.image.height) == 80)
}

@Test func sweepGIFHasEveryFrame() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: "inlay-sweep-\(UUID().uuidString).gif")
    defer { try? FileManager.default.removeItem(at: url) }
    let size = try #require(CompareSweep.writeGIF(before: red, after: blue, options: CompareOptions(scale: 1), to: url, maxSide: 100))
    #expect(size == CGSize(width: 100, height: 50))
    let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    #expect(CGImageSourceGetCount(src) == CompareSweep.positions().count)
}
