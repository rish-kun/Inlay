#if SNAPLINE_SELFTEST
import AppKit
import Capture
import Editor
import Imaging
import Overlay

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
            note("screen visible=\(screen.visibleFrame) scale=\(scale) appearance=\(NSApp.effectiveAppearance.name.rawValue) (editor-dark-* force darkAqua)")
            // Image sizes in pixels: small, Shottr's reference (1686x970), large, tall, wide.
            let cases: [(String, Int, Int)] = [("small", 320, 180), ("medium", 1686, 970), ("large", 3600, 2200),
                                               ("tall", 700, 2600), ("wide", 2800, 260)]
            // Plus the medium image in an editor narrowed to 640 pt with the options bar showing
            // (the view keeps its top-left and margin), and narrowed to the window's minimum width;
            // the medium image with the Arrow tool (the window grows for the options bar); and the
            // small image with Counter, a tool from the overflow, which the "…" button then shows.
            // Then the Backdrop bar (at the reference size, the minimum width and on the small
            // image), the longest options rows (Arrow, and Ruler's hint) at the minimum width, and
            // the reference image zoomed to 250% before picking Arrow (the window must not grow).
            // Then the transitions: the small image through Backdrop → Arrow → Select (hiding the
            // bar keeps the framed image's room), the reference at 250% with Arrow and then ⌘0
            // (the window takes the bar's room back), and the minimum width at 1600% (the compact
            // size and zoom readout, its slot fixed). Then the Backdrop bar widened to two rows and
            // narrowed to 600 pt while it shows (it re-flows to three; the minimum height follows).
            // Last, in the dark appearance: the reference with the toolbar, the narrow window with its
            // "…" menu open, and the Backdrop bar.
            let extra = [("narrow", 1686, 970), ("minimum", 1686, 970), ("optionsbar", 1686, 970), ("overflowtool", 320, 180),
                         ("backdrop", 1686, 970), ("backdrop-minimum", 1686, 970), ("backdrop-small", 320, 180),
                         ("arrow-minimum", 1686, 970), ("ruler-minimum", 1686, 970), ("zoomed", 1686, 970),
                         ("backdrop-select-small", 320, 180), ("zoomed-actual", 1686, 970), ("zoomed-minimum", 1686, 970),
                         ("backdrop-600", 1686, 970), ("dark-toolbar", 1686, 970), ("dark-narrow", 1686, 970), ("dark-backdrop", 1686, 970),
                         ("blur", 1686, 970), ("blur-minimum", 1686, 970)]
            let tools: [String: Tool] = ["optionsbar": .arrow, "overflowtool": .counter, "backdrop": .backdrop, "backdrop-minimum": .backdrop,
                                         "backdrop-small": .backdrop, "arrow-minimum": .arrow, "ruler-minimum": .ruler, "zoomed": .arrow,
                                         "dark-backdrop": .backdrop, "blur": .blur, "blur-minimum": .blur]
            for (name, w, h) in cases + extra {
                let img = Self.mockUI(width: w, height: h)
                let editor = coordinator!.openEditor(img, scale: scale)
                if name.hasPrefix("dark-") { editor.window?.appearance = NSAppearance(named: .darkAqua) }
                let narrow = name.hasSuffix("narrow")
                var extraNote = ""
                if narrow || name.hasSuffix("minimum"), let win = editor.window {
                    if narrow { editor.currentTool = .rectangle }
                    try? await Task.sleep(for: .milliseconds(100))
                    var f = win.frame
                    let width = narrow ? 640 : win.minSize.width
                    f.origin.x += (f.width - width) / 2
                    f.size.width = width
                    win.setFrame(f, display: true)
                }
                if name == "zoomed" || name == "zoomed-actual", let win = editor.window {
                    try? await Task.sleep(for: .milliseconds(100))
                    editor.zoomForSelfTest(2.5)
                    extraNote = String(format: " height-before-tool=%.0f", win.frame.height)
                }
                if name == "zoomed-minimum" { editor.zoomForSelfTest(16) }
                if let tool = tools[name] { editor.currentTool = tool }
                // Window heights step by step through a transition.
                let steps: [(String, @MainActor () -> Void)] = switch name {
                case "backdrop-select-small": [("backdrop", { editor.currentTool = .backdrop }), ("arrow", { editor.currentTool = .arrow }),
                                               ("select", { editor.currentTool = .crop })]
                case "zoomed-actual": [("arrow-250%", { editor.currentTool = .arrow }), ("cmd-0", { editor.actualSizeForSelfTest() })]
                case "backdrop-600":
                    [("backdrop", { editor.currentTool = .backdrop }), ("wide", { Self.setWidth(editor.window, min(1435, screen.visibleFrame.width - 40)) }),
                     ("600pt", { Self.setWidth(editor.window, 600) })]
                default: []
                }
                for (label, step) in steps {
                    step()
                    try? await Task.sleep(for: .milliseconds(300))
                    extraNote += String(format: " %@=%.0f", label, editor.window?.frame.height ?? 0)
                    if name == "backdrop-600" { extraNote += " (\(editor.backdropRowsForSelfTest) rows)" }
                }
                try? await Task.sleep(for: .milliseconds(700))
                if let win = editor.window {
                    note("editor-\(name) image=\(w)x\(h)px frame=\(win.frame) content=\(win.contentLayoutRect.size) "
                         + "onscreen=\(screen.visibleFrame.contains(win.frame)) \(editor.uxSummary)\(extraNote)")
                    if let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                        write(shot, "editor-\(name).png")
                    }
                    if narrow {
                        // The "…" menu, on its own (only our windows, never what's behind them),
                        // with its second row highlighted from the keyboard.
                        editor.pressToolOverflow()
                        editor.highlightNextOverflowRow()
                        editor.highlightNextOverflowRow()
                        try? await Task.sleep(for: .milliseconds(300))
                        if let menu = win.childWindows?.first {
                            note("overflow-menu frame=\(menu.frame)")
                            if let shot = try? await capture.captureWindow(id: CGWindowID(menu.windowNumber), ignoreShadow: false, showsCursor: false) {
                                write(shot, name == "narrow" ? "editor-overflow.png" : "editor-dark-overflow.png")
                            }
                        }
                    }
                    win.close()
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            // The post-capture card: bottom right (no selection end), then at simulated selection
            // ends near each corner and the centre of the visible frame, then tall and wide captures.
            let vf = screen.visibleFrame
            let ends: [(String, CGPoint?, Int, Int)] = [
                ("thumbnail", nil, 1686, 970),
                ("thumbnail-center", CGPoint(x: vf.midX, y: vf.midY), 1686, 970),
                ("thumbnail-topleft", CGPoint(x: vf.minX + 30, y: vf.maxY - 30), 1686, 970),
                ("thumbnail-topright", CGPoint(x: vf.maxX - 30, y: vf.maxY - 30), 1686, 970),
                ("thumbnail-bottomleft", CGPoint(x: vf.minX + 30, y: vf.minY + 30), 1686, 970),
                ("thumbnail-bottomright", CGPoint(x: vf.maxX - 30, y: vf.minY + 30), 1686, 970),
                ("thumbnail-tall", CGPoint(x: vf.midX, y: vf.midY), 700, 2600),
                ("thumbnail-wide", CGPoint(x: vf.midX, y: vf.midY), 2800, 260),
                // Shown whole, letterboxed (9 and 8 pt thick), and a sliver too thin for that (3 pt), cropped to 36 pt.
                ("thumbnail-ultrawide", CGPoint(x: vf.midX, y: vf.midY), 3000, 150),
                ("thumbnail-ultratall", CGPoint(x: vf.midX, y: vf.midY), 200, 4000),
                ("thumbnail-sliver", CGPoint(x: vf.midX, y: vf.midY), 6000, 100),
                ("thumbnail-pressed", CGPoint(x: vf.midX, y: vf.midY), 1686, 970),
                // Return and Esc claimed: the "↩ Edit" and "Close esc" legends over the row; and a button's
                // tooltip, in its own window under the card, or above a card on the screen's bottom edge.
                ("thumbnail-keyhint", CGPoint(x: vf.midX, y: vf.midY), 1686, 970),
                ("thumbnail-tooltip", CGPoint(x: vf.midX, y: vf.midY), 1686, 970),
                ("thumbnail-tooltip-corner", nil, 1686, 970),
                // A strip far wider than the sliver: the preview keeps only what the well shows.
                ("thumbnail-strip", CGPoint(x: vf.midX, y: vf.midY), 20000, 60),
            ]
            // Screenshots only: never hold the user's Return and Esc. The key-hint shot gets a grab
            // that holds nothing but reports success.
            let inertGrab = ThumbnailKeyGrab(grab: { _, _ in 1 }, release: { _ in })
            for (name, end, w, h) in ends {
                ThumbnailPanel.keyGrab = name == "thumbnail-keyhint" ? inertGrab : nil
                ThumbnailPanel.show(image: Self.mockUI(width: w, height: h), scale: scale, anchor: end, hide: .manual, fileName: { "x" },
                                    actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
                if name == "thumbnail-pressed" { ThumbnailPanel.pressForSelfTest(true) }
                if name == "thumbnail-tooltip" { ThumbnailPanel.showTipForSelfTest(3) }
                if name == "thumbnail-tooltip-corner" { ThumbnailPanel.showTipForSelfTest(4) }
                try? await Task.sleep(for: .milliseconds(350))
                guard let thumb = ThumbnailPanel.windowForSelfTest else { continue }
                let f = thumb.frame
                let onScreen = vf.contains(f) ? "inside visible frame" : "OUTSIDE visible frame"
                let pointer = end.map { f.insetBy(dx: -4, dy: -4).contains($0) ? " COVERS end point" : " clear of end point" } ?? ""
                let preview = ThumbnailPanel.previewPixelsForSelfTest.map { "\(Int($0.width))x\(Int($0.height))px" } ?? "-"
                var tipNote = ""
                if let tip = ThumbnailPanel.tipWindowForSelfTest, let well = ThumbnailPanel.wellFrameForSelfTest {
                    let wellOnScreen = well.offsetBy(dx: f.minX, dy: f.minY)
                    tipNote = " tip=\(tip.frame) \(tip.frame.intersects(wellOnScreen) ? "COVERS image" : "clear of image")"
                        + " \(vf.contains(tip.frame) ? "inside" : "OUTSIDE") visible frame"
                }
                note("\(name) image=\(w)x\(h)px end=\(end.map { "\($0)" } ?? "none") frame=\(f) \(onScreen)\(pointer) key=\(thumb.isKeyWindow) "
                     + "shown=\(ThumbnailPanel.imageFrameForSelfTest.map { "\($0)" } ?? "-") preview=\(preview) "
                     + "key-hint=\(ThumbnailPanel.keyHintShownForSelfTest)\(tipNote)")
                if let t = try? await capture.captureWindow(id: CGWindowID(thumb.windowNumber), ignoreShadow: false, showsCursor: false) {
                    note("  \(name).png \(t.width)x\(t.height)px")
                    write(t, "\(name).png")
                }
            }
            ThumbnailPanel.dismiss()
            // The selection overlay (dims, size label, loupe) over a mock image, in its own window.
            let overlay = OverlayController.mockWindow(image: Self.mockUI(width: 1686, height: 970), scale: scale, on: screen)
            try? await Task.sleep(for: .milliseconds(400))
            note("overlay frame=\(overlay.frame)")
            if let o = try? await capture.captureWindow(id: CGWindowID(overlay.windowNumber), ignoreShadow: true, showsCursor: false) { write(o, "overlay.png") }
            overlay.close()
            try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
    }

    /// Resizes `window` to `width` about its centre, keeping its height and bottom edge.
    private static func setWidth(_ window: NSWindow?, _ width: CGFloat) {
        guard let window else { return }
        window.setFrame(CGRect(x: window.frame.midX - width / 2, y: window.frame.minY, width: width, height: window.frame.height), display: true)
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
