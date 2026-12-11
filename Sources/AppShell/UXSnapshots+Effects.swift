#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor

/// `make uxshots ONLY=effects`: the Effects tool in the editor, light and dark (empty, a stack of
/// three with Dither picked, its Add menu, the minimum width), and each effect alone on a drawn
/// meadow and on the mock screenshot, side by side, for judging the effects themselves.
extension AppDelegate {
    func snapEffects(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let scale = screen.backingScaleFactor
        let meadow = Self.mockMeadow(width: 1600, height: 1000)
        let ui = Self.mockUI(width: 1686, height: 970)

        // Each effect alone, at its defaults (a few turned up so they read at this size).
        for (name, picture) in [("meadow", meadow), ("ui", ui)] {
            var tiles: [CGImage] = []
            for kind in ImageEffect.Kind.allCases {
                var e = ImageEffect(kind, id: UUID(uuidString: "6F1C1A52-3D7B-4B8E-9A55-0C1F7A9B0001")!)
                if kind == .motionBlur { e.set(.amount, 24); e.set(.angle, 20) }
                if kind == .dither { e.palette = .color }
                if let out = EffectRenderer.apply([e], to: picture, scale: 2) { tiles.append(out) }
            }
            if let grid = Self.gallery([picture] + tiles, columns: 4, labels: ["Original"] + ImageEffect.Kind.allCases.map(\.title)) {
                write(grid, "effects-gallery-\(name).png")
            }
        }
        for palette in ImageEffect.Palette.allCases {
            var e = ImageEffect(.dither)
            e.palette = palette
            e.set(.size, 2)
            if let out = EffectRenderer.apply([e], to: meadow, scale: 1) { write(out, "effects-dither-\(palette.rawValue).png") }
        }

        func stack() -> [ImageEffect] {
            var blur = ImageEffect(.motionBlur)
            blur.set(.amount, 8)
            blur.set(.angle, 15)
            var grain = ImageEffect(.grain)
            grain.set(.amount, 35)
            var dither = ImageEffect(.dither)
            dither.palette = .color
            return [blur, grain, dither]
        }

        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for shot in ["empty", "stack", "add", "minimum"] {
                let editor = coordinator!.openEditor(shot == "empty" || shot == "add" ? ui : meadow, scale: scale)
                editor.window?.appearance = NSAppearance(named: appearance)
                if shot == "stack" || shot == "minimum" { editor.scriptSetEffects(stack()) }
                editor.currentTool = .effects
                if shot == "minimum", let win = editor.window {
                    try? await Task.sleep(for: .milliseconds(100))
                    var f = win.frame
                    f.origin.x += (f.width - win.minSize.width) / 2
                    f.size.width = win.minSize.width
                    win.setFrame(f, display: true)
                }
                for _ in 0..<200 where editor.effectsBusyForSelfTest { try? await Task.sleep(for: .milliseconds(20)) }
                try? await Task.sleep(for: .milliseconds(600))
                guard let win = editor.window else { continue }
                note("effects-\(mode)-\(shot) frame=\(win.frame) \(editor.effectsBarSummaryForSelfTest) \(editor.uxSummary)")
                if let img = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                    write(img, "effects-\(mode)-\(shot).png")
                }
                if shot == "add" {
                    // The Add menu, drawn from its own view (a child window's capture comes back as the whole group).
                    editor.showEffectsAddMenuForSelfTest()
                    try? await Task.sleep(for: .milliseconds(400))
                    if let menu = win.childWindows?.first, let view = menu.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                        view.cacheDisplay(in: view.bounds, to: rep)
                        if let img = rep.cgImage { write(img, "effects-\(mode)-add-menu.png") }
                        note("  add-menu frame=\(menu.frame) inside-window=\(win.frame.contains(menu.frame))")
                    }
                }
                if shot == "stack", let out = editor.exportImage() { write(out, "effects-\(mode)-export.png") }
                win.close()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    /// `images` in a grid of `columns`, each scaled to one tile size with its label under it.
    static func gallery(_ images: [CGImage], columns: Int, labels: [String]) -> CGImage? {
        guard let first = images.first else { return nil }
        let tileW = 560, tileH = Int(Double(tileW) * Double(first.height) / Double(first.width)), gap = 16, label = 28
        let rows = (images.count + columns - 1) / columns
        let w = columns * tileW + (columns + 1) * gap, h = rows * (tileH + label) + (rows + 1) * gap
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 0.93, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for (i, img) in images.enumerated() {
            let c = i % columns, r = i / columns
            let x = gap + c * (tileW + gap), top = h - gap - r * (tileH + label + gap)
            ctx.draw(img, in: CGRect(x: x, y: top - tileH, width: tileW, height: tileH))
            let text = i < labels.count ? labels[i] : ""
            (text as NSString).draw(at: NSPoint(x: x, y: top - tileH - label + 6),
                                    withAttributes: [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor(white: 0.2, alpha: 1)])
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    /// A drawn meadow (sky, sun, hills, a path, flowers), for judging effects on something photographic.
    static func mockMeadow(width w: Int, height h: Int) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let W = CGFloat(w), H = CGFloat(h)
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        func gradient(_ a: CGColor, _ b: CGColor, from p: CGPoint, to q: CGPoint) {
            ctx.drawLinearGradient(CGGradient(colorsSpace: space, colors: [a, b] as CFArray, locations: [0, 1])!, start: p, end: q, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // Sky: deep blue at the top to a warm haze at the horizon (y up).
        gradient(rgb(0.30, 0.52, 0.86), rgb(0.98, 0.86, 0.70), from: CGPoint(x: 0, y: H), to: CGPoint(x: 0, y: H * 0.45))
        // Sun with a soft glow.
        let sun = CGPoint(x: W * 0.72, y: H * 0.66)
        ctx.drawRadialGradient(CGGradient(colorsSpace: space, colors: [rgb(1, 0.96, 0.82), CGColor(srgbRed: 1, green: 0.85, blue: 0.6, alpha: 0)] as CFArray, locations: [0, 1])!,
                               startCenter: sun, startRadius: 0, endCenter: sun, endRadius: H * 0.32, options: [])
        ctx.setFillColor(rgb(1, 0.97, 0.88))
        ctx.fillEllipse(in: CGRect(x: sun.x - H * 0.06, y: sun.y - H * 0.06, width: H * 0.12, height: H * 0.12))
        // Clouds.
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        for (x, y, s) in [(0.18, 0.82, 1.0), (0.28, 0.84, 0.7), (0.5, 0.78, 0.8), (0.58, 0.8, 0.55)] as [(CGFloat, CGFloat, CGFloat)] {
            ctx.fillEllipse(in: CGRect(x: W * x, y: H * y, width: W * 0.12 * s, height: H * 0.06 * s))
        }
        // Far hills, then near ones.
        func hill(_ color: CGColor, base: CGFloat, amp: CGFloat, phase: CGFloat, waves: CGFloat) {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0, y: 0))
            for i in 0...64 {
                let x = W * CGFloat(i) / 64
                p.addLine(to: CGPoint(x: x, y: H * (base + amp * sin(CGFloat(i) / 64 * .pi * waves + phase))))
            }
            p.addLine(to: CGPoint(x: W, y: 0))
            p.closeSubpath()
            ctx.addPath(p)
            ctx.setFillColor(color)
            ctx.fillPath()
        }
        hill(rgb(0.45, 0.62, 0.58), base: 0.46, amp: 0.04, phase: 0.6, waves: 2.2)
        hill(rgb(0.42, 0.66, 0.36), base: 0.38, amp: 0.05, phase: 2.0, waves: 1.6)
        hill(rgb(0.36, 0.60, 0.26), base: 0.26, amp: 0.04, phase: 0.2, waves: 1.2)
        // A path winding down.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: W * 0.42, y: 0))
        path.addCurve(to: CGPoint(x: W * 0.55, y: H * 0.36), control1: CGPoint(x: W * 0.30, y: H * 0.15), control2: CGPoint(x: W * 0.62, y: H * 0.22))
        path.addLine(to: CGPoint(x: W * 0.565, y: H * 0.36))
        path.addCurve(to: CGPoint(x: W * 0.60, y: 0), control1: CGPoint(x: W * 0.70, y: H * 0.22), control2: CGPoint(x: W * 0.45, y: H * 0.15))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.setFillColor(rgb(0.86, 0.76, 0.58))
        ctx.fillPath()
        // Flowers in the foreground, from a fixed sequence (no randomness: the shots compare run to run).
        var seed: UInt32 = 12345
        func next() -> CGFloat { seed = seed &* 1_664_525 &+ 1_013_904_223; return CGFloat(seed >> 8) / CGFloat(1 << 24) }
        let petals = [rgb(0.98, 0.84, 0.25), rgb(0.95, 0.45, 0.55), rgb(1, 1, 1), rgb(0.62, 0.48, 0.92)]
        for _ in 0..<260 {
            let x = next() * W, y = next() * H * 0.24, r = 3 + next() * 6 * (1 - y / (H * 0.24))
            ctx.setFillColor(petals[Int(next() * 4) % 4])
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
        return ctx.makeImage()!
    }
}
#endif
