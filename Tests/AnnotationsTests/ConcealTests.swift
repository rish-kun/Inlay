import CoreGraphics
import Foundation
import Testing
import TestSupport
import Imaging
@testable import Annotations

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

/// A y-up drawing helper: `draw` receives a context whose user space is image pixels, top-left origin.
private func image(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
    draw(ctx)
    return ctx.makeImage()!
}

private func conceal(_ r: CGRect, _ mode: ConcealMode, regions: [CGRect] = [], strength: Int = 2) -> Annotation {
    var s = AnnotationStyle.default
    s.sizeStep = strength
    return Annotation(id: UUID(), shape: .conceal(r, mode: mode, regions: regions), style: s)
}

private func render(_ a: Annotation, on base: CGImage, below: [Annotation] = []) -> (image: CGImage, rect: CGRect)? {
    Conceal.render(a, below: below, context: RenderContext(base: base, assets: ImageAssets()), scale: 1)
}

private func near(_ a: RGBA8?, _ r: Int, _ g: Int, _ b: Int, _ tol: Int) -> Bool {
    guard let a else { return false }
    return abs(Int(a.r) - r) <= tol && abs(Int(a.g) - g) <= tol && abs(Int(a.b) - b) <= tol
}

@Test func concealPatchClampsToImageBounds() {
    let base = TestImages.noise(width: 100, height: 100)
    #expect(render(conceal(CGRect(x: 80, y: 80, width: 50, height: 50), .blur), on: base)?.rect == CGRect(x: 80, y: 80, width: 20, height: 20))
    #expect(render(conceal(CGRect(x: 80, y: 80, width: 50, height: 50), .blur), on: base)?.image.width == 20)
    #expect(render(conceal(CGRect(x: 200, y: 200, width: 10, height: 10), .pixelate), on: base) == nil)
}

@Test func pixelateMakesUniformBlocks() {
    let base = TestImages.noise(width: 100, height: 100)
    guard let p = render(conceal(CGRect(x: 10, y: 10, width: 50, height: 50), .pixelate, strength: 0), on: base) else { Issue.record(); return }
    // Strength 0 at scale 1: 6 px blocks aligned to the rect, including the clipped last one.
    let block = PixelReader.sample(p.image, pixelRect: CGRect(x: 6, y: 12, width: 6, height: 6))
    #expect(Set(block).count == 1)
    let edge = PixelReader.sample(p.image, pixelRect: CGRect(x: 48, y: 48, width: 2, height: 2))
    #expect(Set(edge).count == 1)
}

@Test func pixelateKeepsOrientation() {
    let base = TestImages.halves(width: 60, height: 60, top: (0, 0, 0), bottom: (255, 255, 255))
    guard let p = render(conceal(CGRect(x: 0, y: 0, width: 60, height: 60), .pixelate, strength: 0), on: base) else { Issue.record(); return }
    #expect(PixelReader.color(p.image, at: CGPoint(x: 5, y: 2))?.r == 0)
    #expect(PixelReader.color(p.image, at: CGPoint(x: 5, y: 57))?.r == 255)
}

@Test func eraseFillsFromBorder() {
    let base = image(100, 100) { ctx in
        ctx.setFillColor(CGColor(srgbRed: 0x33 / 255.0, green: 0x66 / 255.0, blue: 0xCC / 255.0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 40, y: 40, width: 20, height: 20))
    }
    guard let p = render(conceal(CGRect(x: 40, y: 40, width: 20, height: 20), .erase), on: base) else { Issue.record(); return }
    for pt in [CGPoint(x: 1, y: 1), CGPoint(x: 10, y: 10), CGPoint(x: 18, y: 18)] {
        #expect(near(PixelReader.color(p.image, at: pt), 0x33, 0x66, 0xCC, 2))
    }
}

@Test func eraseInterpolatesAGradient() {
    // Horizontal gradient 0…255 across x; a black box in the middle.
    let base = image(256, 64) { ctx in
        for x in 0..<256 { let v = CGFloat(x) / 255; ctx.setFillColor(CGColor(srgbRed: v, green: v, blue: v, alpha: 1)); ctx.fill(CGRect(x: x, y: 0, width: 1, height: 64)) }
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 100, y: 20, width: 56, height: 24))
    }
    guard let p = render(conceal(CGRect(x: 100, y: 20, width: 56, height: 24), .erase), on: base) else { Issue.record(); return }
    // Each column matches the gradient value at that x, top to bottom.
    for x in [2, 28, 53] {
        for y in [2, 12, 21] {
            let c = PixelReader.color(p.image, at: CGPoint(x: x, y: y))!
            #expect(abs(Int(c.r) - (100 + x)) <= 4 && abs(Int(c.g) - (100 + x)) <= 4, "x \(x) y \(y): \(c)")
        }
    }
}

@Test func blurChangesNoiseButKeepsMean() {
    let base = TestImages.noise(width: 120, height: 120)
    let rect = CGRect(x: 20, y: 20, width: 80, height: 80)
    guard let p = render(conceal(rect, .blur), on: base) else { Issue.record(); return }
    func stats(_ px: [RGBA8]) -> (Double, Double) {
        let v = px.map { Double($0.g) }
        let mean = v.reduce(0, +) / Double(v.count)
        return (mean, v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(v.count))
    }
    let before = stats(PixelReader.sample(base, pixelRect: rect)), after = stats(PixelReader.sample(p.image, pixelRect: CGRect(x: 0, y: 0, width: 80, height: 80)))
    #expect(after.1 < before.1 * 0.5)
    #expect(abs(after.0 - before.0) < 4)
}

@Test func textModeLeavesGapsTransparent() {
    let base = TestImages.noise(width: 100, height: 100)
    guard let p = render(conceal(CGRect(x: 0, y: 0, width: 100, height: 100), .eraseText, regions: [CGRect(x: 10, y: 10, width: 20, height: 10)]), on: base)
    else { Issue.record(); return }
    #expect(PixelReader.color(p.image, at: CGPoint(x: 50, y: 50))?.a == 0)
    #expect(PixelReader.color(p.image, at: CGPoint(x: 20, y: 15))?.a == 255)
}

@Test func concealIncludesAnnotationsBelow() {
    let base = TestImages.noise(width: 100, height: 100)
    var style = AnnotationStyle.default; style.fill = .opaque
    let red = Annotation(id: UUID(), shape: .rect(CGRect(x: 0, y: 0, width: 100, height: 100)), style: style)
    guard let p = render(conceal(CGRect(x: 30, y: 30, width: 40, height: 40), .blur), on: base, below: [red]) else { Issue.record(); return }
    #expect(near(PixelReader.color(p.image, at: CGPoint(x: 20, y: 20)), 255, 12, 1, 2))
}

@Test func exportMatchesPatch() {
    let base = TestImages.noise(width: 100, height: 100)
    let a = conceal(CGRect(x: 20, y: 30, width: 40, height: 30), .pixelate)
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    d.apply(.add(a))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    let p = render(a, on: base)!
    for pt in [CGPoint(x: 3, y: 3), CGPoint(x: 25, y: 17), CGPoint(x: 39, y: 29)] {
        #expect(PixelReader.color(out, at: CGPoint(x: pt.x + 20, y: pt.y + 30)) == PixelReader.color(p.image, at: pt))
    }
}

@Test func stackedConcealsRenderOnceEach() {
    // 16 overlapping blurs: without sharing results this is 2^16 renders.
    let base = TestImages.noise(width: 200, height: 200)
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 200))
    for i in 0..<16 { d.apply(.add(conceal(CGRect(x: 10 + i, y: 10 + i, width: 100, height: 100), .pixelate))) }
    let start = ContinuousClock.now
    #expect(Exporter.render(base: base, document: d, scale: 1) != nil)
    #expect(ContinuousClock.now - start < .seconds(2))
}

@Test func reshapingATextConcealClearsItsWords() {
    let a = conceal(CGRect(x: 0, y: 0, width: 100, height: 20), .pixelateText, regions: [CGRect(x: 5, y: 5, width: 20, height: 10)])
    let b = AnnotationEditing.reshaped(a, handle: .edge(2), to: CGPoint(x: 50, y: 80), constrain: false)
    #expect(b.shape == .conceal(CGRect(x: 0, y: 0, width: 100, height: 80), mode: .pixelateText, regions: []))
}

@Test func tallSourcesExportBeyondTheEnlargementCap() {
    // A 2,000 × 60,000 px scrolling capture (120 MP) exports at 100%; 200% is refused.
    var d = EditorDocument(imageSize: CGSize(width: 2000, height: 60_000))
    #expect(d.allowsOutputScale(1) && !d.allowsOutputScale(2))
    d.apply(.resize(old: 1, new: 1))
    #expect(d.outputSize == CGSize(width: 2000, height: 60_000))
}

@Test func highlightPatchShowsTheBlurUnderIt() {
    // Black text-like bars on white; a pixelate over them, then a highlight over both.
    let base = image(100, 40) { ctx in
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 40))
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        for x in stride(from: 0, to: 100, by: 4) { ctx.fill(CGRect(x: x, y: 10, width: 2, height: 20)) }
    }
    let blur = conceal(CGRect(x: 0, y: 0, width: 100, height: 40), .pixelate, strength: 2)
    var hs = AnnotationStyle.default
    hs.color = RGBAColor.highlighterPalette[0]
    let hl = Annotation(id: UUID(), shape: .highlight(CGRect(x: 0, y: 5, width: 100, height: 30)), style: hs)
    let context = RenderContext(base: base, assets: ImageAssets())
    let patch = AnnotationRenderer.patch(for: hl, below: [blur], context: context, scale: 1, cache: ConcealCache())!
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 40))
    d.apply(.add(blur)); d.apply(.add(hl))
    let export = Exporter.render(base: base, document: d, scale: 1)!
    for x in [0, 1, 2, 3, 50, 51] {
        let p = CGPoint(x: x, y: 20)
        #expect(PixelReader.color(patch.image, at: CGPoint(x: p.x - patch.rect.minX, y: p.y - patch.rect.minY)) == PixelReader.color(export, at: p))
    }
}

@Test func blurTextBlursOnlyItsWords() {
    let base = TestImages.noise(width: 100, height: 100)
    let word = CGRect(x: 10, y: 10, width: 40, height: 20)
    guard let p = render(conceal(CGRect(x: 0, y: 0, width: 100, height: 100), .blurText, regions: [word]), on: base)
    else { Issue.record(); return }
    #expect(ConcealMode.blurText.isTextOnly)
    // Between the words stays transparent, so the capture shows through.
    #expect(PixelReader.color(p.image, at: CGPoint(x: 70, y: 70))?.a == 0)
    // The word itself is opaque and smoothed: far less variation than the noise under it.
    func variance(_ px: [RGBA8]) -> Double {
        let v = px.map { Double($0.g) }, m = v.reduce(0, +) / Double(v.count)
        return v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)
    }
    #expect(PixelReader.color(p.image, at: CGPoint(x: 30, y: 20))?.a == 255)
    #expect(variance(PixelReader.sample(p.image, pixelRect: word)) < variance(PixelReader.sample(base, pixelRect: word)) * 0.5)
}
