#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor
import Imaging

/// `make uxshots ONLY=devices`: the Backdrop tool with a device (a laptop in light, a phone in dark
/// with an annotation breaking out past its screen), their exports, and the multi-device scenes on
/// drawn screenshots.
extension AppDelegate {
    func snapDevices(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let scale = screen.backingScaleFactor
        let wide = Self.mockUI(width: 1512, height: 982)
        let tall = Self.mockPhone(width: 1179, height: 2556)

        for (mode, appearance, picture, device) in [("light", NSAppearance.Name.aqua, wide, DeviceFrame(.laptop)),
                                                    ("dark", .darkAqua, tall, DeviceFrame(.phone, finish: .black))] {
            let editor = coordinator!.openEditor(picture, scale: mode == "dark" ? 3 : scale)
            editor.window?.appearance = NSAppearance(named: appearance)
            editor.currentTool = .backdrop
            var b = editor.editorDocument.backdrop ?? .default
            b.fill = Backdrop.gradientPresets[mode == "dark" ? 10 : 5]
            b.device = device
            b.padding = 64
            editor.apply(.backdrop(old: editor.editorDocument.backdrop, new: b))
            if mode == "dark" {
                // A card lifted past the screen's right edge: it draws over the phone.
                editor.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: 760, y: 1100, width: 620, height: 260)),
                                             style: .init(color: .palette[0], sizeStep: 3, line: .solid, fill: .opaque))))
            }
            try? await Task.sleep(for: .milliseconds(700))
            guard let win = editor.window else { continue }
            note("devices-\(mode) frame=\(win.frame) backdrop=\(String(describing: editor.editorDocument.backdrop?.device)) \(editor.uxSummary)")
            if let img = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                write(img, "devices-editor-\(mode).png")
            }
            if let out = editor.exportImage() { write(out, "devices-export-\(mode).png") }
            win.close()
            try? await Task.sleep(for: .milliseconds(200))
        }

        typealias Shot = DeviceScene.Shot
        let scenes: [(String, DeviceScene)] = [
            ("laptop-phone", DeviceScene(shots: [Shot(image: wide, device: DeviceFrame(.laptop)), Shot(image: tall, device: DeviceFrame(.phone))])),
            ("laptop-tablet-phone", DeviceScene(shots: [Shot(image: wide, device: DeviceFrame(.laptop, finish: .black)), Shot(image: wide, device: DeviceFrame(.tablet, finish: .black)),
                                                         Shot(image: tall, device: DeviceFrame(.phone, finish: .black))], background: .fill(Backdrop.gradientPresets[10]))),
            ("staircase", DeviceScene(shots: [Shot(image: tall, device: DeviceFrame(.phone)), Shot(image: tall, device: DeviceFrame(.phone, finish: .black)),
                                              Shot(image: tall, device: DeviceFrame(.phone))], preset: .staircase, background: .fill(Backdrop.gradientPresets[2]))),
            ("rise", DeviceScene(shots: [Shot(image: tall, device: DeviceFrame(.phone, finish: .black), pose: .init(tilt: -8))], preset: .rise,
                                 background: .fill(Backdrop.gradientPresets[0]))),
            ("perspective", DeviceScene(shots: [Shot(image: wide, device: DeviceFrame(.laptop), pose: .init(perspective: .left)),
                                                Shot(image: tall, device: DeviceFrame(.phone), pose: .init(tilt: 6, perspective: .right))],
                                        background: .fill(Backdrop.gradientPresets[8]))),
            ("display-browser", DeviceScene(shots: [Shot(image: wide, device: DeviceFrame(.display)), Shot(image: wide, device: DeviceFrame(.browser, finish: .black))],
                                            preset: .sideBySide, background: .fill(Backdrop.solidPresets[1]))),
        ]
        for (name, scene) in scenes {
            let start = Date()
            guard let (image, layout) = scene.render() else { note("devices-scene-\(name) FAILED"); continue }
            note("devices-scene-\(name) \(image.width)x\(image.height) \(Int(Date().timeIntervalSince(start) * 1000))ms "
                 + layout.placements.map { "\($0.device.kind.rawValue)@\($0.screenBounds.integral)" }.joined(separator: " "))
            write(image, "devices-scene-\(name).png")
        }
    }

    /// A drawn phone screen: a status bar, a large title, a search field and a list of cards.
    static func mockPhone(width w: Int, height h: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        func rgb(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: a)
        }
        func round(_ r: CGRect, _ radius: CGFloat, _ c: CGColor) {
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.setFillColor(c)
            ctx.fillPath()
        }
        ctx.setFillColor(rgb(0xF2F2F7))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let ink = rgb(0x1C1C1E), grey = rgb(0x8E8E93, 0.55)
        round(CGRect(x: 100, y: 64, width: 130, height: 40), 12, ink)
        round(CGRect(x: 930, y: 66, width: 150, height: 36), 12, ink)
        round(CGRect(x: 60, y: 300, width: 560, height: 96), 20, ink)
        round(CGRect(x: 60, y: 440, width: 1059, height: 110), 30, rgb(0xE3E3E8))
        let accents: [UInt32] = [0x0A84FF, 0xFF6B5E, 0x34C759, 0xAF52DE, 0xFF9F0A]
        for (i, a) in accents.enumerated() {
            let r = CGRect(x: 60, y: 610 + CGFloat(i) * 360, width: 1059, height: 320)
            round(r, 44, rgb(0xFFFFFF))
            round(CGRect(x: r.minX + 40, y: r.minY + 40, width: 240, height: 240), 52, rgb(a))
            round(CGRect(x: r.minX + 320, y: r.minY + 72, width: 520, height: 48), 14, ink)
            round(CGRect(x: r.minX + 320, y: r.minY + 156, width: 640, height: 34), 12, grey)
            round(CGRect(x: r.minX + 320, y: r.minY + 214, width: 420, height: 34), 12, grey)
        }
        round(CGRect(x: 390, y: 2496, width: 400, height: 14), 7, ink)
        return ctx.makeImage()!
    }
}
#endif
