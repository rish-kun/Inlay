#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor
import Imaging

/// `make uxshots`, history section: what keeping a capture for Restore Previous costs, measured on
/// the drawn 3600×2200 mock (never a real capture) in a scratch folder that's deleted afterwards.
extension AppDelegate {
    func runHistoryBench(note: (String) -> Void) async {
        let dir = Self.buildDir.appending(path: "history-bench")
        try? FileManager.default.removeItem(at: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        let history = CaptureHistory(directory: dir, freeSpace: { _ in 10_000_000_000 })
        let mock = Self.mockUI(width: 3600, height: 2200)
        func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
        func cpuMs() -> Double {
            var u = rusage(); getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000
        }
        /// Waits for the history's queue while sampling the footprint; returns the wall time and the peak.
        func waitSampling() async -> (ms: Double, peakMB: Double) {
            let start = ContinuousClock.now
            let done = BenchFlag()
            var peak = Self.footprintMB()
            history.load(.neighbour(of: nil, older: false)) { _ in done.on = true }
            while !done.on {
                peak = max(peak, Self.footprintMB())
                try? await Task.sleep(for: .milliseconds(4))
            }
            return (ms(ContinuousClock.now - start), peak)
        }

        // The drawn mock twice, then noise twice (the worst case for PNG): does anything build up?
        // Each image is made afresh and let go after its write, as a capture is once its card or editor closes.
        for run in 1...4 {
            var image: CGImage? = run < 3 ? Self.mockUI(width: 3600, height: 2200) : Self.noise(width: 3600, height: 2200)
            let before = Self.footprintMB(), cpu0 = cpuMs()
            let t0 = ContinuousClock.now
            let id = history.add(image!, scale: 2)
            let onMain = ms(ContinuousClock.now - t0)
            let (wall, peak) = await waitSampling()
            let cpu = cpuMs() - cpu0
            let held = Self.footprintMB()
            image = nil
            let bytes = ((try? FileManager.default.contentsOfDirectory(at: dir.appending(path: id), includingPropertiesForKeys: [.fileSizeKey])) ?? [])
                .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            note(String(format: "history-add run=%d image=3600x2200px %@ main-thread-ms=%.3f write-wall-ms=%.0f process-cpu-ms=%.0f entry-kb=%d kept=%@ "
                         + "footprint-with-image-mb=%.1f peak-mb=%.1f after-write-mb=%.1f image-released-mb=%.1f", run, run < 3 ? "mock" : "noise",
                         onMain, wall, cpu, bytes / 1024, bytes > 0 ? "yes" : "no", before, peak, held, Self.footprintMB()))
        }
        // An update (editor closed with an arrow on it): the capture is linked, not re-encoded.
        if let id = await withCheckedContinuation({ (c: CheckedContinuation<String?, Never>) in history.load(.newest) { c.resume(returning: $0?.id) } }) {
            var doc = EditorDocument(imageSize: CGSize(width: 3600, height: 2200), scale: 2)
            doc.apply(.add(Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 900, y: 600)), style: .default)))
            let cpu0 = cpuMs()
            history.save(id: id, document: doc.snapshot, images: [:], base: nil, frame: CGRect(x: 40, y: 40, width: 1200, height: 800))
            let (wall, _) = await waitSampling()
            note(String(format: "history-save (document only) write-wall-ms=%.0f process-cpu-ms=%.0f", wall, cpuMs() - cpu0))
        }
        // Restore: read and decode on the queue; the main thread only gets the result.
        let r0 = ContinuousClock.now
        let entry = await withCheckedContinuation { (c: CheckedContinuation<CaptureHistory.Entry?, Never>) in history.load(.newest) { c.resume(returning: $0) } }
        note(String(format: "history-load (restore) wall-ms=%.0f image=%dx%d annotations=%d", ms(ContinuousClock.now - r0),
                    entry?.image.width ?? 0, entry?.image.height ?? 0, entry?.document?.annotations.count ?? 0))

        // The card with and without a history write running beside it.
        let screen = NSScreen.main
        let anchor = screen.map { CGPoint(x: $0.visibleFrame.midX, y: $0.visibleFrame.midY) }
        for busy in [false, true] {
            if busy { _ = history.add(mock, scale: 2) }
            let t0 = ContinuousClock.now
            ThumbnailPanel.show(image: mock, scale: 2, anchor: anchor, hide: .manual, fileName: { "x" },
                                actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
            let shown = ms(ContinuousClock.now - t0)
            try? await Task.sleep(for: .milliseconds(16))
            let frame = ms(ContinuousClock.now - t0)
            ThumbnailPanel.dismiss()
            note(String(format: "card-show history-write-running=%@ show-ms=%.1f next-frame-ms=%.1f", busy ? "yes" : "no", shown, frame))
            _ = await waitSampling()
        }
    }

    /// `make uxshots`, output section: the footprint over 10 Copies and then 10 Saves of one capture
    /// (noise, the worst case for PNG: about 23 MB encoded), through a private pasteboard (never the
    /// user's clipboard) and into a scratch folder that's deleted afterwards. Anything an encode
    /// leaves behind shows as a footprint that climbs with each one.
    func runOutputBench(note: (String) -> Void) async {
        let dir = Self.buildDir.appending(path: "output-bench")
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pb = NSPasteboard(name: NSPasteboard.Name("dev.snapline.uxshots.output.\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let image = Self.noise(width: 3600, height: 2200)
        let config = OutputConfig(folder: dir, template: "bench", format: .png, downscaleTo1x: false)
        let base = Self.footprintMB()
        for action in ["copy", "save"] {
            var marks: [String] = []
            let t0 = ContinuousClock.now
            for _ in 1...10 {
                if action == "copy" {
                    await Output.copy(image, pasteboard: pb)
                    // A paste reads the PNG back, as another app's would.
                    _ = pb.data(forType: .png)?.count
                } else {
                    await Output.save(image, scale: 2, config: config, notify: { _ in })
                }
                marks.append(String(format: "%.0f", Self.footprintMB()))
            }
            let wall = ContinuousClock.now - t0
            note(String(format: "output-bench %@ x10 image=3600x2200px noise baseline-mb=%.1f footprint-after-each-mb=[%@] wall-ms=%.0f",
                        action, base, marks.joined(separator: " "),
                        Double(wall.components.seconds) * 1000 + Double(wall.components.attoseconds) / 1e15))
        }
    }

    private static func firstSubview<T: NSView>(of type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let v = view as? T { return v }
        for sub in view.subviews { if let v = firstSubview(of: type, in: sub) { return v } }
        return nil
    }

    /// Random pixels: as hard to compress as a capture gets.
    private static func noise(width: Int, height: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let p = ctx.data!.bindMemory(to: UInt64.self, capacity: width * height / 2)
        var x: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in 0..<(width * height / 2) {
            x ^= x << 13; x ^= x >> 7; x ^= x << 17
            p[i] = x | 0xFF00_0000_FF00_0000
        }
        return ctx.makeImage()!
    }

    /// Settings → Advanced, where the history setting, its note and Clear Capture History sit, and
    /// the confirmation Clear asks first.
    func snapshotHistorySettings(write: (CGImage, String) -> Void, note: (String) -> Void) async {
        SettingsWindowController.show(hotkeys: hotkeys)
        SettingsWindowController.selectTabForSelfTest(5)   // Advanced
        for dark in [false, true] {
            guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title == "Settings" }) else { return }
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try? await Task.sleep(for: .milliseconds(500))
            let name = "settings-advanced-\(dark ? "dark" : "light").png"
            if let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: true, showsCursor: false) {
                write(shot, name)
                note("\(name) frame=\(w.frame)")
            }
            // Clear Capture History… asks first, in a popover under the button.
            guard let pane = Self.firstSubview(of: AdvancedSettingsPane.self, in: w.contentView) else { continue }
            pane.clearHistory.performPress()
            try? await Task.sleep(for: .milliseconds(300))
            let confirm = "settings-clear-confirm-\(dark ? "dark" : "light").png"
            if let pop = w.childWindows?.first(where: { $0.isVisible }),
               let shot = try? await capture.captureWindow(id: CGWindowID(pop.windowNumber), ignoreShadow: false, showsCursor: false) {
                write(shot, confirm)
                let button = pane.clearHistory.convert(pane.clearHistory.bounds, to: nil)
                note("\(confirm) frame=\(pop.frame) button=\(w.convertToScreen(button)) \(w.screen.map { $0.visibleFrame.contains(pop.frame) } == true ? "inside" : "OUTSIDE") visible frame")
            }
            pane.confirmation.close()
        }
        NSApp.windows.first { $0.title == "Settings" }?.close()
    }
}

@MainActor private final class BenchFlag { var on = false }
#endif
