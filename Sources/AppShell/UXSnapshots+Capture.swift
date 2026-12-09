#if SNAPLINE_SELFTEST
import AppKit
import Overlay

/// The capture UI's part of `make uxshots` (`ONLY=capture` for just these), from drawn mock screens
/// only: the all-in-one mode bar in the light and dark appearances over a very light and a very
/// dark screen (one shot with a button hovered, one with the timer set and Previous offered), the
/// crosshair lines and the size pill over both, and the countdown on both, light and dark.
extension AppDelegate {
    func snapCapture(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let scale = screen.backingScaleFactor
        let screens = [("white", Self.mockScreen(dark: false)), ("black", Self.mockScreen(dark: true))]
        func shoot(_ window: NSWindow, _ name: String) async -> CGImage? {
            try? await Task.sleep(for: .milliseconds(400))
            guard let shot = try? await capture.captureWindow(id: CGWindowID(window.windowNumber), ignoreShadow: true, showsCursor: false) else {
                note("\(name) FAILED to capture its window")
                return nil
            }
            note("\(name) \(shot.width)x\(shot.height)px")
            write(shot, name)
            return shot
        }
        for (ground, image) in screens {
            for dark in [false, true] {
                let look = dark ? "dark" : "light"
                // Idle, Area chosen, the pointer over Window's button.
                var w = OverlayController.mockWindow(image: image, scale: scale, on: screen, scene: .idle,
                                                     bar: ModeBarState(mode: .area, timer: .off, canRecall: false), hovered: .mode(.window), dark: dark)
                _ = await shoot(w, "modebar-\(look)-on-\(ground).png")
                w.close()
                // Window mode with a 5 s timer, Previous offered.
                w = OverlayController.mockWindow(image: image, scale: scale, on: screen, scene: .window,
                                                 bar: ModeBarState(mode: .window, timer: .five, canRecall: true), dark: dark)
                _ = await shoot(w, "modebar-timer-\(look)-on-\(ground).png")
                w.close()
            }
            // The crosshair lines before a drag, and the size pill during one (in the system's appearance and dark).
            var w = OverlayController.mockWindow(image: image, scale: scale, on: screen, scene: .idle, crosshair: true)
            _ = await shoot(w, "crosshair-on-\(ground).png")
            w.close()
            for dark in [false, true] {
                w = OverlayController.mockWindow(image: image, scale: scale, on: screen, scene: .drag, dark: dark, crosshair: true)
                _ = await shoot(w, "sizepill-\(dark ? "dark" : "light")-on-\(ground).png")
                w.close()
            }
        }
        // The countdown: its panel shot (with its own shadows), laid over each mock screen.
        for dark in [false, true] {
            let panel = CountdownHUD.mockPanel(showing: 3, of: 5, dark: dark)
            let vf = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: vf.midX - panel.frame.width / 2, y: vf.midY - panel.frame.height / 2))
            panel.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(450))
            let look = dark ? "dark" : "light"
            if let shot = try? await capture.captureWindow(id: CGWindowID(panel.windowNumber), ignoreShadow: false, showsCursor: false) {
                for (ground, image) in screens {
                    if let out = Self.centred(shot, over: image) {
                        note("countdown-\(look)-on-\(ground).png")
                        write(out, "countdown-\(look)-on-\(ground).png")
                    }
                }
            } else {
                note("countdown-\(look) FAILED to capture its panel")
            }
            panel.orderOut(nil)
        }
    }

    /// A made-up screen 1686×970 px: a document page (near-white, the hardest ground for a light
    /// surface) or a dark code editor (near-black, the hardest for a dark one), with a window edge.
    static func mockScreen(dark: Bool) -> CGImage {
        let W = 1686, H = 970
        let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ r: CGRect, _ hex: UInt32, radius: CGFloat = 0) {
            c.setFillColor(CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1))
            c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); c.fillPath()
        }
        fill(CGRect(x: 0, y: 0, width: W, height: H), dark ? 0x0D0E12 : 0xFFFFFF)
        fill(CGRect(x: 0, y: H - 56, width: W, height: 56), dark ? 0x17181D : 0xF7F7F8)
        let ink: [UInt32] = dark ? [0x6E7BF2, 0xC792EA, 0x8B93A6, 0x89DDFF] : [0xD9DCE3, 0xC9CDD6, 0xE3E5EA, 0xCDD1D9]
        var y = H - 120, i = 0
        while y > 40 {
            let indent = dark ? CGFloat([0, 40, 80, 40][i % 4]) : 0
            let len = CGFloat(W - 380) * [0.9, 0.62, 0.78, 0.45, 0.84][i % 5]
            fill(CGRect(x: 180 + indent, y: CGFloat(y), width: len - indent, height: 14), ink[i % ink.count], radius: 4)
            y -= 34; i += 1
        }
        fill(CGRect(x: 0, y: 0, width: 140, height: H - 56), dark ? 0x121318 : 0xFBFBFC)
        return c.makeImage()!
    }

    /// `top` centred over `ground` (both in pixels), as one image the size of `ground`.
    static func centred(_ top: CGImage, over ground: CGImage) -> CGImage? {
        guard let c = CGContext(data: nil, width: ground.width, height: ground.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(ground, in: CGRect(x: 0, y: 0, width: ground.width, height: ground.height))
        c.draw(top, in: CGRect(x: (ground.width - top.width) / 2, y: (ground.height - top.height) / 2, width: top.width, height: top.height))
        return c.makeImage()
    }
}
#endif
