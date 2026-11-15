#if SNAPLINE_SELFTEST
import AppKit
import Capture
import Editor
import Imaging

/// `--ux-snapshots` (`make uxshots`): UI screenshots for review, built only from drawn mock
/// images so no real screen content ever lands in them. Writes PNGs and a `ux.txt` report of
/// window frames into `<build folder>/ux/`.
extension AppDelegate {
    func runUXSnapshots() {
        let dir = Self.buildDir.appending(path: "ux")
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var report: [String] = []
        func note(_ s: String) { report.append(s); print(s) }
        func write(_ img: CGImage, _ name: String) {
            if let d = try? ImageEncoder.encode(img, as: .png, downscaleTo1x: false, scale: 1) {
                try? d.write(to: dir.appending(path: name))
            }
        }
        Task {
            await capture.warmUp()
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
            let scale = screen.backingScaleFactor
            note("screen visible=\(screen.visibleFrame) scale=\(scale)")
            // Image sizes in pixels: small, Shottr's reference (1686x970), large, tall, wide.
            let cases: [(String, Int, Int)] = [("small", 320, 180), ("medium", 1686, 970), ("large", 3600, 2200),
                                               ("tall", 700, 2600), ("wide", 2800, 260)]
            // Plus the medium image in an editor narrowed to 640 pt, with the options bar showing.
            for (name, w, h) in cases + [("narrow", 1686, 970)] {
                let img = Self.mockUI(width: w, height: h)
                let editor = coordinator!.openEditor(img, scale: scale)
                if name == "narrow", let win = editor.window {
                    editor.currentTool = .rectangle
                    var f = win.frame
                    f.origin.x += (f.width - 640) / 2
                    f.size.width = 640
                    win.setFrame(f, display: true)
                }
                try? await Task.sleep(for: .milliseconds(700))
                if let win = editor.window {
                    note("editor-\(name) image=\(w)x\(h)px frame=\(win.frame) content=\(win.contentLayoutRect.size) "
                         + "onscreen=\(screen.visibleFrame.contains(win.frame)) \(editor.uxSummary)")
                    if let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true) {
                        write(shot, "editor-\(name).png")
                    }
                    if name == "narrow" {
                        // The "…" menu, on its own (only our windows, never what's behind them).
                        editor.pressToolOverflow()
                        try? await Task.sleep(for: .milliseconds(300))
                        if let menu = win.childWindows?.first {
                            note("overflow-menu frame=\(menu.frame)")
                            if let shot = try? await capture.captureWindow(id: CGWindowID(menu.windowNumber), ignoreShadow: false) {
                                write(shot, "editor-overflow.png")
                            }
                        }
                    }
                    win.close()
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            // The post-capture thumbnail, on its own.
            let img = Self.mockUI(width: 1686, height: 970)
            ThumbnailPanel.show(image: img, scale: scale, hide: .manual, fileName: { "x" },
                                actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
            try? await Task.sleep(for: .milliseconds(500))
            if let thumb = NSApp.windows.first(where: { $0.isVisible && $0 is NSPanel && $0.level == .floating }) {
                note("thumbnail frame=\(thumb.frame) mouse=\(NSEvent.mouseLocation)")
                if let t = try? await capture.captureWindow(id: CGWindowID(thumb.windowNumber), ignoreShadow: false) {
                    write(t, "thumbnail.png")
                }
            }
            ThumbnailPanel.dismiss()
            try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
    }

    /// A made-up app window (sidebar, title, text lines, a card, buttons) at any size.
    static func mockUI(width: Int, height: Int) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ r: CGRect, _ hex: UInt32, radius: CGFloat = 0) {
            c.setFillColor(CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1))
            c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); c.fillPath()
        }
        let W = CGFloat(width), H = CGFloat(height), u = max(4, min(W, H) / 40)
        fill(CGRect(x: 0, y: 0, width: W, height: H), 0xF4F5F7)
        let side = min(W * 0.22, 26 * u)
        fill(CGRect(x: 0, y: 0, width: side, height: H), 0x22263A)
        var y = H - 3 * u
        while y > u { fill(CGRect(x: u, y: y, width: side - 2 * u, height: u * 0.7), 0x4A5070, radius: u * 0.3); y -= 2 * u }
        fill(CGRect(x: side + 2 * u, y: H - 4 * u, width: min(W * 0.4, 30 * u), height: 1.6 * u), 0x1E1E2E, radius: u * 0.4)
        y = H - 7 * u
        var i = 0
        while y > 8 * u {
            let len = (W - side - 4 * u) * [0.92, 0.75, 0.84, 0.6, 0.88][i % 5]
            fill(CGRect(x: side + 2 * u, y: y, width: len, height: 0.7 * u), 0xB7BCC8, radius: u * 0.3)
            y -= 1.6 * u; i += 1
        }
        fill(CGRect(x: side + 2 * u, y: 2 * u, width: min(W * 0.3, 20 * u), height: 4 * u), 0x2E5BF0, radius: u)
        fill(CGRect(x: W - min(W * 0.3, 20 * u) - 2 * u, y: 2 * u, width: min(W * 0.3, 20 * u), height: 4 * u), 0xFFD23F, radius: u)
        return c.makeImage()!
    }
}
#endif
