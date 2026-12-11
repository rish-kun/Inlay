#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor
import Imaging
import Layouts

/// Layouts' part of `make uxshots` (`ONLY=layout` takes just these): the layout window in the light
/// and dark appearances (masonry on a gradient, a stack, a transparent grid, Devices mode with a
/// laptop and phone, then a staircase of phones with the second selected, the empty window and
/// its Add popover), the Combine… pill beside a fanned-out card stack, and a finished collage of
/// five drawn posts (`sample-collage.png`). Everything is drawn mock content.
extension AppDelegate {
    func snapLayouts(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let scale = screen.backingScaleFactor
        let posts = Self.mockPosts().map { LayoutImage(image: $0, scale: 2) }

        // The finished collage, as `inlay layout --kind masonry --background monterey` makes it.
        var collage = LayoutOptions(kind: .masonry, columns: 3, gap: 28, padding: 64, cornerRadius: 16, shadow: 0.35,
                                    background: .fill(Backdrop.gradientPresets[2]))
        if let r = LayoutRenderer.render(posts, options: collage) {
            note("sample-collage \(r.image.width)x\(r.image.height)px scale=\(r.plan.scale) tiles=\(r.plan.tiles.map(\.frame))")
            write(r.image, "sample-collage.png")
        }
        collage.kind = .stack
        collage.rotation = 5
        collage.aspect = .sixteenNine
        if let r = LayoutRenderer.render(Array(posts.prefix(3)), options: collage) { write(r.image, "sample-stack.png") }

        func shoot(_ c: LayoutWindowController, _ name: String) async {
            await c.settleForSelfTest()
            try? await Task.sleep(for: .milliseconds(400))
            let win = c.windowForSelfTest
            note("layout-\(name) frame=\(win.frame) items=\(c.itemCountForSelfTest)")
            if let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                write(shot, "layout-\(name).png")
            }
            // The Add popover, drawn from its own view (a child window's capture comes back as the whole group).
            if let pop = win.childWindows?.first, let view = pop.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let img = rep.cgImage { write(img, "layout-\(name)-popover.png") }
                note("  popover frame=\(pop.frame) inside-window=\(win.frame.contains(pop.frame))")
            }
        }

        let sources = LayoutSources(recents: { posts.reversed() }, defaultFill: Backdrop.gradientPresets[1])
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let c = LayoutWindowController.show(images: posts, sources: sources) { _, _ in }
            c.windowForSelfTest.appearance = NSAppearance(named: appearance)
            c.setOptionsForSelfTest(LayoutOptions(kind: .masonry, columns: 3, gap: 24, padding: 48, cornerRadius: 14, shadow: 0.35,
                                                  background: .fill(Backdrop.gradientPresets[1])))
            await shoot(c, "\(mode)-masonry")
            c.setOptionsForSelfTest(LayoutOptions(kind: .stack, gap: 24, padding: 56, cornerRadius: 14, shadow: 0.4,
                                                  background: .fill(Backdrop.gradientPresets[3]), rotation: 6))
            await shoot(c, "\(mode)-stack")
            c.setOptionsForSelfTest(LayoutOptions(kind: .grid, gap: 20, padding: 32, cornerRadius: 10, shadow: 0.25, background: .transparent))
            await shoot(c, "\(mode)-grid-transparent")
            c.windowForSelfTest.close()
            try? await Task.sleep(for: .milliseconds(200))

            // Devices: a desktop app and a phone app, Auto choosing a laptop and a phone; then three
            // phone screens as a staircase, the middle one dark and selected.
            let wide = LayoutImage(image: Self.mockUI(width: 1512, height: 982), scale: 2)
            let tall = LayoutImage(image: Self.mockPhone(width: 1179, height: 2556), scale: 3)
            let d = LayoutWindowController.show(images: [wide, tall], sources: sources) { _, _ in }
            d.windowForSelfTest.appearance = NSAppearance(named: appearance)
            d.setOptionsForSelfTest(LayoutOptions(shadow: 0.6, background: .fill(Backdrop.gradientPresets[mode == "dark" ? 10 : 5]), aspect: .free))
            d.setDevicesForSelfTest(true, select: 1)
            await shoot(d, "\(mode)-devices")
            d.windowForSelfTest.close()
            try? await Task.sleep(for: .milliseconds(200))
            let p = LayoutWindowController.show(images: [tall, tall, tall], sources: sources) { _, _ in }
            p.windowForSelfTest.appearance = NSAppearance(named: appearance)
            p.setOptionsForSelfTest(LayoutOptions(shadow: 0.5, background: .fill(Backdrop.gradientPresets[mode == "dark" ? 4 : 2]), aspect: .fourThree))
            p.setDevicesForSelfTest(true, preset: .staircase, devices: [(nil, .silver, 0), (nil, .black, 0), (nil, .silver, 0)], select: 1)
            await shoot(p, "\(mode)-devices-staircase")
            // Back to Grid for the windows after this one (the mode is remembered for the session).
            p.setDevicesForSelfTest(false)
            p.windowForSelfTest.close()
            try? await Task.sleep(for: .milliseconds(200))

            let empty = LayoutWindowController.show(images: [], sources: sources) { _, _ in }
            empty.windowForSelfTest.appearance = NSAppearance(named: appearance)
            await shoot(empty, "\(mode)-empty")
            empty.showAddForSelfTest()
            try? await Task.sleep(for: .milliseconds(500))
            await shoot(empty, "\(mode)-add")
            empty.windowForSelfTest.close()
            try? await Task.sleep(for: .milliseconds(200))
        }

        // Combine… beside a fanned-out stack of three cards.
        let vf = screen.visibleFrame
        let anchor = CGPoint(x: NSEvent.mouseLocation.x < vf.midX ? vf.maxX - 360 : vf.minX + 360, y: vf.minY + vf.height * 0.3)
        let saved = NSApp.appearance
        ThumbnailPanel.keyGrab = nil   // never hold the user's Return and Esc
        ThumbnailPanel.inertForSelfTest = true
        defer { ThumbnailPanel.inertForSelfTest = false; NSApp.appearance = saved }
        for image in Self.mockPosts().prefix(3) {
            ThumbnailPanel.show(image: image, scale: scale, anchor: anchor, hide: .manual, stacks: true, fileName: { "x" },
                                actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
            try? await Task.sleep(for: .milliseconds(150))
        }
        ThumbnailPanel.expandForSelfTest(true)
        try? await Task.sleep(for: .milliseconds(700))
        var shots: [(CGImage, CGRect)] = []
        let windows = ThumbnailPanel.stackForSelfTest.map(\.window) + [ThumbnailPanel.combinePillWindowForSelfTest].compactMap { $0 }
        for w in windows where w.isVisible {
            if let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: false, showsCursor: false) { shots.append((shot, w.frame)) }
        }
        let pill = ThumbnailPanel.combinePillWindowForSelfTest?.frame
        note("combine-pill window=\(pill.map { "\($0)" } ?? "NONE") cards=\(ThumbnailPanel.stackForSelfTest.map(\.card))")
        if !shots.isEmpty {
            let all = shots.reduce(CGRect.null) { $0.union($1.1) }.insetBy(dx: -16, dy: -16).integral
            let ctx = CGContext(data: nil, width: Int(all.width * scale), height: Int(all.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.scaleBy(x: scale, y: scale)
            ctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.935, blue: 0.945, alpha: 1))
            ctx.fill(CGRect(origin: .zero, size: all.size))
            for (img, f) in shots { ctx.draw(img, in: f.offsetBy(dx: -all.minX, dy: -all.minY)) }
            if let img = ctx.makeImage() { write(img, "combine-pill.png") }
        }
        ThumbnailPanel.dismiss()
    }

    /// Five posts as a social app shows them, drawn at 2x (540 pt wide): an avatar, a name and handle,
    /// lines of text of different lengths, some with a picture, and a row of counts. Light cards
    /// but the third, which is dark, as a mixed timeline is.
    static func mockPosts() -> [CGImage] {
        let specs: [(lines: Int, picture: CGFloat, dark: Bool, hue: CGFloat)] = [
            (3, 0, false, 0.58), (2, 280, false, 0.02), (5, 0, true, 0.75), (2, 0, false, 0.33), (4, 200, false, 0.1),
        ]
        return specs.enumerated().map { i, s in
            let w: CGFloat = 540, pad: CGFloat = 20
            let h = pad + 44 + 14 + CGFloat(s.lines) * 22 + (s.picture > 0 ? s.picture + 14 : 0) + 18 + 20 + pad
            let k: CGFloat = 2
            let c = CGContext(data: nil, width: Int(w * k), height: Int(h * k), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x: k, y: k)
            // y down, in points.
            c.translateBy(x: 0, y: h)
            c.scaleBy(x: 1, y: -1)
            func color(_ g: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(gray: g, alpha: a) }
            c.setFillColor(s.dark ? CGColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1) : color(1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let accent = NSColor(hue: s.hue, saturation: 0.55, brightness: 0.9, alpha: 1).cgColor
            c.setFillColor(accent)
            c.fillEllipse(in: CGRect(x: pad, y: pad, width: 44, height: 44))
            let ink = s.dark ? color(0.93) : color(0.1), soft = s.dark ? color(0.55) : color(0.55)
            func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ col: CGColor) {
                c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerWidth: height / 2, cornerHeight: height / 2, transform: nil))
                c.setFillColor(col)
                c.fillPath()
            }
            bar(pad + 56, pad + 6, 120 + CGFloat(i * 17 % 50), 12, ink)
            bar(pad + 56 + 132 + CGFloat(i * 17 % 50), pad + 6, 70, 12, soft)
            bar(pad + 56, pad + 26, 90, 10, soft)
            var y = pad + 44 + 14
            let widths: [CGFloat] = [0.96, 0.88, 0.93, 0.7, 0.9, 0.55]
            for l in 0..<s.lines {
                let last = l == s.lines - 1
                bar(pad, y + 5, (w - 2 * pad) * (last ? 0.48 + CGFloat(i) * 0.06 : widths[(l + i) % widths.count]), 11, ink.copy(alpha: 0.82)!)
                y += 22
            }
            if s.picture > 0 {
                y += 6
                let r = CGRect(x: pad, y: y, width: w - 2 * pad, height: s.picture)
                c.saveGState()
                c.addPath(CGPath(roundedRect: r, cornerWidth: 14, cornerHeight: 14, transform: nil))
                c.clip()
                let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   colors: [NSColor(hue: s.hue, saturation: 0.45, brightness: 0.95, alpha: 1).cgColor,
                                            NSColor(hue: s.hue + 0.12, saturation: 0.6, brightness: 0.75, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
                c.drawLinearGradient(g, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), options: [])
                c.setFillColor(color(1, 0.35))
                c.fillEllipse(in: CGRect(x: r.maxX - 130, y: r.minY + 30, width: 70, height: 70))
                c.restoreGState()
                y += s.picture + 8
            }
            y += 14
            for (j, x) in [pad, pad + 110, pad + 220, pad + 330].enumerated() {
                c.setFillColor(soft)
                c.fillEllipse(in: CGRect(x: x, y: y + 2, width: 14, height: 14))
                bar(x + 22, y + 4, 26 + CGFloat((i + j) * 7 % 20), 10, soft)
            }
            return c.makeImage()!
        }
    }
}
#endif
