import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

// The before/after diff engine: what counts as changed, how changes group into boxes, and sizes
// that don't match. Images are drawn here (y down, like the regions).

private func image(_ w: Int, _ h: Int, base: (UInt8, UInt8, UInt8) = (240, 240, 240), _ paint: [(CGRect, (UInt8, UInt8, UInt8))] = []) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    func fill(_ r: CGRect, _ c: (UInt8, UInt8, UInt8)) {
        ctx.setFillColor(CGColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: 1))
        ctx.fill(CGRect(x: r.minX, y: CGFloat(h) - r.maxY, width: r.width, height: r.height))
    }
    fill(CGRect(x: 0, y: 0, width: w, height: h), base)
    for (r, c) in paint { fill(r, c) }
    return ctx.makeImage()!
}

@Test func identicalImagesHaveNoRegions() throws {
    let a = TestImages.noise(width: 120, height: 80)
    let r = try #require(ImageDiff.compare(a, a))
    #expect(r.regions.isEmpty && r.changedPixels == 0 && r.changedPercent == 0)
    #expect(r.identical && !r.sizeMismatch && r.width == 120 && r.height == 80)
}

@Test func aChangedRectangleIsOneExactBox() throws {
    let before = image(200, 150)
    let after = image(200, 150, [(CGRect(x: 40, y: 30, width: 50, height: 20), (20, 120, 220))])
    let r = try #require(ImageDiff.compare(before, after))
    #expect(r.regions == [DiffRegion(rect: CGRect(x: 40, y: 30, width: 50, height: 20), pixels: 1000)])
    #expect(r.changedPixels == 1000 && r.changedPercent == 3.333 && !r.identical)
}

@Test func noiseUnderTheThresholdIsIgnored() throws {
    // Antialiasing-like noise: every pixel nudged by up to 10 levels.
    let before = image(100, 100)
    let after = image(100, 100, base: (248, 236, 244))
    #expect(try #require(ImageDiff.compare(before, after)).identical)
    // With the threshold below the noise, everything changed: one box over the whole image.
    let strict = try #require(ImageDiff.compare(before, after, options: DiffOptions(threshold: 2)))
    #expect(strict.regions.count == 1 && strict.regions[0].rect == CGRect(x: 0, y: 0, width: 100, height: 100) && strict.changedPercent == 100)
}

@Test func specksBelowMinAreaAreDropped() throws {
    let before = image(100, 100)
    let after = image(100, 100, [(CGRect(x: 10, y: 10, width: 2, height: 2), (0, 0, 0)), (CGRect(x: 60, y: 60, width: 10, height: 10), (0, 0, 0))])
    let r = try #require(ImageDiff.compare(before, after))
    #expect(r.regions == [DiffRegion(rect: CGRect(x: 60, y: 60, width: 10, height: 10), pixels: 100)])
    #expect(try #require(ImageDiff.compare(before, after, options: DiffOptions(minArea: 1))).regions.count == 2)
}

@Test func nearbyChangesMergeAndDistantOnesDont() throws {
    // Three "letters" 4 px apart (one word), and one far away.
    let letters = (0..<3).map { (CGRect(x: 20 + $0 * 10, y: 20, width: 6, height: 8), (UInt8(0), UInt8(0), UInt8(0))) }
    let before = image(300, 200)
    let after = image(300, 200, letters + [(CGRect(x: 200, y: 150, width: 8, height: 8), (0, 0, 0))])
    let r = try #require(ImageDiff.compare(before, after))
    #expect(r.regions.map(\.rect) == [CGRect(x: 20, y: 20, width: 26, height: 8), CGRect(x: 200, y: 150, width: 8, height: 8)])
    #expect(r.regions.map(\.pixels) == [144, 64])
    // No merging: the letters stay apart (the cells still join pixels 3 px apart at most).
    let apart = try #require(ImageDiff.compare(before, after, options: DiffOptions(mergeDistance: 0)))
    #expect(apart.regions.count == 4)
    // A larger merge distance joins everything.
    #expect(try #require(ImageDiff.compare(before, after, options: DiffOptions(mergeDistance: 200))).regions.count == 1)
}

@Test func sizeMismatchIsReportedAndTheNewPartCountsAsChanged() throws {
    let before = image(100, 80)
    let after = image(100, 100)
    let top = try #require(ImageDiff.compare(before, after))
    #expect(top.sizeMismatch && !top.identical && top.width == 100 && top.height == 100)
    #expect(top.regions == [DiffRegion(rect: CGRect(x: 0, y: 80, width: 100, height: 20), pixels: 2000)])
    // Centred: the before image sits 10 px down; the bands above and below it are new.
    let centred = try #require(ImageDiff.compare(before, after, options: DiffOptions(alignment: .center)))
    #expect(centred.geometry.before == CGRect(x: 0, y: 10, width: 100, height: 80))
    #expect(centred.regions.map(\.rect) == [CGRect(x: 0, y: 0, width: 100, height: 10), CGRect(x: 0, y: 90, width: 100, height: 10)])
    // Scaled: same content, the after image stretched to the before's size, so nothing changed but the size.
    let scaled = try #require(ImageDiff.compare(before, after, options: DiffOptions(alignment: .scale)))
    #expect(scaled.width == 100 && scaled.height == 80 && scaled.regions.isEmpty && scaled.sizeMismatch && !scaled.identical)
}

@Test func thresholdReusesThePreparedDiffAndIsDeterministic() throws {
    let before = TestImages.noise(width: 160, height: 120, seed: 3)
    let after = TestImages.noise(width: 160, height: 120, seed: 4)
    let p = try #require(ImageDiff.prepare(before, after, alignment: .topLeft))
    let a = ImageDiff.regions(p, options: DiffOptions(threshold: 40))
    let b = ImageDiff.regions(p, options: DiffOptions(threshold: 40))
    #expect(a == b)
    // A higher threshold never finds more.
    #expect(ImageDiff.regions(p, options: DiffOptions(threshold: 250)).changedPixels <= a.changedPixels)
    #expect(ImageDiff.regions(p, options: DiffOptions(threshold: 255)).regions.isEmpty)
}
