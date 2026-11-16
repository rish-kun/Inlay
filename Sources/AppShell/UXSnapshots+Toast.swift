#if SNAPLINE_SELFTEST
import AppKit
import Editor

/// The toast's part of `make uxshots`: every kind in the light and dark appearances, each in its
/// own window shot, then together over light and dark mock content (`toasts-light.png`,
/// `toasts-dark.png`); a spinner replaced in place by its result; and a message about an editor
/// action over the editor's canvas (and under a canvas too short to spare the room).
extension AppDelegate {
    func snapToasts(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let samples: [(name: String, text: String, kind: Toast.Kind?, swatch: NSColor?)] = [
            ("copied", "Copied", nil, nil),
            ("color", "Copied #2E5BF0", nil, NSColor(srgbRed: 0x2E / 255.0, green: 0x5B / 255.0, blue: 0xF0 / 255.0, alpha: 1)),
            ("progress", "Recognizing text…", .progress, nil),
            ("info", "No text found", nil, nil),
            ("warning", "Save folder unavailable — image copied instead", nil, nil),
            ("error", "Couldn't save the image", nil, nil),
            ("long", "Copied QR code: https://example.com/mock/a-long-address-that-keeps-going/and-going/until-it-has-to-wrap-onto-a-second-line-and-then-be-cut", nil, nil),
        ]
        let vf = screen.visibleFrame
        func shoot(_ name: String) async -> CGImage? {
            try? await Task.sleep(for: .milliseconds(450))
            guard let win = Toast.windowForSelfTest, let pill = Toast.pillFrameForSelfTest else { return nil }
            note("\(name) pill=\(pill) \(vf.contains(pill) ? "inside" : "OUTSIDE") visible frame key=\(win.isKeyWindow)")
            guard let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: false, showsCursor: false) else { return nil }
            write(shot, "\(name).png")
            return shot
        }
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            Toast.appearanceForSelfTest = NSAppearance(named: appearance)
            var shots: [CGImage] = []
            for s in samples {
                Toast.hideNow()
                Toast.show(s.text, kind: s.kind, swatch: s.swatch)
                if let shot = await shoot("toast-\(mode)-\(s.name)") { shots.append(shot) }
            }
            // The spinner, then its result in the same pill.
            Toast.hideNow()
            Toast.show("Recognizing text…", kind: .progress)
            try? await Task.sleep(for: .milliseconds(300))
            Toast.show("Copied text (3 lines)")
            if let shot = await shoot("toast-\(mode)-replaced") { shots.append(shot) }
            write(Self.toastSheet(shots, scale: screen.backingScaleFactor), "toasts-\(mode).png")
        }
        Toast.hideNow()
        Toast.appearanceForSelfTest = nil

        // Over the editor: the reference image (light, dark), and the small one.
        for (name, w, h, appearance) in [("toast-editor-light", 1686, 970, NSAppearance.Name.aqua), ("toast-editor-dark", 1686, 970, .darkAqua),
                                         ("toast-editor-small", 320, 180, .aqua)] {
            let editor = coordinator!.openEditor(Self.mockUI(width: w, height: h), scale: screen.backingScaleFactor)
            editor.window?.appearance = NSAppearance(named: appearance)
            try? await Task.sleep(for: .milliseconds(500))
            Toast.anchorForSelfTest(editor.window)
            Toast.show("Copied #FFD23F", swatch: NSColor(srgbRed: 1, green: 0xD2 / 255.0, blue: 0x3F / 255.0, alpha: 1))
            try? await Task.sleep(for: .milliseconds(450))
            if let win = editor.window, let toast = Toast.windowForSelfTest, let pill = Toast.pillFrameForSelfTest,
               let under = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false),
               let over = try? await capture.captureWindow(id: CGWindowID(toast.windowNumber), ignoreShadow: false, showsCursor: false) {
                note("\(name) editor=\(win.frame) key=\(win.isKeyWindow) pill=\(pill) \(vf.contains(pill) ? "inside" : "OUTSIDE") visible frame")
                let all = win.frame.union(toast.frame)
                write(Self.compose(size: all.size, scale: screen.backingScaleFactor) { c in
                    c.draw(under, in: win.frame.offsetBy(dx: -all.minX, dy: -all.minY))
                    c.draw(over, in: toast.frame.offsetBy(dx: -all.minX, dy: -all.minY))
                }, "\(name).png")
            }
            Toast.hideNow()
            Toast.anchorForSelfTest(nil)
            editor.window?.close()
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// `shots` (toast windows) in a column, twice: over a light mock page and over a dark one.
    private static func toastSheet(_ shots: [CGImage], scale: CGFloat) -> CGImage {
        let row: CGFloat = 72, column: CGFloat = 520, size = CGSize(width: 2 * column, height: row * CGFloat(shots.count) + 24)
        return compose(size: size, scale: scale) { c in
            c.draw(mockUI(width: Int(column * 2), height: Int(size.height * 2)), in: CGRect(x: 0, y: 0, width: column, height: size.height))
            // The dark page: the same lines of text, light on dark.
            c.setFillColor(CGColor(srgbRed: 0.1, green: 0.105, blue: 0.125, alpha: 1))
            c.fill(CGRect(x: column, y: 0, width: column, height: size.height))
            c.setFillColor(CGColor(srgbRed: 0.27, green: 0.29, blue: 0.35, alpha: 1))
            var y = size.height - 30
            var i = 0
            while y > 20 {
                c.fill(CGRect(x: column + 30, y: y, width: (column - 60) * [0.92, 0.75, 0.84, 0.6, 0.88][i % 5], height: 6))
                y -= 16; i += 1
            }
            for (i, shot) in shots.enumerated() {
                let s = CGSize(width: CGFloat(shot.width) / scale, height: CGFloat(shot.height) / scale)
                let midY = size.height - 12 - row * (CGFloat(i) + 0.5)
                for midX in [column * 0.58, column * 1.5] {
                    c.draw(shot, in: CGRect(x: (midX - s.width / 2).rounded(), y: (midY - s.height / 2).rounded(), width: s.width, height: s.height))
                }
            }
        }
    }

    /// An image of `size` points at `scale`, drawn by `draw` in points (y up).
    private static func compose(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), bitsPerComponent: 8,
                          bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: scale, y: scale)
        draw(c)
        return c.makeImage()!
    }
}
#endif
