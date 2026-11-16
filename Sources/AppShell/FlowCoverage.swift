#if SNAPLINE_SELFTEST
import AppKit
import Capture
import Editor
import Overlay
import Pin

/// The rest of the capture flow, after `--flow-selftest`'s timed area capture: window mode, the
/// card's Esc and its Copy, Save and Pin buttons, repeat-area, cancel then capture again at once,
/// and five area captures in a row. Driven only through the self-test hooks (no posted events).
/// Its own coordinator keeps the user's settings and clipboard untouched; the card's buttons act on
/// a drawn mock image, so nothing real is copied or saved.
extension AppDelegate {
    func flowCoverage() async -> String {
        guard let overlay else { return "flow-cover FAIL: no overlay" }
        let suite = "dev.snapline.selftest.flow"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let s = Settings(defaults: defaults)
        s.afterCaptureShow = true
        s.afterCaptureCopy = false
        s.afterCaptureSave = false
        s.areaPresentation = .thumbnail
        s.thumbnailHide = .manual
        let folder = Self.buildDir.appending(path: "flowcover")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        s.saveFolder = folder
        let c = CaptureCoordinator(settings: s, capture: capture, overlay: overlay)
        c.hotkeys = hotkeys
        let pasteboard = NSPasteboard(name: .init("dev.snapline.selftest.flow"))
        c.pasteboard = pasteboard
        defer { pasteboard.releaseGlobally() }

        var lines: [String] = []
        var passed = 0, failed = 0
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            if ok { passed += 1 } else { failed += 1 }
            lines.append("flow-cover \(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": " + detail())")
        }
        func note(_ text: String) { lines.append("flow-cover \(text)") }
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        /// Polls the main actor every 5 ms until `condition` holds or `seconds` pass.
        func wait(for seconds: Double = 2, _ condition: () -> Bool) async -> Bool {
            let until = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
            while !condition() {
                if ContinuousClock.now > until { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        func editorsOpen() -> Int { NSApp.windows.filter { $0.isVisible && $0.windowController is EditorWindowController }.count }
        func pinWindows() -> [NSWindow] { NSApp.windows.filter { $0.isVisible && $0.windowController is PinWindowController } }
        /// Shows the card on a 640×400 px mock capture at 2x, as an area capture ending mid-screen would.
        func cardOnMock() async -> Bool {
            let d = DisplayInfo.containingMouse()
            await c.deliver(Self.mockCapture(width: 640, height: 400), scale: 2, kind: .area,
                            anchor: CGPoint(x: d.appKitFrame.midX, y: d.appKitFrame.midY))
            return await wait { ThumbnailPanel.isShowing }
        }
        func closeCard() async {
            if ThumbnailPanel.isShowing { _ = Self.pressCardHotKey(53, via: hotkeys) }
            ThumbnailPanel.dismiss()
            try? await Task.sleep(for: .milliseconds(150))
        }

        // The card: Esc closes it and opens nothing.
        let editorsBefore = editorsOpen()
        if await cardOnMock() {
            let esc = Self.pressCardHotKey(53, via: hotkeys)
            check("card Esc closes it", esc.contains("PASS") && !ThumbnailPanel.isShowing, esc)
            try? await Task.sleep(for: .milliseconds(100))
            check("card Esc opens no editor", editorsOpen() == editorsBefore, "\(editorsOpen()) editors")
        } else { check("card shows on a mock capture", false, "no card") }

        // Copy: PNG of the full capture on the pasteboard; the card stays up.
        pasteboard.clearContents()
        if await cardOnMock() {
            ThumbnailPanel.pressButtonForSelfTest(1)
            let copied = await wait { pasteboard.data(forType: .png) != nil }
            let size = pasteboard.data(forType: .png).flatMap(Self.pixelSize)
            check("card Copy puts the full capture on the pasteboard", copied && size == CGSize(width: 640, height: 400), "\(String(describing: size))")
            check("card Copy keeps the card", ThumbnailPanel.isShowing)
            // Save: a file of the full capture in the save folder.
            ThumbnailPanel.pressButtonForSelfTest(2)
            let files = { (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] }
            let saved = await wait { !files().isEmpty }
            let file = files().first
            let savedSize = file.flatMap { try? Data(contentsOf: $0) }.flatMap(Self.pixelSize)
            check("card Save writes the full capture", saved && savedSize == CGSize(width: 640, height: 400),
                  "\(String(describing: file?.lastPathComponent)) \(String(describing: savedSize))")
            // Pin: the card goes, a pin of the capture's point size comes.
            let pinsBefore = pinWindows().count
            ThumbnailPanel.pressButtonForSelfTest(4)
            let pinned = await wait { pinWindows().count == pinsBefore + 1 }
            let pinSize = pinWindows().last?.frame.size
            check("card Pin pins it at its point size", pinned && pinSize == CGSize(width: 320, height: 200) && !ThumbnailPanel.isShowing,
                  "pinned=\(pinned) size=\(String(describing: pinSize)) card=\(ThumbnailPanel.isShowing)")
            pinWindows().forEach { $0.close() }
        } else { check("card shows on a mock capture", false, "no card") }
        await closeCard()

        // An area capture through the overlay; returns the overlay's latency and mouse-up → card time.
        let display = DisplayInfo.containingMouse()
        func areaCapture(from a: CGPoint, to b: CGPoint) async -> (overlay: Double?, card: Double?) {
            let before = overlay.lastLatencyMs
            let run = Task { await c.perform(.area, triggeredAt: .now) }
            guard await wait({ overlay.pointerForSelfTest != nil }) else { overlay.cancel(); await run.value; return (nil, nil) }
            _ = await wait(for: 0.3) { overlay.lastLatencyMs != before }
            let shown = overlay.lastLatencyMs != before ? overlay.lastLatencyMs : nil
            overlay.injectForSelfTest(kind: 0, at: a)
            overlay.injectForSelfTest(kind: 1, at: a)
            overlay.injectForSelfTest(kind: 2, at: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2))
            overlay.injectForSelfTest(kind: 2, at: b)
            let up = ContinuousClock.now
            overlay.injectForSelfTest(kind: 3, at: b)
            await run.value
            return (shown, ThumbnailPanel.isShowing ? ms(ContinuousClock.now - up) : nil)
        }

        // Five area captures in a row, each card closed with Esc. The Copied and Saved toasts go first:
        // with one up, a capture waits 80 ms for it to leave the screen (`dismissHUDs`).
        _ = Toast.hideNow()
        try? await Task.sleep(for: .milliseconds(300))
        var overlayMs: [Double] = [], cardMs: [Double] = []
        let fp0 = Self.footprintMB()
        for i in 0..<5 {
            let o = CGFloat(i * 24)
            let r = await areaCapture(from: CGPoint(x: 300 + o, y: 300 + o), to: CGPoint(x: 700 + o, y: 560 + o))
            if let v = r.overlay { overlayMs.append(v) }
            if let v = r.card { cardMs.append(v) }
            let expected = CGSize(width: 400 * display.scale, height: 260 * display.scale)
            if c.lastDeliveredForSelfTest?.size != expected {
                check("area capture \(i + 1) delivers the selection", false, "\(String(describing: c.lastDeliveredForSelfTest)) expected \(expected)")
            }
            await closeCard()
            try? await Task.sleep(for: .milliseconds(250))
        }
        check("five area captures in a row each show the overlay and the card", overlayMs.count == 5 && cardMs.count == 5,
              "overlay \(overlayMs.count)/5 card \(cardMs.count)/5")
        func stats(_ v: [Double]) -> String {
            guard !v.isEmpty else { return "none" }
            let s = v.sorted()
            return String(format: "median %.1f ms, worst %.1f ms (%@)", s[s.count / 2], s.last!, v.map { String(format: "%.0f", $0) }.joined(separator: ", "))
        }
        note("five captures: trigger → overlay committed \(stats(overlayMs))")
        note("five captures: mouse-up → card up \(stats(cardMs))")
        note(String(format: "five captures: footprint %.0f → %.0f MB", fp0, Self.footprintMB()))

        // Repeat-area: the last area again, with no overlay.
        let lastSize = c.lastDeliveredForSelfTest?.size
        let latencyBefore = overlay.lastLatencyMs
        let t = ContinuousClock.now
        await c.perform(.repeatArea)
        let repeatMs = ms(ContinuousClock.now - t)
        let rep = c.lastDeliveredForSelfTest
        check("repeat-area delivers the last area without the overlay",
              rep?.kind == .repeatArea && rep?.size == lastSize && overlay.lastLatencyMs == latencyBefore && ThumbnailPanel.isShowing,
              "\(String(describing: rep)) last \(String(describing: lastSize))")
        note(String(format: "repeat-area: trigger → card up %.1f ms", repeatMs))
        await closeCard()

        // Cancel, then capture again at once: the second run comes up as fast as a first.
        let first = Task { await c.perform(.area) }
        if await wait({ overlay.pointerForSelfTest != nil }) {
            overlay.injectKeyForSelfTest(53)
            await first.value
            let before = overlay.lastLatencyMs
            let again = Task { await c.perform(.area) }
            let up = await wait { overlay.pointerForSelfTest != nil }
            _ = await wait(for: 0.3) { overlay.lastLatencyMs != before }
            let latency = overlay.lastLatencyMs != before ? overlay.lastLatencyMs : nil
            check("Esc then capture again: the overlay comes back", up && latency != nil, "up=\(up)")
            if let latency { note(String(format: "Esc then capture again: overlay committed in %.1f ms", latency)) }
            overlay.injectKeyForSelfTest(53)
            await again.value
            check("Esc then capture again: no card", !ThumbnailPanel.isShowing)
        } else {
            overlay.cancel()
            await first.value
            check("overlay comes up for cancel-and-retry", false)
        }
        try? await Task.sleep(for: .milliseconds(300))

        // Window mode: the window under the screen's centre, picked with a still pointer and a click.
        let local = CGPoint(x: display.appKitFrame.width / 2, y: display.appKitFrame.height / 2)
        let cg = CGPoint(x: display.appKitFrame.minX + local.x, y: DisplayInfo.primaryHeight - (display.appKitFrame.minY + local.y))
        if let target = WindowHitTester.window(at: cg, in: WindowHitTester.candidates(), excludingPID: getpid()) {
            let run = Task { await c.perform(.anyWindow) }
            if await wait({ overlay.pointerForSelfTest != nil }) {
                overlay.injectForSelfTest(kind: 0, at: local)
                check("window mode highlights the window under the pointer", overlay.hoveredWindowForSelfTest == target.id,
                      "hovered \(String(describing: overlay.hoveredWindowForSelfTest)) expected \(target.id)")
                overlay.injectForSelfTest(kind: 1, at: local)
                overlay.injectForSelfTest(kind: 3, at: local)
                await run.value
                let got = c.lastDeliveredForSelfTest
                // Transparent background: the window plus its shadow, at the window's own scale.
                let minPx = CGSize(width: target.cgFrame.width * (got?.scale ?? 0), height: target.cgFrame.height * (got?.scale ?? 0))
                check("window mode captures that window at its scale",
                      got?.kind == .anyWindow && (got?.scale ?? 0) >= 1 && (got?.size.width ?? 0) >= minPx.width - 1
                        && (got?.size.height ?? 0) >= minPx.height - 1 && ThumbnailPanel.isShowing,
                      "\(String(describing: got)) window \(target.cgFrame.size)")
            } else {
                overlay.cancel()
                await run.value
                check("window mode overlay comes up", false)
            }
            await closeCard()
        } else {
            note("SKIP window mode: no other app's window under the screen's centre")
        }

        lines.append("flow-cover \(passed)/\(passed + failed) PASS")
        return lines.joined(separator: "\n")
    }

    /// A drawn stand-in for a capture: a gradient with a few blocks.
    static func mockCapture(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1), CGColor(srgbRed: 0.9, green: 0.5, blue: 0.3, alpha: 1)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.85))
        for i in 0..<4 { ctx.fill(CGRect(x: 40 + i * 140, y: height / 3, width: 100, height: height / 3)) }
        return ctx.makeImage()!
    }

    static func pixelSize(_ data: Data) -> CGSize? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }
}
#endif
