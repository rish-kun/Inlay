import CoreGraphics
import Testing
import TestSupport
@testable import Imaging

// The extended canvas's image background: each side's dominant colour, and the regions it fills.

private let dark = RGBA8(r: 0x22, g: 0x26, b: 0x2C, a: 255)
private let light = RGBA8(r: 0xE6, g: 0xE9, b: 0xEE, a: 255)
private func sidebarImage(width: Int = 400, height: Int = 300, sidebar: Int = 80) -> CGImage {
    TestImages.sidebar(width: width, height: height, sidebar: sidebar, dark: (dark.r, dark.g, dark.b), light: (light.r, light.g, light.b))
}

@Test func dominantIsTheExactMeanOfTheMostCommonBucket() {
    let a = RGBA8(r: 10, g: 10, b: 10, a: 255), b = RGBA8(r: 13, g: 13, b: 13, a: 255), c = RGBA8(r: 200, g: 0, b: 0, a: 255)
    let d = EdgeFill.dominant([a, a, a, b, c, c])
    // 10 and 13 share a 5-bit bucket: (30 + 13) / 4 rounds to 11.
    #expect(d?.color == RGBA8(r: 11, g: 11, b: 11, a: 255))
    #expect(d.map { abs($0.share - 4.0 / 6.0) < 1e-9 } == true)
    #expect(EdgeFill.dominant([]) == nil)
}

@Test func uniformImageFillsEverySideWithItsColour() throws {
    let fill = try #require(EdgeFill.measure(TestImages.solid(width: 120, height: 80, rgba: (0xF0, 0xF1, 0xF4, 255)), in: CGRect(x: 0, y: 0, width: 120, height: 80)))
    let c = RGBA8(r: 0xF0, g: 0xF1, b: 0xF4, a: 255)
    #expect(fill.sides == [c, c, c, c])
    #expect(fill.isOpaque)
}

@Test func darkSidebarColoursOnlyItsOwnSide() throws {
    let fill = try #require(EdgeFill.measure(sidebarImage(), in: CGRect(x: 0, y: 0, width: 400, height: 300)))
    // The sidebar is a fifth of the top and bottom edges: they keep the content's colour.
    #expect(fill[.left] == dark)
    #expect(fill[.top] == light && fill[.right] == light && fill[.bottom] == light)
    // Corners past the sidebar continue it; on the content side, the content.
    #expect(fill.corners == [.left, .right, .right, .left])
    #expect(fill.corners.map { fill[$0] } == [dark, light, light, dark])
    // The sidebar reaches the top and bottom edges: above and below the image it goes on, 80 px wide.
    #expect(fill.leads == [80, 0, 80, 0] && fill.trails == [0, 0, 0, 0])
    let regions = fill.regions(canvas: CGRect(x: -50, y: 0, width: 450, height: 400), image: CGRect(x: 0, y: 0, width: 400, height: 300))
    func color(at p: CGPoint) -> RGBA8? { regions.first { $0.rect.contains(p) }?.color }
    #expect(color(at: CGPoint(x: 40, y: 350)) == dark && color(at: CGPoint(x: 79, y: 350)) == dark)
    #expect(color(at: CGPoint(x: 80, y: 350)) == light && color(at: CGPoint(x: -10, y: 350)) == dark)
}

@Test func aCardCutByAnEdgeDoesNotGoOn() throws {
    // A blue card touching the bottom edge mid-way: only the neighbours' colours continue a band.
    let img = TestImages.sidebar(width: 300, height: 200, sidebar: 0, dark: (0, 0, 0), light: (light.r, light.g, light.b))
    let ctx = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 300, height: 200))
    ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: 100, y: 0, width: 80, height: 40))   // y-up: the bottom edge
    let fill = try #require(EdgeFill.measure(ctx.makeImage()!, in: CGRect(x: 0, y: 0, width: 300, height: 200)))
    #expect(fill.sides == [light, light, light, light])
    #expect(fill.leads == [0, 0, 0, 0] && fill.trails == [0, 0, 0, 0])
}

@Test func aStretchSurvivesSmallGaps() {
    // A sidebar's bottom edge with a 1 px highlight cut by it: the run goes on over the gap.
    let line = Array(repeating: dark, count: 40) + [light] + Array(repeating: dark, count: 39) + Array(repeating: light, count: 320)
    #expect(EdgeFill.run(line, matching: dark) == 80)
    #expect(EdgeFill.run(Array(repeating: light, count: 400), matching: dark) == 0)
}

@Test func aTitleBarCornerContinuesTheTitleBar() throws {
    // A dark title bar along the top (3 of 30 px), light content below: each side's samples.
    let side = Array(repeating: dark, count: 3) + Array(repeating: light, count: 27)
    let top = Array(repeating: dark, count: 30), bottom = Array(repeating: light, count: 30)
    let fill = try #require(EdgeFill.resolve(strips: [top, side, bottom, side], lines: [top, side, bottom, side], lengths: [300, 30, 300, 30]))
    #expect(fill[.top] == dark && fill[.left] == light && fill[.right] == light && fill[.bottom] == light)
    // Past the top corners the title bar goes on, not the light sides; and down the left and right
    // bands, its 3 px too.
    #expect(fill.corners == [.top, .top, .right, .left])
    #expect(fill.leads == [0, 3, 0, 3] && fill.trails == [0, 0, 0, 0])
}

@Test func noisyEdgesFallBackToOneColourForAllSides() throws {
    let fill = try #require(EdgeFill.measure(TestImages.noise(width: 300, height: 200), in: CGRect(x: 0, y: 0, width: 300, height: 200)))
    // No side has a colour covering 40% of it: all take the four edges' dominant colour.
    #expect(Set(fill.sides).count == 1)
}

@Test func gradientEdgesUseTheirFlatSidesAndTheEdgesTogetherElsewhere() throws {
    let fill = try #require(EdgeFill.measure(TestImages.horizontalGradient(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 200, height: 100)))
    // Left and right are flat (one grey each); top and bottom run through every grey.
    #expect(fill[.left].r < 4 && fill[.right].r > 250)
    #expect(fill[.top] == fill[.bottom])
    #expect(fill[.top] == fill[.left] || fill[.top] == fill[.right])
}

@Test func measuresOnlyTheCrop() throws {
    // Cropped to the content: no trace of the sidebar outside the crop.
    let fill = try #require(EdgeFill.measure(sidebarImage(), in: CGRect(x: 100, y: 0, width: 300, height: 300)))
    #expect(fill.sides == [light, light, light, light])
    #expect(EdgeFill.measure(sidebarImage(), in: CGRect(x: 500, y: 0, width: 10, height: 10)) == nil)
}

@Test func transparentEdgesFillTransparently() throws {
    // A window capture's transparent margin: the extension stays clear.
    let fill = try #require(EdgeFill.measure(TestImages.solid(width: 60, height: 40, rgba: (0, 0, 0, 0)), in: CGRect(x: 0, y: 0, width: 60, height: 40)))
    #expect(!fill.isOpaque && fill.sides.allSatisfy { $0.a == 0 })
}

@Test func regionsTileTheCanvasAroundTheImage() {
    let fill = EdgeFill(sides: [RGBA8(r: 1, g: 0, b: 0, a: 255), RGBA8(r: 2, g: 0, b: 0, a: 255), RGBA8(r: 3, g: 0, b: 0, a: 255), RGBA8(r: 4, g: 0, b: 0, a: 255)],
                        corners: [.left, .top, .bottom, .left])
    let canvas = CGRect(x: -50, y: -20, width: 200, height: 150), shown = CGRect(x: 0, y: 0, width: 100, height: 80)
    let regions = fill.regions(canvas: canvas, image: shown)
    #expect(regions.count == 8)
    // Disjoint, outside the image, and together everything else.
    let area = regions.reduce(0) { $0 + $1.rect.width * $1.rect.height }
    #expect(area == canvas.width * canvas.height - shown.width * shown.height)
    #expect(regions.allSatisfy { !$0.rect.intersects(shown) && canvas.contains($0.rect) })
    for (i, a) in regions.enumerated() { for b in regions[(i + 1)...] { #expect(!a.rect.intersects(b.rect)) } }
    func color(at p: CGPoint) -> UInt8? { regions.first { $0.rect.contains(p) }?.color.r }
    #expect(color(at: CGPoint(x: -10, y: 40)) == 4)    // left band
    #expect(color(at: CGPoint(x: 50, y: -10)) == 1)    // top band
    #expect(color(at: CGPoint(x: 120, y: 40)) == 2)    // right band
    #expect(color(at: CGPoint(x: 50, y: 100)) == 3)    // bottom band
    #expect(color(at: CGPoint(x: -10, y: -10)) == 4)   // top-left: its side, left
    #expect(color(at: CGPoint(x: 120, y: -10)) == 1)   // top-right: top
    #expect(color(at: CGPoint(x: 120, y: 100)) == 3)   // bottom-right: bottom
    #expect(color(at: CGPoint(x: -10, y: 100)) == 4)   // bottom-left: left
    // Grown one way only: one band.
    #expect(fill.regions(canvas: CGRect(x: -50, y: 0, width: 150, height: 80), image: shown).map(\.rect) == [CGRect(x: -50, y: 0, width: 50, height: 80)])
    #expect(fill.regions(canvas: shown, image: shown).isEmpty)
    #expect(fill.regions(canvas: canvas, image: .null).isEmpty)
}

@Test func measuringIsCheapOnALargeCapture() {
    let img = sidebarImage(width: 3600, height: 2200, sidebar: 601)
    let clock = ContinuousClock()
    let t = clock.measure { for _ in 0..<10 { _ = EdgeFill.measure(img, in: CGRect(x: 0, y: 0, width: 3600, height: 2200)) } }
    // Under a millisecond each in release; generous for a debug build on a busy machine.
    #expect(t < .milliseconds(150))
    // Downsampled, the corners still read the right pixels, and the sidebar goes on at its exact width.
    let fill = EdgeFill.measure(img, in: CGRect(x: 0, y: 0, width: 3600, height: 2200))
    #expect(fill?.corners == [.left, .right, .right, .left])
    #expect(fill?.leads == [601, 0, 601, 0] && fill?.trails == [0, 0, 0, 0])
}
