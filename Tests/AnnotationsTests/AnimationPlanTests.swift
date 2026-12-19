import Imaging
import CoreGraphics
import Foundation
import Testing
import TestSupport
@testable import Annotations

private func document(_ shapes: [Shape]) -> EditorDocument {
    var doc = EditorDocument(imageSize: CGSize(width: 1000, height: 500))
    doc.apply(group: shapes.map { .add(Annotation(id: UUID(), shape: $0, style: .default)) })
    return doc
}

@Test func animationOpensBareThenRevealsInOrderAndHolds() {
    let shape = Shape.rect(CGRect(x: 600, y: 100, width: 50, height: 50))
    let doc = document([shape, shape, shape])
    let plan = AnimationPlan(document: doc)
    let opening = plan.frame(at: 0)
    #expect(opening.visible == 0 && opening.camera.size == doc.canvasSize)
    #expect(plan.frame(at: 0.3) == opening)
    #expect(plan.frame(at: 0.6).camera.width < opening.camera.width)
    let second = plan.frame(at: 0.8 + 0.55 + 0.22)
    #expect(second.visible == 2)
    #expect(second.progress(at: 0) == 1 && abs(second.progress(at: 1) - 0.5) < 0.001 && second.progress(at: 2) == 0)
    let end = plan.frame(at: plan.duration)
    #expect(end.visible == 3 && end.lastProgress == 1)
    #expect(plan.frame(at: plan.duration - 1.5) == end)
    #expect(plan.duration > AnimationPlan(document: document([shape])).duration)
    #expect(AnimationPlan(document: doc, speed: .relaxed).duration > plan.duration)
    #expect(AnimationPlan(document: doc, speed: .quick).duration < plan.duration)
    let long = AnimationPlan(document: document(Array(repeating: shape, count: 300)))
    #expect(long.duration == 12)
    #expect(long.frame(at: 10.5).progress(at: 299) == 1)
}

@Test func animationClampsCameraAndKeepsAllMarksInView() {
    let first = CGRect(x: 945, y: 470, width: 40, height: 25)
    let doc = document([.highlight(first)])
    let plan = AnimationPlan(document: doc)
    let canvas = CGRect(origin: .zero, size: doc.canvasSize)
    let end = plan.frame(at: plan.duration).camera
    #expect(end.maxX == canvas.maxX && end.maxY == canvas.maxY && end.width < canvas.width)
    for i in 0...120 {
        let r = plan.frame(at: Double(i) / 30).camera
        #expect(canvas.insetBy(dx: -1e-9, dy: -1e-9).contains(r))
        #expect(r.contains(first))
        #expect(abs(r.width / r.height - 2) < 0.0001)
    }
    let wide = document([.highlight(first), .highlight(CGRect(x: 2, y: 10, width: 30, height: 20))])
    #expect(AnimationPlan(document: wide).frame(at: 12).camera == canvas)
    #expect(AnimationPlan(document: doc, zoom: false).frame(at: 12).camera == canvas)
    let empty = AnimationPlan(document: document([]))
    let pushed = empty.frame(at: empty.duration)
    #expect(pushed.visible == 0 && pushed.camera.width < canvas.width)
    #expect(pushed.camera.midX == canvas.midX && pushed.camera.midY == canvas.midY)
}

@Test func animationFollowsQuadraticAndFreehandDistance() {
    let a = CGPoint.zero, b = CGPoint(x: 100, y: 0), c = CGPoint(x: 50, y: 100)
    #expect(Shape.arrow(from: a, to: b, control: c).drawn(to: 0.5) ==
            .arrow(from: a, to: CGPoint(x: 50, y: 50), control: CGPoint(x: 25, y: 50)))
    #expect(Shape.line(from: a, to: b).drawn(to: 0.3) == .line(from: a, to: CGPoint(x: 30, y: 0)))
    let corner = CGPoint(x: 10, y: 0)
    #expect(Shape.freehand([a, corner, CGPoint(x: 10, y: 90)]).drawn(to: 0.5) ==
            .freehand([a, corner, CGPoint(x: 10, y: 40)]))
}

@Test func animationFinalFrameMatchesSaveAndKeepsBackdropFixed() throws {
    let base = TestImages.panels()
    var doc = EditorDocument(imageSize: CGSize(width: base.width, height: base.height))
    doc.apply(.backdrop(old: nil, new: .default))
    doc.apply(.effects(old: [], new: [ImageEffect(.vignette)]))
    let bare = try #require(Exporter.render(base: base, document: doc, scale: 1))
    let rect = CGRect(x: 20, y: 20, width: 80, height: 40)
    for shape in [Shape.rect(rect), .conceal(rect, mode: .pixelate, regions: []), .spotlight(rect, oval: true)] {
        doc.apply(.add(Annotation(id: UUID(), shape: shape, style: .default)))
    }
    let saved = try #require(Exporter.render(base: base, document: doc, scale: 1))
    let plan = AnimationPlan(document: doc, zoom: false)
    func frame(_ t: Double) throws -> CGImage {
        let ctx = try #require(CGContext(data: nil, width: saved.width, height: saved.height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: saved.colorSpace!, bitmapInfo: saved.bitmapInfo.rawValue))
        Exporter.render(base: base, document: doc, scale: 1, assets: ImageAssets(), wallpaper: nil, extended: .transparent,
                        edges: nil, effected: nil, frame: plan.frame(at: t), in: ctx)
        return try #require(ctx.makeImage())
    }
    #expect(try TestImages.pixelsEqual(bare, frame(0)))
    #expect(try TestImages.pixelsEqual(saved, frame(plan.duration)))
    #expect(try !TestImages.pixelsEqual(saved, frame(0.6)))
}

@Test func animationSecondSpotlightOnlyFadesItsOwnHole() throws {
    let first = CGRect(x: 10, y: 10, width: 50, height: 50)
    let second = first.offsetBy(dx: 100, dy: 0)
    let doc = document([.spotlight(first, oval: false), .spotlight(second, oval: true)])
    let base = TestImages.solid(width: 1000, height: 500, rgba: (255, 255, 255, 255))
    let ctx = try #require(CGContext(data: nil, width: 1000, height: 500, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let halfway = AnimationPlan(document: doc, zoom: false).frame(at: 0.35 + 0.55 + 0.22)
    Exporter.render(base: base, document: doc, scale: 1, assets: ImageAssets(), wallpaper: nil, extended: .transparent,
                    edges: nil, effected: nil, frame: halfway, in: ctx)
    let image = try #require(ctx.makeImage())
    func red(_ x: Int) -> Int { Int(PixelReader.color(image, at: CGPoint(x: x, y: 35))?.r ?? 0) }
    #expect(red(35) == 255)
    #expect(abs(red(135) - 191) < 3)
    #expect(abs(red(235) - 128) < 3)
}
