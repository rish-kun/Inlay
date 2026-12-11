import CoreGraphics
import Foundation
import ImageIO
import Imaging
import Testing
import TestSupport
@testable import Annotations

// Zoom callouts: a magnifier whose lens shows a detail elsewhere. Old magnifiers must open and
// draw exactly as before; new ones must look the same on the canvas as in export.

@Test func aMagnifierKeptBeforeCalloutsOpensAndDrawsAsBefore() throws {
    let json = #"""
    {"id":"6F1C1A52-3D7B-4B8E-9A55-0C1F7A9B0009","shape":{"magnifier":{"center":[50,50],"radius":20,"zoom":2}},
     "style":{"color":{"r":1,"g":0,"b":0,"a":1},"sizeStep":2,"line":"solid","fill":"none"}}
    """#
    let old = try JSONDecoder().decode(Annotation.self, from: Data(json.utf8))
    #expect(old.shape == .magnifier(center: CGPoint(x: 50, y: 50), radius: 20, zoom: 2, callout: nil))
    // Written again, it says nothing about callouts, so older builds still read it.
    let again = String(decoding: try JSONEncoder().encode(old.shape), as: UTF8.self)
    #expect(!again.contains("callout"))
    // Same pixels as a loupe made today (the in-place, nearest-neighbour path).
    let base = TestImages.noise(width: 100, height: 100)
    func render(_ a: Annotation) -> CGImage? {
        var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
        d.apply(.add(a))
        return Exporter.render(base: base, document: d, scale: 1)
    }
    var made = old
    made.shape = .magnifier(center: CGPoint(x: 50, y: 50), radius: 20, zoom: 2)
    made.style.magnifier = MagnifierOptions(mode: .callout, lens: .rounded, connector: .cone, glass: true)   // options don't matter
    let a = try #require(render(old)), b = try #require(render(made))
    #expect(TestImages.pixelsEqual(a, b))
}

@Test func aPlacedLensStaysOnTheCanvasAndOffItsDetail() {
    let canvas = CGRect(x: 0, y: 0, width: 1600, height: 1000)
    let details = [CGRect(x: 700, y: 480, width: 120, height: 30), CGRect(x: 10, y: 10, width: 60, height: 20),
                   CGRect(x: 1500, y: 950, width: 90, height: 40), CGRect(x: 1540, y: 400, width: 50, height: 50),
                   CGRect(x: 600, y: 5, width: 300, height: 24), CGRect(x: 40, y: 900, width: 40, height: 80)]
    for detail in details {
        for lens in MagnifierCallout.Lens.allCases {
            let shape = MagnifierCallout.shape(detail: detail, zoom: 2.5, lens: lens, connector: .lines, canvas: canvas, scale: 2)
            guard case .magnifier(let c, let r, let z, let k?) = shape else { Issue.record("not a callout"); continue }
            let lensRect = MagnifierCallout.lensRect(center: c, radius: r, callout: k)
            #expect(canvas.contains(lensRect), "\(detail) \(lens): \(lensRect)")
            #expect(!lensRect.intersects(k.sourceRect(radius: r, zoom: z)), "\(detail) \(lens) covers its detail")
            // The lens shows the detail: it takes in the whole box.
            #expect(k.sourceRect(radius: r, zoom: z).insetBy(dx: -0.01, dy: -0.01).contains(detail) || lens == .circle)
        }
    }
    // A lift stays on its detail, a little bigger.
    if case .magnifier(let c, let r, let z, let k?) = MagnifierCallout.shape(detail: details[0], zoom: 1.15, lens: .rounded, connector: .lines,
                                                                          look: .lift, canvas: canvas, scale: 2) {
        #expect(c == CGPoint(x: details[0].midX, y: details[0].midY) && k.connector == .none)
        #expect(abs(k.sourceRect(radius: r, zoom: z).width - details[0].width) < 0.001 && abs(r * 2 - details[0].height * 1.15) < 0.001)
    } else { Issue.record("not a lift") }
}

@Test func draggingTheLensLeavesTheDetailAndTheDetailHandleSetsTheZoom() {
    let k = MagnifierCallout(source: CGPoint(x: 100, y: 100), lens: .circle)
    let a = Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 300, y: 100), radius: 60, zoom: 3, callout: k), style: .default)
    guard case .magnifier(let c, _, _, let moved?) = AnnotationEditing.dragged(a, dx: 40, dy: 10).shape else { Issue.record(); return }
    #expect(c == CGPoint(x: 340, y: 110) && moved.source == k.source)
    // The detail's corner dragged out to twice its radius halves the zoom; the lens keeps its size.
    guard let corner = AnnotationEditing.handles(for: a).first(where: { $0.0 == .sourceCorner(2) })?.1 else { Issue.record(); return }
    let out = CGPoint(x: 100 + (corner.x - 100) * 2, y: 100 + (corner.y - 100) * 2)
    guard case .magnifier(_, let r, let z, _) = AnnotationEditing.reshaped(a, handle: .sourceCorner(2), to: out, constrain: false).shape else { return }
    #expect(r == 60 && abs(z - 1.5) < 0.001)
    // A quarter turn moves the detail with its pixel.
    let turned = AnnotationEditing.rotated(a, clockwise: true, imageSize: CGSize(width: 400, height: 200), scale: 1)
    guard case .magnifier(let tc, _, _, let tk?) = turned.shape else { Issue.record(); return }
    #expect(tc == CGPoint(x: 100, y: 300) && tk.source == CGPoint(x: 100, y: 100))
}

@Test(arguments: MagnifierCallout.Look.allCases)
func aCalloutOnTheCanvasMatchesItsExport(look: MagnifierCallout.Look) throws {
    let base = TestImages.flatUI(width: 400, height: 300)
    let k = MagnifierCallout(source: CGPoint(x: 80, y: 60), lens: .rounded, aspect: 2, connector: .cone, look: look)
    let center = look == .lift ? k.source : CGPoint(x: 260, y: 180)
    let a = Annotation(id: UUID(), shape: .magnifier(center: center, radius: 40, zoom: look == .lift ? 1.2 : 2.5, callout: k), style: .default)
    var d = EditorDocument(imageSize: CGSize(width: 400, height: 300))
    d.apply(.add(a))
    let out = try #require(Exporter.render(base: base, document: d, scale: 2))
    let preview = try #require(AnnotationRenderer.calloutImage(a, context: RenderContext(base: base, assets: ImageAssets()), scale: 2))
    // Wherever the callout covers the page fully, the canvas shows what export wrote (the canvas
    // may have grown past the image by the lens's edge).
    let origin = d.canvasRect.origin
    var compared = 0
    for y in stride(from: 0, to: 300, by: 3) {
        for x in stride(from: 0, to: 400, by: 3) {
            let p = CGPoint(x: x, y: y)
            guard preview.rect.contains(p),
                  let mine = PixelReader.color(preview.image, at: CGPoint(x: p.x - preview.rect.minX, y: p.y - preview.rect.minY)), mine.a == 255,
                  let theirs = PixelReader.color(out, at: CGPoint(x: p.x - origin.x, y: p.y - origin.y)) else { continue }
            compared += 1
            #expect(abs(Int(mine.r) - Int(theirs.r)) <= 2 && abs(Int(mine.g) - Int(theirs.g)) <= 2 && abs(Int(mine.b) - Int(theirs.b)) <= 2,
                    "\(look) at \(p): \(mine) vs \(theirs)")
        }
    }
    #expect(compared > 300)
}

@Test func aCalloutHangsPastTheImageAndGrowsTheCanvas() {
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 100))
    let k = MagnifierCallout(source: CGPoint(x: 150, y: 50))
    d.apply(.add(Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 260, y: 50), radius: 30, zoom: 2, callout: k), style: .default)))
    #expect(d.canvasRect.maxX >= 290)
}

/// Sample callouts on the site's screenshots, light and dark, for looking at by eye: run with
/// INLAY_CALLOUT_SAMPLES=<folder>. Not a check; skipped otherwise.
@Test func calloutSamples() throws {
    guard let dir = ProcessInfo.processInfo.environment["INLAY_CALLOUT_SAMPLES"] else { return }
    let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../site/assets").standardized
    func style(_ c: RGBAColor) -> AnnotationStyle { var s = AnnotationStyle.default; s.color = c; return s }
    let white = RGBAColor(r: 1, g: 1, b: 1, a: 1), blue = RGBAColor(r: 0, g: 0.478, b: 1, a: 1)
    let canvas = CGRect(x: 0, y: 0, width: 1200, height: 790)
    for theme in ["", "-dark"] {
        guard let src = CGImageSourceCreateWithURL(assets.appending(path: "annotate-markup\(theme).png") as CFURL, nil),
              let base = CGImageSourceCreateImageAtIndex(src, 0, nil) else { Issue.record("no sample image"); return }
        let map = DetailMap(base)
        let samples: [(String, [Annotation])] = [
            ("ring", [Annotation(id: UUID(), shape: MagnifierCallout.shape(detail: CGRect(x: 950, y: 300, width: 76, height: 32), zoom: 2.5, lens: .circle,
                                                                        connector: .lines, canvas: canvas, scale: 1, map: map), style: style(white))]),
            ("rounded-cone", [Annotation(id: UUID(), shape: MagnifierCallout.shape(detail: CGRect(x: 434, y: 618, width: 84, height: 30), zoom: 2.5,
                                                                                lens: .rounded, connector: .cone, canvas: canvas, scale: 1, map: map), style: style(blue))]),
            ("glass", [Annotation(id: UUID(), shape: MagnifierCallout.shape(detail: CGRect(x: 804, y: 256, width: 100, height: 26), zoom: 2.5,
                                                                         lens: .circle, connector: .none, look: .glass, canvas: canvas, scale: 1, map: map),
                                  style: style(white))]),
            ("lift", [Annotation(id: UUID(), shape: MagnifierCallout.shape(detail: CGRect(x: 786, y: 209, width: 367, height: 258), zoom: 1.12,
                                                                        lens: .rounded, connector: .none, look: .lift, canvas: canvas, scale: 1, map: map,
                                                                        base: base),
                                 style: style(white))]),
        ]
        for (name, list) in samples {
            var d = EditorDocument(imageSize: CGSize(width: base.width, height: base.height))
            list.forEach { d.apply(.add($0)) }
            let out = try #require(Exporter.render(base: base, document: d, scale: 1))
            try ImageEncoder.write(out, as: .png, downscaleTo1x: false, scale: 1, to: URL(fileURLWithPath: dir).appending(path: "callout-\(name)\(theme).png"))
        }
    }
}

@Test func aLiftKeepsItsCardsCorners() throws {
    // A 200×80 card with 16 px corners on a white page.
    let ctx = CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
    ctx.setFillColor(CGColor(srgbRed: 1, green: 0.8, blue: 0.2, alpha: 1))
    ctx.addPath(CGPath(roundedRect: CGRect(x: 50, y: 60, width: 200, height: 80), cornerWidth: 16, cornerHeight: 16, transform: nil)); ctx.fillPath()
    let image = try #require(ctx.makeImage())
    let corner = try #require(MagnifierCallout.measuredCorner(of: CGRect(x: 50, y: 60, width: 200, height: 80), in: image))
    #expect(abs(corner - 16) <= 4, "\(corner)")
}
