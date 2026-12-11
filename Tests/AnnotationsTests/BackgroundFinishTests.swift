import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Imaging
import Testing
import TestSupport
import UniformTypeIdentifiers
@testable import Annotations

// Backgrounds: built-in scenes, stored photos and finishes. Finishes treat the background only and
// are deterministic; documents that use them round-trip, and old ones open unchanged.

private func sRGBBytes(_ image: CGImage, in rect: CGRect? = nil) -> [UInt8] {
    let r = (rect ?? CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
    var out = [UInt8](repeating: 0, count: Int(r.width * r.height) * 4)
    out.withUnsafeMutableBytes { buf in
        let ctx = CGContext(data: buf.baseAddress, width: Int(r.width), height: Int(r.height), bitsPerComponent: 8, bytesPerRow: Int(r.width) * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // y-up context: the image placed so `r` (top-left origin) lands on the buffer.
        ctx.draw(image, in: CGRect(x: -r.minX, y: r.maxY - CGFloat(image.height), width: CGFloat(image.width), height: CGFloat(image.height)))
    }
    return out
}

@Test func everyFinishIsDeterministicAndChangesTheBackground() throws {
    BackgroundPicture.purge()
    let scene = try #require(BuiltinBackgrounds.render(.ridges, width: 240, height: 160))
    for kind in BackgroundFinish.Kind.allCases {
        let f = BackgroundFinish(kind)
        let a = try #require(BackgroundFinisher.apply(f, to: scene), "\(kind)")
        let b = try #require(BackgroundFinisher.apply(f, to: scene), "\(kind)")
        #expect(a.width == 240 && a.height == 160, "\(kind)")
        #expect(sRGBBytes(a) == sRGBBytes(b), "\(kind) isn't deterministic")
        #expect(sRGBBytes(a) != sRGBBytes(scene), "\(kind) changed nothing")
    }
    // Amount 0 is the picture itself (no work done).
    #expect(BackgroundFinisher.apply(BackgroundFinish(.oil, amount: 0), to: scene) === scene)
    // Built-in scenes are the same every time too.
    for s in BuiltinBackground.allCases {
        #expect(sRGBBytes(BuiltinBackgrounds.render(s, width: 90, height: 60)!) == sRGBBytes(BuiltinBackgrounds.render(s, width: 90, height: 60)!), "\(s)")
    }
}

@Test func aFinishNeverTouchesTheScreenshot() throws {
    BackgroundPicture.purge()
    let base = TestImages.flatUI(width: 120, height: 80)
    var plain = EditorDocument(imageSize: CGSize(width: 120, height: 80))
    let b = Backdrop(fill: .builtin("dunes"), padding: 30, shadow: 0, innerRadius: 0)
    plain.apply(.backdrop(old: nil, new: b))
    var finished = plain
    var fb = b
    fb.backgroundFinish = BackgroundFinish(.risograph)
    finished.apply(.backdrop(old: b, new: fb))
    let layout = try #require(plain.backdropLayout)
    for kind in [BackgroundFinish.Kind.risograph, .newsprint, .dither, .ink, .softBlur, .flutedGlass, .oil] {
        var doc = plain
        var kb = b
        kb.backgroundFinish = BackgroundFinish(kind)
        doc.apply(.backdrop(old: b, new: kb))
        let p = try #require(Exporter.render(base: base, document: plain, scale: 1))
        let f = try #require(Exporter.render(base: base, document: doc, scale: 1))
        #expect(sRGBBytes(p, in: layout.content) == sRGBBytes(f, in: layout.content), "\(kind) reached the screenshot")
        #expect(sRGBBytes(p, in: CGRect(x: 0, y: 0, width: 20, height: 20)) != sRGBBytes(f, in: CGRect(x: 0, y: 0, width: 20, height: 20)),
                "\(kind) didn't reach the background")
    }
}

@Test func backgroundsRoundTripAndOldBackdropsOpenUnchanged() throws {
    // A backdrop kept before backgrounds had finishes, scenes or photos.
    let old = #"{"fill":{"gradient":{"_0":"diagonal","_1":{"r":1,"g":0,"b":0,"a":1},"_2":{"r":0,"g":0,"b":1,"a":1}}},"padding":48,"shadow":0.5,"inset":0,"outerRadius":0,"innerRadius":10,"aspect":"free"}"#
    let decoded = try JSONDecoder().decode(Backdrop.self, from: Data(old.utf8))
    #expect(decoded.backgroundFinish == nil && !decoded.needsPicture)
    let credit = PhotoCredit(source: "unsplash", photoID: "abc", photographer: "Jane Doe",
                             photographerURL: "https://unsplash.com/@jane?utm_source=inlay&utm_medium=referral",
                             photoURL: "https://unsplash.com/photos/abc?utm_source=inlay&utm_medium=referral")
    for fill: Backdrop.Fill in [.builtin("aurora"), .photo(BackgroundPhoto(id: "00ff", width: 30, height: 20, name: "palms", credit: credit))] {
        let b = Backdrop(fill: fill, backgroundFinish: BackgroundFinish(.ink, amount: 40))
        var doc = EditorDocument(imageSize: CGSize(width: 10, height: 10))
        doc.apply(.backdrop(old: nil, new: b))
        doc.apply(.effects(old: [], new: [ImageEffect(.focus), ImageEffect(.fade)]))
        let data = try JSONEncoder().encode(doc.snapshot)
        let back = try JSONDecoder().decode(EditorDocument.Snapshot.self, from: data)
        #expect(back == doc.snapshot)
        #expect(back.backdrop?.backgroundFinish == BackgroundFinish(.ink, amount: 40) && back.backdrop?.needsPicture == true)
    }
    #expect(credit.text == "Photo by Jane Doe on Unsplash")
    // An unknown scene (from a later version) draws the first rather than failing.
    #expect(BackgroundPicture.scene("volcano") == .dunes)
}

@Test func photosAreCopiedIntoTheStoreOnceAndLoadBack() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-bg-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = BackgroundStore(directory: dir)
    let png = try #require(pngData(TestImages.horizontalGradient(width: 64, height: 40)))
    let a = try store.add(data: png, name: "grad.png")
    let b = try store.add(data: png, name: "again.png")
    #expect(a.id == b.id && a.width == 64 && a.height == 40 && store.contains(a))
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".jpg") }.count == 1)
    #expect(store.load(a, maxSide: 32)?.width == 32)
    #expect(throws: BackgroundStore.Failure.unreadable) { try store.add(data: Data("not an image".utf8)) }
    // A photo the store no longer has draws the plain grey, as any unreadable picture does.
    #expect(store.load(BackgroundPhoto(id: "missing", width: 1, height: 1)) == nil)
}

private func pngData(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest) ? data as Data : nil
}

@Test func focusKeepsItsAreaSharpAndFadeDissolvesTowardAnEdge() throws {
    let base = TestImages.noise(width: 120, height: 90)
    var focus = ImageEffect(.focus)
    focus.rect = CGRect(x: 30, y: 20, width: 60, height: 40)
    focus.set(.amount, 12)
    let f = try #require(EffectRenderer.apply([focus], to: base, scale: 1))
    let again = try #require(EffectRenderer.apply([focus], to: base, scale: 1))
    #expect(sRGBBytes(f) == sRGBBytes(again))
    // The middle of the area is the picture itself; outside it is blurred.
    let inner = CGRect(x: 45, y: 30, width: 30, height: 20)
    // (Core Image's colour matching may move a level.)
    #expect(zip(sRGBBytes(f, in: inner), sRGBBytes(base, in: inner)).allSatisfy { abs(Int($0) - Int($1)) <= 2 })
    #expect(sRGBBytes(f, in: CGRect(x: 0, y: 0, width: 20, height: 20)) != sRGBBytes(base, in: CGRect(x: 0, y: 0, width: 20, height: 20)))
    // Turned with the image, the area turns too.
    let turned = focus.rotated(clockwise: true, imageSize: CGSize(width: 120, height: 90))
    #expect(turned.rect == CGRect(x: 30, y: 30, width: 40, height: 60))

    let fade = ImageEffect(.fade)
    let out = try #require(EffectRenderer.apply([fade], to: TestImages.solid(width: 100, height: 100, rgba: (200, 40, 40, 255)), scale: 1))
    #expect((PixelReader.color(out, at: CGPoint(x: 50, y: 10))?.a ?? 0) == 255)     // the top untouched
    #expect((PixelReader.color(out, at: CGPoint(x: 50, y: 99))?.a ?? 255) < 12)      // gone at the bottom edge
    var dark = fade
    dark.color = RGBAColor(r: 0, g: 0, b: 0, a: 1)
    dark.angle = 90   // toward the top
    let d = try #require(EffectRenderer.apply([dark], to: TestImages.solid(width: 100, height: 100, rgba: (200, 40, 40, 255)), scale: 1))
    let top = try #require(PixelReader.color(d, at: CGPoint(x: 50, y: 0)))
    #expect(top.a == 255 && top.r < 20)
    #expect(PixelReader.color(d, at: CGPoint(x: 50, y: 90))?.r == 200)
}

// MARK: Gallery (opt-in)

/// With INLAY_GALLERY_DIR set, renders every finish over a few backgrounds with a screenshot on a
/// laptop in front, as contact sheets, for looking at. INLAY_GALLERY_PHOTO adds a photo of the
/// runner's own. Writes nothing otherwise.
@Test func renderFinishGallery() throws {
    guard let dir = ProcessInfo.processInfo.environment["INLAY_GALLERY_DIR"] else { return }
    let out = URL(fileURLWithPath: dir)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    var sources: [(String, Backdrop.Fill)] = [("clouds", .builtin("clouds")), ("ridges", .builtin("ridges")), ("monterey", Backdrop.gradientPresets[2])]
    let store = BackgroundStore(directory: out.appending(path: "store"))
    if let path = ProcessInfo.processInfo.environment["INLAY_GALLERY_PHOTO"] {
        let photo = try store.add(fileAt: URL(fileURLWithPath: path))
        sources.insert(("photo", .photo(photo)), at: 0)
    }
    let shot = TestImages.page(width: 1280, height: 800)
    let kinds: [BackgroundFinish.Kind?] = [nil] + BackgroundFinish.Kind.allCases
    let only = ProcessInfo.processInfo.environment["INLAY_GALLERY_ONLY"]
    for (name, fill) in sources where only == nil || only == name {
        var tiles: [(String, CGImage)] = [], details: [(String, CGImage)] = []
        for kind in kinds {
            BackgroundPicture.purge()
            var doc = EditorDocument(imageSize: CGSize(width: 1280, height: 800))
            let b = Backdrop(fill: fill, padding: 160, shadow: 0.6, aspect: .sixteenNine, device: name == "photo" || name == "ridges" ? DeviceFrame(.laptop) : nil,
                             backgroundFinish: kind.map { BackgroundFinish($0) })
            doc.apply(.backdrop(old: nil, new: b))
            let layout = doc.backdropLayout!
            let picture: CGImage? = BackgroundPicture.render(b, canvas: layout.canvas, quality: .full) {
                if case .photo(let p) = fill { return store.load(p) }
                return nil
            }
            let started = Date()
            let img = try #require(Exporter.render(base: shot, document: doc, scale: 1, assets: ImageAssets(), wallpaper: picture))
            tiles.append((kind?.title ?? "None", img))
            // The background alone at 1:1, from its middle, to judge the texture.
            if let p = picture, let crop = p.cropping(to: CGRect(x: p.width / 2 - 380, y: p.height / 2 - 240, width: 760, height: 480)) {
                details.append((kind?.title ?? "None", crop))
            }
            print("gallery \(name) \(kind?.rawValue ?? "none") \(img.width)x\(img.height) \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        }
        try writeSheet(tiles, to: out.appending(path: "finishes-\(name).png"))
        if !details.isEmpty { try writeSheet(details, to: out.appending(path: "detail-\(name).png")) }
    }
    var scenes: [(String, CGImage)] = []
    for s in BuiltinBackground.allCases { scenes.append((s.title, BuiltinBackgrounds.render(s, width: 1200, height: 800)!)) }
    try writeSheet(scenes, to: out.appending(path: "scenes.png"))
}

private func writeSheet(_ tiles: [(String, CGImage)], to url: URL) throws {
    let tileW = 760, columns = 3
    let tileH = Int(Double(tileW) * Double(tiles[0].1.height) / Double(tiles[0].1.width))
    let rows = (tiles.count + columns - 1) / columns
    let w = columns * tileW + (columns + 1) * 20, h = rows * (tileH + 44) + 20
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 0.97, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.interpolationQuality = .high
    let font = CTFontCreateWithName("Helvetica" as CFString, 20, nil)
    for (i, (title, img)) in tiles.enumerated() {
        let col = i % columns, row = i / columns
        let x = 20 + col * (tileW + 20), top = 20 + row * (tileH + 44)
        ctx.draw(img, in: CGRect(x: x, y: h - top - tileH, width: tileW, height: tileH))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.init(kCTFontAttributeName as String): font]))
        ctx.textPosition = CGPoint(x: CGFloat(x), y: CGFloat(h - top - tileH - 28))
        CTLineDraw(line, ctx)
    }
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    #expect(CGImageDestinationFinalize(dest))
}

// Review fix: pruning went by age alone, so a photo a pinned per-app style or a kept capture still
// named was deleted after `maxAge` and drew grey. What `references` names is kept, however old.
@Test func pruningKeepsPhotosSomethingStillUses() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-bg-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = BackgroundStore(directory: dir)
    let kept = try store.add(data: try #require(pngData(TestImages.horizontalGradient(width: 64, height: 40))))
    let unused = try store.add(data: try #require(pngData(TestImages.solid(width: 20, height: 20, rgba: (9, 9, 9, 255)))))
    let old = Date().addingTimeInterval(-BackgroundStore.maxAge - 86_400)
    for p in [kept, unused] { try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: store.url(for: p.id).path) }

    // By hand: only the unnamed one goes.
    store.prune(now: Date(), keeping: [kept.id])
    #expect(store.contains(kept) && !store.contains(unused))

    // Adding a photo prunes with what the registered sources name.
    let owner = "test-\(UUID().uuidString)"
    BackgroundStore.references.register(owner) { [kept.id] }
    defer { BackgroundStore.references.register(owner, nil) }
    #expect(BackgroundStore.references.ids().contains(kept.id))
    try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: store.url(for: kept.id).path)
    _ = try store.add(data: try #require(pngData(TestImages.solid(width: 30, height: 10, rgba: (200, 9, 9, 255)))))
    #expect(store.contains(kept))
    // Unregistered, it ages out like any other.
    BackgroundStore.references.register(owner, nil)
    store.prune(now: Date(), keeping: BackgroundStore.references.ids())
    #expect(!store.contains(kept))
}
