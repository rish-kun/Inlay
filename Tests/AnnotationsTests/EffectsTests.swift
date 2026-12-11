import CoreGraphics
import Foundation
import Testing
import TestSupport
@testable import Annotations

// The effects stack: an undoable list of values in the document, kept with a capture, rendered the
// same way every time so the canvas, an export and a test all get the same pixels.

/// A 96×64 picture with something for every effect to act on: a gradient, a hard edge, a dot.
private func scene() -> CGImage {
    let w = 96, h = 64
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    for x in 0..<w {
        ctx.setFillColor(CGColor(srgbRed: CGFloat(x) / CGFloat(w), green: 0.5, blue: 1 - CGFloat(x) / CGFloat(w), alpha: 1))
        ctx.fill(CGRect(x: x, y: 0, width: 1, height: h))
    }
    ctx.setFillColor(CGColor(gray: 0.05, alpha: 1))
    ctx.fill(CGRect(x: 40, y: 20, width: 20, height: 24))
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fillEllipse(in: CGRect(x: 10, y: 10, width: 12, height: 12))
    return ctx.makeImage()!
}

/// The image's pixels as sRGB RGBA8, for comparing two renders exactly.
private func bytes(_ image: CGImage) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let ctx = CGContext(data: &out, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return out
}

@Test func effectsAreOneUndoStepAndTurnWithTheImage() {
    var d = EditorDocument(imageSize: CGSize(width: 96, height: 64), scale: 2)
    var blur = ImageEffect(.motionBlur)
    blur.set(.angle, 30)
    d.apply(.effects(old: [], new: [blur]))
    let grain = ImageEffect(.grain)
    d.apply(.effects(old: d.effects, new: d.effects + [grain]))
    #expect(d.effects.map(\.kind) == [.motionBlur, .grain])
    d.undo()
    #expect(d.effects == [blur])
    d.redo()
    #expect(d.effects.map(\.kind) == [.motionBlur, .grain])
    // A quarter turn clockwise turns a direction clockwise too (counterclockwise angles go down); undo turns it back.
    d.apply(.rotate(clockwise: true))
    #expect(d.effects[0].angle == 300 && d.effects[1] == grain)
    d.undo()
    #expect(d.effects[0].angle == 30)
    // Rasterize bakes them into the new base image: the document has none left.
    #expect(d.rasterized().effects.isEmpty)
    // Values are kept to each kind's range and steps.
    blur.set(.amount, 500)
    blur.set(.size, 3)   // motion blur has no size
    #expect(blur.amount == 100 && blur.size == 0)
}

@Test func effectsSurviveCaptureHistoryAndOldArchivesStillOpen() throws {
    var d = EditorDocument(imageSize: CGSize(width: 96, height: 64), scale: 1)
    var dither = ImageEffect(.dither)
    dither.palette = .gray
    dither.method = .floydSteinberg
    var vignette = ImageEffect(.vignette)
    vignette.enabled = false
    d.apply(.effects(old: [], new: [dither, vignette]))
    let data = try JSONEncoder().encode(d.snapshot)
    let back = EditorDocument(restoring: try JSONDecoder().decode(EditorDocument.Snapshot.self, from: data))
    #expect(back.effects == [dither, vignette])
    // A document without effects writes no key for them, as before effects existed; one written then opens with none.
    let plain = EditorDocument(imageSize: CGSize(width: 10, height: 10))
    #expect(!String(decoding: try JSONEncoder().encode(plain.snapshot), as: UTF8.self).contains("effects"))
    let old = #"{"imageSize":[400,300],"scale":2,"cropRect":[[0,0],[400,300]],"spotlightDarkness":5,"outputScale":1,"annotations":[]}"#
    #expect(EditorDocument(restoring: try JSONDecoder().decode(EditorDocument.Snapshot.self, from: Data(old.utf8))).effects.isEmpty)
    // An effect with only its kind takes that kind's defaults.
    let bare = try JSONDecoder().decode(ImageEffect.self, from: Data(#"{"kind":"grain"}"#.utf8))
    #expect(bare.kind == .grain && bare.enabled && bare.amount == 30 && bare.size == 1)
}

@Test func everyEffectIsDeterministicAndChangesThePicture() throws {
    let base = scene()
    let original = bytes(base)
    let id = UUID(uuidString: "6F1C1A52-3D7B-4B8E-9A55-0C1F7A9B0001")!
    for kind in ImageEffect.Kind.allCases {
        var e = ImageEffect(kind, id: id)
        if kind == .dither { e.method = .floydSteinberg }
        let a = try #require(EffectRenderer.apply([e], to: base, scale: 2))
        let b = try #require(EffectRenderer.apply([e], to: base, scale: 2))
        #expect(a.width == base.width && a.height == base.height, "\(kind)")
        #expect(bytes(a) == bytes(b), "\(kind) isn't repeatable")
        #expect(bytes(a) != original, "\(kind) changed nothing")
    }
    // The colour fringe leaves flat areas their own colour (it only shifts channels at edges).
    var vertical = ImageEffect(.chromaticAberration)
    vertical.set(.angle, 90)   // the scene's columns are flat, so a vertical shift changes nothing away from its shapes
    let fringe = bytes(try #require(EffectRenderer.apply([vertical], to: base, scale: 1)))
    let flat = (60 * 96 + 90) * 4
    #expect(zip(fringe[flat..<flat + 4], original[flat..<flat + 4]).allSatisfy { abs(Int($0) - Int($1)) <= 2 }, "\(fringe[flat..<flat + 4])")
    // Off, or at no strength, an effect draws nothing: the base comes back as it is.
    var off = ImageEffect(.halftone)
    off.enabled = false
    var none = ImageEffect(.grain)
    none.set(.amount, 0)
    #expect(EffectRenderer.apply([off, none], to: base, scale: 1) === base)
}

@Test func ditherUsesOnlyItsPalette() throws {
    var e = ImageEffect(.dither)
    e.palette = .mono
    let out = try #require(EffectRenderer.apply([e], to: scene(), scale: 1))
    let px = bytes(out)
    var colours = Set<[UInt8]>()
    for i in stride(from: 0, to: px.count, by: 4) { colours.insert(Array(px[i..<i + 3])) }
    #expect(colours.count == 2, "\(colours)")
}

@Test func theExportDrawsTheEffectsUnderTheAnnotationsAsTheCanvasDoes() throws {
    let base = scene()
    var d = EditorDocument(imageSize: CGSize(width: 96, height: 64), scale: 1)
    var grain = ImageEffect(.grain)
    grain.set(.amount, 80)
    d.apply(.effects(old: [], new: [grain]))
    var style = AnnotationStyle.default
    style.fill = .opaque
    d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 60, y: 4, width: 20, height: 12)), style: style)))
    // What the editor's canvas shows (`Exporter.picture`, which it renders off the main thread) is
    // what an export draws, whether it's handed over or made again.
    let picture = Exporter.picture(base: base, document: d, scale: 1)
    let handed = try #require(Exporter.render(base: base, document: d, scale: 1, assets: ImageAssets(), effected: picture))
    let made = try #require(Exporter.render(base: base, document: d, scale: 1))
    #expect(bytes(handed) == bytes(made))
    // The annotation stays crisp: the grain is under it, so its inside is one flat colour.
    let px = bytes(made)
    let inside = (8 * 96 + 70) * 4, next = (8 * 96 + 71) * 4
    #expect(Array(px[inside..<inside + 4]) == Array(px[next..<next + 4]))
    // Outside it, the export shows the grain.
    #expect(px != bytes(try #require(Exporter.render(base: base, document: EditorDocument(restoring: { var s = d.snapshot; s.effects = nil; return s }()), scale: 1))))
}
