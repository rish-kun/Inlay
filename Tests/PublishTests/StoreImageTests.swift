import Annotations
import CoreGraphics
import Foundation
import Imaging
import Testing
import TestSupport
@testable import Publish

// Store and social images: exact sizes, words that never run into the device, the brand kit.

private let phoneShot = TestImages.solid(width: 590, height: 1280, rgba: (30, 160, 90, 255))
private let macShot = TestImages.solid(width: 1440, height: 900, rgba: (30, 160, 90, 255))

@Test(arguments: StorePreset.all)
func everyPresetComesOutAtItsExactSize(_ preset: StorePreset) throws {
    let t = StoreTemplate(width: preset.width, height: preset.height)
    let r = try #require(StoreRenderer.render(.init(shot: StoreShot(image: preset.width < preset.height ? phoneShot : macShot,
                                                                   caption: "Plan your week", subcaption: "Everything in one calm place"),
                                                    template: t)))
    #expect(r.image.width == preset.width && r.image.height == preset.height)
    // No alpha channel: the App Store refuses screenshots with one.
    #expect([CGImageAlphaInfo.noneSkipFirst, .noneSkipLast, .none].contains(r.image.alphaInfo))
}

@Test func presetsAndCustomSizesByName() {
    #expect(StorePreset.named("appstore-6.9")?.size == CGSize(width: 1320, height: 2868))
    #expect(StorePreset.named("OG")?.width == 1200)
    #expect(StorePreset.named("1080x1350")?.size == CGSize(width: 1080, height: 1350))
    #expect(StorePreset.named("10x10") == nil && StorePreset.named("wide") == nil)
}

@Test(arguments: [StoreTemplate.Position.top, .bottom])
func wordsNeverRunIntoTheDevice(_ position: StoreTemplate.Position) {
    let long = "The calmest way to plan your week, share it with your team and never miss a thing again"
    for preset in StorePreset.all {
        for shot in [phoneShot, macShot] {
            for device in [StoreTemplate.Device.auto, .none, .laptop] {
                let t = StoreTemplate(width: preset.width, height: preset.height, position: position, device: device)
                let l = StoreRenderer.layout(.init(shot: StoreShot(image: shot, caption: long, subcaption: "Free on the App Store"), template: t))
                let canvas = CGRect(origin: .zero, size: l.canvas)
                #expect(!l.text.intersects(l.device), "\(preset.id) \(device) \(position): text \(l.text) device \(l.device)")
                #expect(canvas.contains(l.text) && canvas.contains(l.device), "\(preset.id) \(device)")
                #expect(l.device.width > 0 && l.device.height > l.canvas.height * 0.2, "\(preset.id) \(device): device too small \(l.device)")
                // Margins on every side.
                #expect(l.device.minX >= l.margin - 1 && l.device.maxX <= l.canvas.width - l.margin + 1)
                // At most three lines of headline.
                if let h = l.headline { #expect(h.height <= l.headlineSize * 1.08 * 3 + 1) }
            }
        }
    }
}

@Test func theDeviceShowsTheScreenshotAndWordsPickAReadableColour() throws {
    let t = StoreTemplate(width: 1320, height: 2868, background: Backdrop(fill: .solid(RGBAColor(r: 0.05, g: 0.05, b: 0.1, a: 1))))
    let r = try #require(StoreRenderer.render(.init(shot: StoreShot(image: phoneShot, caption: "Hi"), template: t)))
    #expect(r.layout.deviceKind == .phone)
    let centre = CGPoint(x: r.layout.device.midX, y: r.layout.device.midY)
    #expect(PixelReader.color(r.image, at: centre).map { $0.g > 140 && $0.r < 60 } == true)
    // White words on the dark background: the headline's area has light pixels in it.
    let h = try #require(r.layout.headline)
    let samples = PixelReader.sample(r.image, pixelRect: h)
    #expect(samples.contains { $0.r > 230 && $0.g > 230 && $0.b > 230 })
}

@Test func brandKitRoundTripsAndFillsInTheTemplate() throws {
    let kit = BrandKit(colors: [RGBAColor(r: 1, g: 0.3, b: 0.2, a: 1), RGBAColor(r: 0.2, g: 0.1, b: 0.6, a: 1)], logoPath: "/tmp/logo.png",
                       logoCorner: .topLeft, font: "Avenir Next", weight: .heavy, align: .left, position: .bottom,
                       watermark: "inlay.app", watermarkOpacity: 0.4)
    let data = try JSONEncoder().encode(kit)
    #expect(try JSONDecoder().decode(BrandKit.self, from: data) == kit)
    #expect(BrandKit().isEmpty && !kit.isEmpty)

    let t = kit.applied(to: StoreTemplate(align: .right), explicit: ["align"])
    #expect(t.brand && t.font == "Avenir Next" && t.weight == .heavy && t.position == .bottom && t.align == .right)
    #expect(t.background == Backdrop(fill: .gradient(.diagonal, kit.colors[0], kit.colors[1])))

    // The logo takes its corner; the words start below it.
    let logo = TestImages.solid(width: 200, height: 100, rgba: (255, 255, 255, 255))
    let top = StoreTemplate(width: 1600, height: 900, position: .top, brand: true)
    let l = StoreRenderer.layout(.init(shot: StoreShot(image: macShot, caption: "Ship faster"), template: top,
                                       brand: BrandKit(logoCorner: .topLeft, watermark: "© Acme"), logo: logo))
    let logoRect = try #require(l.logo)
    #expect(logoRect.minX < 200 && logoRect.minY < 200 && l.text.minY > logoRect.maxY)
    #expect(try #require(l.watermark).maxY <= 900 && !l.watermark!.intersects(l.device))
}
