import AppKit
import Annotations
import Imaging
import Layouts
import Testing
@testable import Editor

// The layout window's Devices mode: Auto's device from a picture's shape, and Create giving the
// same picture `DeviceScene` draws for the same inputs, at its size and the sharpest image's scale.

private func solid(_ w: Int, _ h: Int, _ gray: CGFloat) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: gray, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1))
    ctx.fill(CGRect(x: w / 8, y: h / 8, width: w / 3, height: h / 5))
    return ctx.makeImage()!
}

private func pixels(_ image: CGImage) -> [UInt8] {
    let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Array(UnsafeBufferPointer(start: ctx.data!.assumingMemoryBound(to: UInt8.self), count: image.width * image.height * 4))
}

@Test func autoPicksAPhoneForTallPicturesATabletForSquarishAndALaptopForWide() {
    #expect(LayoutDevices.suggestedKind(CGSize(width: 1170, height: 2532)) == .phone)
    #expect(LayoutDevices.suggestedKind(CGSize(width: 1536, height: 2048)) == .tablet)
    #expect(LayoutDevices.suggestedKind(CGSize(width: 2880, height: 1800)) == .laptop)
    #expect(LayoutDevices.suggestedKind(CGSize(width: 1000, height: 1000)) == .laptop)
    // An image's own choice wins over its shape.
    #expect(LayoutDevices.kind(LayoutDeviceChoice(kind: .tablet), for: solid(300, 900, 1)) == .tablet)
    #expect(LayoutDevices.kind(LayoutDeviceChoice(), for: solid(300, 900, 1)) == .phone)
}

@MainActor
@Test func devicesModeCreatesWhatDeviceSceneDrawsAtItsSize() async throws {
    let wide = LayoutImage(image: solid(1440, 900, 0.95), scale: 2)
    let tall = LayoutImage(image: solid(390, 844, 0.15), scale: 3)
    var made: (CGImage, CGFloat)?
    let c = LayoutWindowController.show(images: [wide, tall]) { image, scale in made = (image, scale) }
    defer { c.window.close() }

    // As a person would: the Devices tile, a gradient, 4:5, then the phone made dark and tilted.
    c.sidebar.picker.select(LayoutSidebar.devicesIndex, fromUser: true)
    #expect(c.devices.on && c.tray.selectable)
    var o = c.sidebar.options
    o.background = .fill(Backdrop.gradientPresets[3])
    o.aspect = .fourFive
    o.shadow = 0.5
    c.sidebar.configure(o)
    c.sidebar.onChange?(o, true)
    c.select(c.items[1].id)
    let dark = LayoutDevicesPanel.menu.firstIndex { $0.kind == nil && $0.finish == .black }!
    c.sidebar.devicesPanel.device.select(dark, fromUser: true)
    c.sidebar.devicesPanel.tilt.onChange?(-6, true)
    #expect(c.items[1].device == LayoutDeviceChoice(kind: nil, finish: .black, tilt: -6))
    #expect(c.sidebar.devicesPanel.sceneValue.text == "Auto · Laptop and phone")

    c.create()
    for _ in 0..<400 where made == nil { try await Task.sleep(for: .milliseconds(25)) }
    let (image, scale) = try #require(made)

    let expected = DeviceScene(shots: [DeviceScene.Shot(image: wide.image, device: DeviceFrame(.laptop), pointScale: 2),
                                       DeviceScene.Shot(image: tall.image, device: DeviceFrame(.phone, finish: .black),
                                                        pose: DeviceScene.Pose(tilt: -6), pointScale: 3)],
                               preset: .laptopPhone, background: .fill(Backdrop.gradientPresets[3]), aspect: 4.0 / 5, shadow: 0.5)
    let reference = try #require(expected.render()).image
    #expect(image.width == reference.width && image.height == reference.height)
    #expect(abs(CGFloat(image.width) / CGFloat(image.height) - 0.8) < 0.01)
    #expect(scale == 3)
    #expect(pixels(image) == pixels(reference))
}

@MainActor
@Test func leavingDevicesModeGoesBackToTheLayoutAsItWas() {
    let c = LayoutWindowController.show(images: [LayoutImage(image: solid(400, 300, 0.5), scale: 1)]) { _, _ in }
    defer { c.window.close() }
    c.sidebar.picker.select(LayoutSidebar.kinds.firstIndex(of: .masonry)!, fromUser: true)
    c.sidebar.picker.select(LayoutSidebar.devicesIndex, fromUser: true)
    #expect(c.devices.on && !c.sidebar.devicesPanel.isHidden)
    #expect(c.window.minSize.height >= c.sidebar.requiredHeight - 0.5)
    c.sidebar.picker.select(LayoutSidebar.kinds.firstIndex(of: .masonry)!, fromUser: true)
    #expect(!c.devices.on && c.sidebar.devicesPanel.isHidden && c.sidebar.options.kind == .masonry && !c.tray.selectable)
}
