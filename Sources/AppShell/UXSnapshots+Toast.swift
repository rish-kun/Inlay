#if SNAPLINE_SELFTEST
import AppKit
import Editor
import Pin

/// The toast's part of `make uxshots`: every kind in the light and dark appearances, each in its
/// own window shot, then together over light and dark mock content (`toasts-light.png`,
/// `toasts-dark.png`); a spinner replaced in place by its result; and a message about an editor
/// action over the editor's canvas (and under a canvas too short to spare the room). Then the
/// post-capture card and the pin in the same look (`snapCards`).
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

    /// The post-capture card and the pin, in the floating surfaces' look: one card, the same card
    /// hovered (dimmed image, Copy and Save, its pixel size), a stack of three (folded, hovered,
    /// fanned out), and a pin with its toolbar, each over a light and a dark desktop
    /// (`card-<light|dark>-<scene>.png`, `pin-<light|dark>.png`). The card is dark in both; its
    /// shadows and the pin follow the appearance.
    func snapCards(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let vf = screen.visibleFrame, scale = screen.backingScaleFactor
        // Clear of the pointer, so where it rests doesn't hover a card or fan the stack.
        let pointer = NSEvent.mouseLocation
        let anchor = CGPoint(x: pointer.x < vf.midX ? vf.maxX - 360 : vf.minX + 360, y: vf.minY + vf.height * 0.35)
        // Oldest first; a single card shows the last.
        let images = [Self.mockUI(width: 1200, height: 1400), Self.mockUI(width: 2400, height: 900), Self.mockUI(width: 1686, height: 970)]
        let actions = ThumbnailActions(edit: {}, copy: {}, save: {}, close: {})
        let saved = NSApp.appearance
        ThumbnailPanel.keyGrab = nil   // never hold the user's Return and Esc
        ThumbnailPanel.inertForSelfTest = true
        defer { ThumbnailPanel.inertForSelfTest = false }
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let dark = mode == "dark"
            NSApp.appearance = NSAppearance(named: appearance)
            for scene in ["single", "hover", "stack", "stack-hover", "stack-fanned"] {
                ThumbnailPanel.dismiss()
                for image in images.suffix(scene.hasPrefix("stack") ? 3 : 1) {
                    ThumbnailPanel.show(image: image, scale: scale, anchor: anchor, hide: .manual, stacks: true, fileName: { "x" }, actions: actions)
                    try? await Task.sleep(for: .milliseconds(150))
                }
                ThumbnailPanel.hoverForSelfTest(scene.hasSuffix("hover"))
                if scene == "stack-fanned" { ThumbnailPanel.expandForSelfTest(true) }
                try? await Task.sleep(for: .milliseconds(700))
                var shots: [(image: CGImage, frame: CGRect)] = []
                for s in ThumbnailPanel.stackForSelfTest where s.window.isVisible && s.window.alphaValue > 0 {
                    if let shot = try? await capture.captureWindow(id: CGWindowID(s.window.windowNumber), ignoreShadow: false, showsCursor: false) {
                        shots.append((shot, s.window.frame))
                        note("  window \(s.window.frame) shot=\(shot.width)x\(shot.height)px")
                    }
                }
                guard !shots.isEmpty else { note("card-\(mode)-\(scene) NO WINDOWS"); continue }
                let all = shots.reduce(CGRect.null) { $0.union($1.frame) }.insetBy(dx: -16, dy: -16).integral
                let cards = ThumbnailPanel.stackForSelfTest.map(\.card)
                note("card-\(mode)-\(scene) cards=\(cards.count) front=\(cards.last.map { "\($0)" } ?? "-") "
                     + "inside=\(cards.allSatisfy { vf.contains($0) }) \(ThumbnailPanel.stackDebugForSelfTest)")
                write(Self.compose(size: all.size, scale: scale) { c in
                    Self.desktop(c, CGRect(origin: .zero, size: all.size), dark: dark)
                    for s in shots { c.draw(s.image, in: s.frame.offsetBy(dx: -all.minX, dy: -all.minY)) }   // oldest (back) first
                }, "card-\(mode)-\(scene).png")
            }
            ThumbnailPanel.dismiss()
            // A pin, hovered: its toolbar and zoom label on toast-style surfaces, its rounded hairline frame.
            let pin = PinManager.shared.pin(Self.mockUI(width: 1000, height: 640), scale: scale,
                                            at: CGRect(x: vf.midX - 250, y: vf.midY - 160, width: 500, height: 320),
                                            actions: PinActions(edit: { _, _ in }, fileName: { "x" }))
            pin.hoverForSelfTest()
            try? await Task.sleep(for: .milliseconds(500))
            if let win = pin.window,
               let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: false, showsCursor: false) {
                let size = CGSize(width: CGFloat(shot.width) / scale + 64, height: CGFloat(shot.height) / scale + 64)
                note("pin-\(mode) frame=\(win.frame)")
                write(Self.compose(size: size, scale: scale) { c in
                    Self.desktop(c, CGRect(origin: .zero, size: size), dark: dark)
                    c.draw(shot, in: CGRect(x: 32, y: 32, width: size.width - 64, height: size.height - 64))
                }, "pin-\(mode).png")
            }
            pin.close()
            try? await Task.sleep(for: .milliseconds(200))
        }
        NSApp.appearance = saved
    }

    /// A plain desktop to set floating things on: light grey or near-black, with faint lines of text.
    private static func desktop(_ c: CGContext, _ r: CGRect, dark: Bool) {
        c.setFillColor(dark ? CGColor(srgbRed: 0.1, green: 0.105, blue: 0.125, alpha: 1) : CGColor(srgbRed: 0.93, green: 0.935, blue: 0.945, alpha: 1))
        c.fill(r)
        c.setFillColor(dark ? CGColor(srgbRed: 0.2, green: 0.21, blue: 0.25, alpha: 1) : CGColor(srgbRed: 0.84, green: 0.85, blue: 0.87, alpha: 1))
        var y = r.maxY - 24, i = 0
        while y > r.minY + 12 {
            c.fill(CGRect(x: r.minX + 24, y: y, width: (r.width - 48) * [0.92, 0.75, 0.84, 0.6, 0.88][i % 5], height: 5))
            y -= 15; i += 1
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
