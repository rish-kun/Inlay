#if SNAPLINE_SELFTEST
import AppKit
import AVFoundation
import Capture
import CoreVideo
import Recording

/// Screen recording's part of `make uxshots` (`ONLY=record`): the control pill (recording and
/// paused) over light and dark pages, the result card (and hovered) over light and dark desktops,
/// and Trim and Export (GIF in light, MP4 in dark) on a video made from drawn mock frames. Then one
/// real recording through ScreenCaptureKit of the self-test app's own editor window only (a window
/// filter: nothing else on the screen can be in it), with a click ring drawn in, and its GIF.
extension AppDelegate {
    func snapRecording(on screen: NSScreen, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        let scale = screen.backingScaleFactor
        let dir = Self.buildDir.appending(path: "ux")
        func shot(_ window: NSWindow, shadow: Bool = true) async -> CGImage? {
            try? await capture.captureWindow(id: CGWindowID(window.windowNumber), ignoreShadow: !shadow, showsCursor: false)
        }

        // The pill: recording at 1:23, then paused.
        var pills: [(String, CGImage)] = []
        for (mode, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let pill = RecordingControlPill(actions: .init(pause: {}, resume: {}, stop: {}, cancel: {}), elapsed: { 83.4 })
            pill.show(on: screen, region: nil, appearance: NSAppearance(named: name))
            try? await Task.sleep(for: .milliseconds(500))
            if let s = await shot(pill.window) { pills.append(("\(mode)", s)); write(s, "record-pill-\(mode).png") }
            pill.setPaused(true)
            try? await Task.sleep(for: .milliseconds(300))
            if let s = await shot(pill.window) { pills.append(("\(mode)-paused", s)); write(s, "record-pill-\(mode)-paused.png") }
            note("record pill \(mode) frame=\(pill.window.frame) key=\(pill.window.isKeyWindow)")
            pill.close(animated: false)
        }
        write(Self.recordSheet(pills.map(\.1), scale: scale), "record-pills.png")

        // A demo video from drawn frames, for the card and the trim window.
        let demo = dir.appending(path: "record-demo.mp4")
        let demoResult = await Self.makeDemoVideo(at: demo)
        note("record demo video: \(demoResult)")
        let poster = await RecordingController.poster(demo) ?? Self.mockUI(width: 1440, height: 900)

        // The card, then hovered, over a light and a dark desktop.
        var cards: [CGImage] = []
        for (mode, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            RecordingResultCard.show(video: demo, poster: poster, duration: 12.4, pixelSize: CGSize(width: 2880, height: 1800), on: screen,
                                     actions: .init(copy: {}, save: {}, trim: {}, reveal: {}), appearance: NSAppearance(named: name))
            try? await Task.sleep(for: .milliseconds(500))
            guard let w = RecordingResultCard.windowForSelfTest else { continue }
            if let s = await shot(w) { cards.append(s); write(s, "record-card-\(mode).png") }
            RecordingResultCard.hoverForSelfTest(true)
            try? await Task.sleep(for: .milliseconds(350))
            if let s = await shot(w) { cards.append(s); write(s, "record-card-\(mode)-hover.png") }
            note("record card \(mode) frame=\(w.frame) key=\(w.isKeyWindow)")
            RecordingResultCard.dismiss(animated: false)
        }
        write(Self.recordSheet(cards, scale: scale), "record-cards.png")

        // Trim and Export: GIF options in the light appearance, MP4 in the dark one.
        for (mode, name, format) in [("light", NSAppearance.Name.aqua, RecordingTrimWindow.Format.gif), ("dark", .darkAqua, .mp4)] {
            let defaults = RecordingTrimWindow.Defaults(format: format, folder: FileManager.default.temporaryDirectory, name: "SCR-20261211-demo")
            guard let trim = await RecordingTrimWindow.show(video: demo, defaults: defaults, appearance: NSAppearance(named: name)) else {
                note("record trim \(mode): didn't open")
                continue
            }
            trim.setForSelfTest(start: 0.8, end: 2.3, format: format, playhead: 1.4)
            try? await Task.sleep(for: .milliseconds(1600))
            if let s = await shot(trim.windowForSelfTest) { write(s, "record-trim-\(mode).png") }
            note("record trim \(mode) frame=\(trim.windowForSelfTest.frame)")
            trim.windowForSelfTest.close()
            try? await Task.sleep(for: .milliseconds(200))
        }

        await realRecording(note: note, write: write, dir: dir)
    }

    /// A real recording: the self-test's own editor window, alone (ScreenCaptureKit's window filter),
    /// with a click ring drawn at its middle; then the GIF and a frame from the middle of the ring.
    private func realRecording(note: (String) -> Void, write: (CGImage, String) -> Void, dir: URL) async {
        guard let coordinator else { return }
        let editor = coordinator.openEditor(Self.mockUI(width: 1200, height: 760), scale: 2)
        try? await Task.sleep(for: .milliseconds(700))
        guard let window = editor.window else { note("record real: no editor window"); return }
        let recorder = coordinator.recorder
        let started: (id: String, options: RecordingOptions, geometry: RecordingGeometry, warnings: [String])
        do {
            started = try await recorder.start(.window(CGWindowID(window.windowNumber)), options: RecordingOptions(fps: 30, clickHighlights: true),
                                               origin: .agent)
        } catch {
            note("record real: FAILED to start: \(error)")
            window.close()
            return
        }
        note("record real: started \(started.id) \(started.geometry.pixelWidth)x\(started.geometry.pixelHeight) region=\(started.geometry.region)")
        try? await Task.sleep(for: .milliseconds(600))
        let r = started.geometry.region
        recorder.active?.session.addClick(atGlobal: CGPoint(x: r.midX, y: r.midY))
        try? await Task.sleep(for: .milliseconds(1400))
        do {
            let f = try await recorder.collect(started.id)
            guard case .success(let result) = f.result else { note("record real: FAILED \(f.result)"); window.close(); return }
            let mp4 = dir.appending(path: "record-real.mp4")
            try? FileManager.default.removeItem(at: mp4)
            try FileManager.default.moveItem(at: result.url, to: mp4)
            let info = try await VideoExporter.info(mp4)
            note(String(format: "record real: ok duration=%.2f s %dx%d %d KB", info.duration, info.width, info.height, result.bytes / 1024))
            let gifURL = dir.appending(path: "record-real.gif")
            let gif = try await GIFEncoder.encode(video: mp4, to: gifURL, options: GIFOptions(fps: 15, width: 480))
            note("record real gif: \(gif.frames) images \(gif.width)x\(gif.height) \(gif.bytes / 1024) KB")
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: mp4))
            g.requestedTimeToleranceBefore = .zero
            g.requestedTimeToleranceAfter = .zero
            // About a fifth of the way through the ring's life, where it's strongest.
            if let frame = try? await g.image(at: CMTime(seconds: 0.72, preferredTimescale: 600)).image { write(frame, "record-real-click.png") }
        } catch {
            note("record real: FAILED \(error)")
        }
        window.close()
    }

    /// Three seconds at 30 fps of a drawn app window with a pointer gliding across it and clicking.
    static func makeDemoVideo(at url: URL) async -> String {
        try? FileManager.default.removeItem(at: url)
        let source = MockFrames(page: mockUI(width: 1440, height: 900))
        do {
            let session = try RecordingSession(url: url, options: RecordingOptions(fps: 30, clickHighlights: true), source: source,
                                               style: .current)
            try await session.start()
            for i in 0..<3 {
                try? await Task.sleep(for: .milliseconds(900))
                session.addClick(atGlobal: source.pointer(at: Double(i) * 0.9 + 0.9))
            }
            try? await Task.sleep(for: .milliseconds(300))
            let r = try await session.stop()
            if r.url != url { try FileManager.default.moveItem(at: r.url, to: url) }
            return String(format: "%.2f s, %d KB", r.duration, r.bytes / 1024)
        } catch {
            return "FAILED \(error)"
        }
    }

    /// Shots in a row over a light page, then again over a dark one.
    static func recordSheet(_ shots: [CGImage], scale: CGFloat) -> CGImage {
        let pad: CGFloat = 20
        let sizes = shots.map { CGSize(width: CGFloat($0.width) / scale, height: CGFloat($0.height) / scale) }
        let w = sizes.map(\.width).reduce(0, +) + pad * CGFloat(shots.count + 1)
        let h = (sizes.map(\.height).max() ?? 0) + 2 * pad
        return compose(size: CGSize(width: w, height: 2 * h), scale: scale) { c in
            c.draw(mockUI(width: Int(w * 2), height: Int(h * 2), sidebar: false), in: CGRect(x: 0, y: h, width: w, height: h))
            c.setFillColor(CGColor(srgbRed: 0.1, green: 0.105, blue: 0.125, alpha: 1))
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for top in [true, false] {
                var x = pad
                for (shot, s) in zip(shots, sizes) {
                    c.draw(shot, in: CGRect(x: x, y: (top ? h : 0) + (h - s.height) / 2, width: s.width, height: s.height))
                    x += s.width + pad
                }
            }
        }
    }
}

/// Frames for the demo video: the drawn page with a pointer that glides across it.
private final class MockFrames: RecordingSource, @unchecked Sendable {
    let geometry = RecordingGeometry(region: CGRect(x: 0, y: 0, width: 720, height: 450), pixelWidth: 1440, pixelHeight: 900)
    let capturesSystemAudio = false
    let capturesMicrophone = false
    private let page: CGImage
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var sink: (any RecordingSink)?
    private var start = 0.0

    init(page: CGImage) { self.page = page }

    /// Where the pointer is `t` seconds in (global points of the made-up region).
    func pointer(at t: Double) -> CGPoint {
        CGPoint(x: 140 + 440 * (0.5 - 0.5 * cos(t * 1.1)), y: 120 + 200 * (0.5 - 0.5 * cos(t * 1.7)))
    }

    func start(sink: any RecordingSink) async throws {
        start = recordingHostClock()
        lock.withLock { self.sink = sink }
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        t.schedule(deadline: .now(), repeating: 1.0 / 30)
        t.setEventHandler { [weak self] in self?.send() }
        lock.withLock { timer = t }
        t.resume()
    }

    private func send() {
        guard let sink = lock.withLock({ self.sink }) else { return }
        let now = recordingHostClock()
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1440, 900, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &out)
        guard let out else { return }
        CVPixelBufferLockBaseAddress(out, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(out), width: 1440, height: 900, bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(out), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.draw(page, in: CGRect(x: 0, y: 0, width: 1440, height: 900))
            let p = pointer(at: now - start)
            let x = p.x * 2, y = 900 - p.y * 2
            // An arrow pointer: black with a white edge.
            let arrow = CGMutablePath()
            arrow.move(to: CGPoint(x: x, y: y))
            arrow.addLine(to: CGPoint(x: x, y: y - 34))
            arrow.addLine(to: CGPoint(x: x + 9, y: y - 26))
            arrow.addLine(to: CGPoint(x: x + 16, y: y - 40))
            arrow.addLine(to: CGPoint(x: x + 21, y: y - 37))
            arrow.addLine(to: CGPoint(x: x + 14, y: y - 24))
            arrow.addLine(to: CGPoint(x: x + 25, y: y - 24))
            arrow.closeSubpath()
            ctx.addPath(arrow)
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(2.5)
            ctx.drawPath(using: .fillStroke)
        }
        CVPixelBufferUnlockBaseAddress(out, [])
        sink.receiveVideo(out, at: now)
    }

    func stop() async {
        lock.withLock {
            timer?.cancel()
            timer = nil
            sink = nil
        }
    }
}
#endif
