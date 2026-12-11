import CoreGraphics
import Foundation
import Testing
import TestSupport
import Imaging
@testable import Annotations

// Devices: the multi-device scene's presets, and a device on the editor's backdrop (its archive,
// its layout, and annotations breaking out over it in export).

private func near(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01 }

private let laptopShot = TestImages.solid(width: 302, height: 196, rgba: (255, 0, 0, 255))
private let phoneShot = TestImages.solid(width: 118, height: 256, rgba: (0, 0, 255, 255))

@Test func autoPicksAPresetFromTheDevices() {
    #expect(DeviceScene.resolved(.auto, kinds: [.phone]) == .single)
    #expect(DeviceScene.resolved(.auto, kinds: [.laptop, .phone]) == .laptopPhone)
    #expect(DeviceScene.resolved(.auto, kinds: [.phone, .tablet]) == .tabletPhone)
    #expect(DeviceScene.resolved(.auto, kinds: [.laptop, .tablet, .phone]) == .laptopTabletPhone)
    #expect(DeviceScene.resolved(.auto, kinds: [.phone, .phone]) == .sideBySide)
    #expect(DeviceScene.resolved(.staircase, kinds: [.phone, .phone]) == .staircase)
}

@Test func laptopAndPhoneStandTogetherWithThePhoneInFrontOfTheCorner() {
    let scene = DeviceScene(shots: [.init(image: laptopShot, device: DeviceFrame(.laptop)), .init(image: phoneShot, device: DeviceFrame(.phone))],
                            width: 2000)
    let l = scene.layout()
    #expect(l.canvas.width == 2000 && l.placements.map(\.shot) == [0, 1])   // the laptop first, the phone over it
    let laptop = l.placements[0], phone = l.placements[1]
    // Real proportions: the phone is about as tall as two thirds of the laptop's lid.
    #expect(phone.frame.height > laptop.frame.height * 0.5 && phone.frame.height < laptop.frame.height * 0.8)
    // In front of the laptop's lower right corner: overlapping it, reaching past it and lower.
    #expect(phone.frame.intersects(laptop.frame) && phone.frame.maxX > laptop.frame.maxX && phone.frame.maxY > laptop.frame.maxY)
    // Every screen keeps its picture's shape, and the whole scene is on the canvas.
    #expect(abs(phone.screenBounds.width / phone.screenBounds.height - 118.0 / 256) < 0.01)
    #expect(abs(laptop.screenBounds.width / laptop.screenBounds.height - 302.0 / 196) < 0.01)
    let canvas = CGRect(origin: .zero, size: l.canvas)
    #expect(canvas.contains(laptop.frame) && canvas.contains(phone.frame))
}

@Test func risingDevicesRunOffTheBottomAndTiltTurnsTheScreen() {
    let rise = DeviceScene(shots: [.init(image: phoneShot, device: DeviceFrame(.phone))], preset: .rise, width: 800).layout()
    #expect(abs(rise.canvas.width / rise.canvas.height - 0.8) < 0.01)
    #expect(rise.placements[0].frame.maxY > rise.canvas.height && rise.placements[0].frame.minY > 0)
    let tilted = DeviceScene(shots: [.init(image: phoneShot, device: DeviceFrame(.phone), pose: .init(tilt: 10))], width: 800).layout()
    let c = tilted.placements[0].screenCorners
    #expect(c[1].y > c[0].y)   // clockwise: the top edge runs downhill to the right
}

@Test func aSceneRendersTheSameEveryTime() throws {
    let scene = DeviceScene(shots: [.init(image: phoneShot, device: DeviceFrame(.phone, finish: .black), pose: .init(perspective: .left)),
                                    .init(image: phoneShot, device: DeviceFrame(.phone))], preset: .staircase, width: 600)
    let a = try #require(scene.render()), b = try #require(scene.render())
    #expect(a.image.width == 600 && a.image.dataProvider?.data == b.image.dataProvider?.data)
    // The screen shows the picture (blue) in its middle.
    let mid = a.layout.placements[1].screenBounds
    #expect(PixelReader.color(a.image, at: CGPoint(x: mid.midX, y: mid.midY)).map { $0.b > 200 && $0.r < 40 } == true)
}

@Test func backdropsKeepTheirDeviceAndOldOnesHaveNone() throws {
    var b = Backdrop.default
    b.device = DeviceFrame(.phone, finish: .black)
    let data = try JSONEncoder().encode(b)
    #expect(try JSONDecoder().decode(Backdrop.self, from: data) == b)
    // An archive from before devices: no `device` key.
    var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["device"] = nil
    let old = try JSONDecoder().decode(Backdrop.self, from: JSONSerialization.data(withJSONObject: json))
    #expect(old.device == nil && old.fill == b.fill)
}

@Test func onADeviceTheCropFillsTheScreenAndAnnotationsBreakOut() throws {
    let base = TestImages.solid(width: 118, height: 256, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 118, height: 256))
    var b = Backdrop(fill: .solid(RGBAColor(r: 0, g: 1, b: 0, a: 1)), padding: 20, shadow: 0)
    b.device = DeviceFrame(.phone)
    d.apply(.backdrop(old: nil, new: b))
    let layout = try #require(d.backdropLayout), device = try #require(layout.device)
    // The crop on the screen 1:1 at whole pixels, the device sized to it, the padding round the device.
    #expect(near(device.screen.size, CGSize(width: 118, height: 256)) && layout.content.size == CGSize(width: 118, height: 256))
    #expect(abs(layout.content.minX - device.screen.minX) < 1 && layout.content.minX == layout.content.minX.rounded())
    #expect(d.outputSize == layout.canvas && abs(layout.canvas.width - (device.bounds.width + 40)) <= 1)
    // An opaque red square reaching 30 px past the image's right edge.
    d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 100, y: 100, width: 48, height: 30)),
                            style: .init(color: .palette[0], sizeStep: 2, line: .solid, fill: .opaque))))
    let l2 = try #require(d.backdropLayout), screen = try #require(l2.device).screen
    #expect(near(screen.size, CGSize(width: 118, height: 256)))   // the device didn't grow for it
    #expect(l2.content.width > 118)                          // the canvas did, past the screen
    let out = try #require(Exporter.render(base: base, document: d, scale: 1))
    #expect(out.width == Int(d.outputSize.width) && out.height == Int(d.outputSize.height))
    // Past the screen, over the bezel, the annotation shows; the screen's middle shows the image.
    let past = CGPoint(x: screen.maxX + 20, y: screen.minY + 115)
    #expect(PixelReader.color(out, at: past).map { $0.r > 240 && $0.g < 40 } == true)
    #expect(PixelReader.color(out, at: CGPoint(x: screen.midX - 30, y: screen.midY + 60)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
    #expect(PixelReader.color(out, at: CGPoint(x: 3, y: 3)) == RGBA8(r: 0, g: 255, b: 0, a: 255))
}

// Review fix: `inlay mockup` framed the devices alone, so an annotation beside the screenshot (a
// callout) was cut off at the picture's edge. Every preset but `rise` makes room for it.
@Test func aCalloutBesideTheScreenshotStaysInTheScene() throws {
    // A red block to the right of the screenshot, as wide as the screenshot itself.
    let red = TestImages.solid(width: 118, height: 60, rgba: (255, 0, 0, 255))
    let overlay = DeviceScene.Overlay(image: red, rect: CGRect(x: 160, y: 80, width: 118, height: 60))
    for preset in [DeviceScene.Preset.single, .sideBySide, .staircase] {
        for tilt in [CGFloat(0), -8] {
            let blue = TestImages.solid(width: 118, height: 256, rgba: (0, 0, 255, 255))
            let scene = DeviceScene(shots: [.init(image: blue, device: DeviceFrame(.phone), pose: .init(tilt: tilt), overlay: overlay)],
                                    preset: preset, background: .fill(.solid(RGBAColor(r: 1, g: 1, b: 1, a: 1))), shadow: 0, width: 800)
            let (image, _) = try #require(scene.render())
            // The red block's columns: some, and none at the picture's edges (it isn't cut off there).
            let w = image.width, h = image.height
            let sample = PixelReader.downsample(image, to: 200)
            var redColumns: [Int] = []
            for x in 0..<200 where (0..<200).contains(where: { y in let c = sample[y * 200 + x]; return c.r > 200 && c.g < 60 && c.b < 60 }) {
                redColumns.append(x)
            }
            #expect(!redColumns.isEmpty, "\(preset) \(tilt): no callout")
            #expect((redColumns.max() ?? 199) < 197, "\(preset) \(tilt): the callout runs off the right edge (\(w)×\(h))")
        }
    }
}

// Review fix: the spotlight's dim goes over the annotations on a device too (as the canvas layers
// it, and as the export without a device draws it): an arrow outside the hole is dimmed.
@Test func onADeviceTheSpotlightDimsAnnotationsOutsideItsHole() throws {
    let base = TestImages.solid(width: 118, height: 256, rgba: (255, 255, 255, 255))
    var d = EditorDocument(imageSize: CGSize(width: 118, height: 256))
    var b = Backdrop(fill: .solid(RGBAColor(r: 0, g: 1, b: 0, a: 1)), padding: 20, shadow: 0)
    b.device = DeviceFrame(.phone)
    d.apply(.backdrop(old: nil, new: b))
    d.apply(.add(Annotation(id: UUID(), shape: .spotlight(CGRect(x: 20, y: 20, width: 60, height: 60), oval: false), style: .default)))
    d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 20, y: 180, width: 60, height: 40)),
                            style: .init(color: .palette[0], sizeStep: 2, line: .solid, fill: .opaque))))
    let layout = try #require(d.backdropLayout)
    let out = try #require(Exporter.render(base: base, document: d, scale: 1))
    func at(_ p: CGPoint) -> RGBA8? {
        PixelReader.color(out, at: CGPoint(x: layout.content.minX + p.x - d.canvasRect.minX, y: layout.content.minY + p.y - d.canvasRect.minY))
    }
    // Inside the hole: the white image, undimmed. The red block outside it: dimmed like the image round it.
    #expect(at(CGPoint(x: 50, y: 50)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
    let block = try #require(at(CGPoint(x: 50, y: 200))), image = try #require(at(CGPoint(x: 100, y: 120)))
    #expect(image.r < 200, "the image outside the hole is dimmed")
    #expect(block.r < 200 && abs(Int(block.r) - Int(image.r)) < 40, "the block is dimmed as much: \(block) vs \(image)")
    // The split for a scene draws it the same way: the dim is in the overlay, over the block.
    let shot = try #require(Exporter.deviceShot(base: base, document: d, scale: 1, assets: ImageAssets()))
    let over = try #require(shot.overlay)
    let o = try #require(PixelReader.color(over.image, at: CGPoint(x: 50 - over.rect.minX, y: 200 - over.rect.minY)))
    #expect(o.r < 200 && o.a == 255)
    #expect(PixelReader.color(shot.screen, at: CGPoint(x: 100, y: 120)) == RGBA8(r: 255, g: 255, b: 255, a: 255))
}
