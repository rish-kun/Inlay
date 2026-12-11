#if SNAPLINE_SELFTEST
import AppKit
import Editor
import Imaging
import Layouts

/// Before and after's part of `make uxshots` (`ONLY=compare` takes just these): the Compare window
/// in every mode, light and dark; the difference with sizes that don't match; the Compare pill
/// beside a fanned-out pair of cards; and each mode's exported picture plus the sweep GIF
/// (`compare-sample-*.png`, `compare-sweep.gif`). Everything is drawn mock content.
extension AppDelegate {
    func snapCompare(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let before = Self.mockUI(width: 1512, height: 982)
        let after = Self.mockUIAfter(width: 1512, height: 982)

        // The exported pictures, as `inlay diff --mode …` makes them.
        for mode in CompareMode.allCases {
            let o = CompareOptions(mode: mode, labels: true, position: 0.42, opacity: 0.5, scale: 2)
            if let r = CompareRenderer.render(before: before, after: after, options: o) {
                write(r.image, "compare-sample-\(mode.rawValue).png")
                note("compare-sample-\(mode.rawValue) \(r.image.width)x\(r.image.height)px"
                     + (r.diff.map { " regions=\($0.regions.map(\.rect)) changed=\($0.changedPercent)%" } ?? ""))
            }
        }
        let gif = Self.buildDir.appending(path: "ux/compare-sweep.gif")
        let size = CompareSweep.writeGIF(before: before, after: after, options: CompareOptions(scale: 2), to: gif)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: gif.path)[.size] as? Int) ?? 0
        note("compare-sweep.gif \(size.map { "\(Int($0.width))x\(Int($0.height))" } ?? "FAILED") \(bytes / 1024) KB")

        func shoot(_ c: CompareWindowController, _ name: String) async {
            await c.settleForSelfTest()
            try? await Task.sleep(for: .milliseconds(400))
            let win = c.windowForSelfTest
            note("compare-\(name) frame=\(win.frame)")
            if let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                write(shot, "compare-\(name).png")
            }
        }

        for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let c = CompareWindowController.show(before: CompareInput(image: before, scale: 2), after: CompareInput(image: after, scale: 2),
                                                 mode: .slider) { _, _ in }
            c.windowForSelfTest.appearance = NSAppearance(named: appearance)
            c.setOptionsForSelfTest { $0.labels = true; $0.diff = DiffOptions(); $0.opacity = 0.5 }
            for mode in CompareMode.allCases {
                c.setOptionsForSelfTest { $0.mode = mode }
                if mode == .slider { c.setPositionForSelfTest(0.42) }
                await shoot(c, "\(look)-\(mode.rawValue)")
            }
            c.windowForSelfTest.close()
            try? await Task.sleep(for: .milliseconds(200))
        }

        // Sizes that don't match: the page grew 120 px; the new band counts as changed.
        let taller = Self.mockUIAfter(width: 1512, height: 1102)
        let m = CompareWindowController.show(before: CompareInput(image: before, scale: 2), after: CompareInput(image: taller, scale: 2),
                                             mode: .difference) { _, _ in }
        m.windowForSelfTest.appearance = NSAppearance(named: .aqua)
        await shoot(m, "light-mismatch")
        m.windowForSelfTest.close()
        try? await Task.sleep(for: .milliseconds(200))

        // Compare (and Combine) beside a fanned-out pair of cards.
        let vf = screen.visibleFrame
        let anchor = CGPoint(x: NSEvent.mouseLocation.x < vf.midX ? vf.maxX - 360 : vf.minX + 360, y: vf.minY + vf.height * 0.3)
        ThumbnailPanel.keyGrab = nil   // never hold the user's Return and Esc
        ThumbnailPanel.inertForSelfTest = true
        let compare = ThumbnailPanel.onCompare, combine = ThumbnailPanel.onCombine
        ThumbnailPanel.onCompare = ThumbnailPanel.onCompare ?? { _ in }
        ThumbnailPanel.onCombine = ThumbnailPanel.onCombine ?? { _ in }
        defer {
            ThumbnailPanel.inertForSelfTest = false
            ThumbnailPanel.onCompare = compare
            ThumbnailPanel.onCombine = combine
        }
        for image in [before, after] {
            ThumbnailPanel.show(image: image, scale: 2, anchor: anchor, hide: .manual, stacks: true, fileName: { "x" },
                                actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
            try? await Task.sleep(for: .milliseconds(150))
        }
        ThumbnailPanel.expandForSelfTest(true)
        try? await Task.sleep(for: .milliseconds(700))
        var shots: [(CGImage, CGRect)] = []
        let windows = ThumbnailPanel.stackForSelfTest.map(\.window)
            + [ThumbnailPanel.combinePillWindowForSelfTest, ThumbnailPanel.comparePillWindowForSelfTest].compactMap { $0 }
        for w in windows where w.isVisible {
            if let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: false, showsCursor: false) { shots.append((shot, w.frame)) }
        }
        note("compare-pill window=\(ThumbnailPanel.comparePillWindowForSelfTest.map { "\($0.frame)" } ?? "NONE") combine=\(ThumbnailPanel.combinePillWindowForSelfTest.map { "\($0.frame)" } ?? "NONE")")
        let scale = screen.backingScaleFactor
        if !shots.isEmpty {
            let all = shots.reduce(CGRect.null) { $0.union($1.1) }.insetBy(dx: -16, dy: -16).integral
            let ctx = CGContext(data: nil, width: Int(all.width * scale), height: Int(all.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.scaleBy(x: scale, y: scale)
            ctx.setFillColor(CGColor(srgbRed: 0.93, green: 0.935, blue: 0.945, alpha: 1))
            ctx.fill(CGRect(origin: .zero, size: all.size))
            for (img, f) in shots { ctx.draw(img, in: f.offsetBy(dx: -all.minX, dy: -all.minY)) }
            if let img = ctx.makeImage() { write(img, "compare-pill.png") }
        }
        ThumbnailPanel.dismiss()
    }

    /// `mockUI` after a small change: the title gains a badge, a line of text is rewritten shorter,
    /// and the right-hand button turns orange. A taller size adds a footer band at the bottom.
    static func mockUIAfter(width: Int, height: Int) -> CGImage {
        let base = mockUI(width: width, height: min(height, 982))
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func fill(_ r: CGRect, _ hex: UInt32, radius: CGFloat = 0) {
            c.setFillColor(CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1))
            c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); c.fillPath()
        }
        let H = CGFloat(height), extra = H - CGFloat(base.height)
        fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: H), 0xF4F5F7)
        if extra > 0 { fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: extra), 0xE6E8EE) }
        c.draw(base, in: CGRect(x: 0, y: extra, width: CGFloat(base.width), height: CGFloat(base.height)))
        // Same units as mockUI (y up, measured from the original's bottom).
        let W = CGFloat(width), BH = CGFloat(base.height), u = max(4, min(W, BH) / 40), side = min(W * 0.22, 26 * u)
        func at(_ r: CGRect) -> CGRect { r.offsetBy(dx: 0, dy: extra) }
        fill(at(CGRect(x: side + 2 * u + min(W * 0.4, 30 * u) + u, y: BH - 4 * u, width: 5 * u, height: 1.6 * u)), 0x2E5BF0, radius: 0.8 * u)
        let lineY = BH - 7 * u - 3 * 1.6 * u
        fill(at(CGRect(x: side + 2 * u - 2, y: lineY - 2, width: W - side - 4 * u + 4, height: 0.7 * u + 4)), 0xF4F5F7)
        fill(at(CGRect(x: side + 2 * u, y: lineY, width: (W - side - 4 * u) * 0.38, height: 0.7 * u)), 0xB7BCC8, radius: u * 0.3)
        fill(at(CGRect(x: W - min(W * 0.3, 20 * u) - 2 * u, y: 2 * u, width: min(W * 0.3, 20 * u), height: 4 * u)), 0xFF9F0A, radius: u)
        return c.makeImage()!
    }
}
#endif
