#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import AVFoundation
import CoreImage
import CryptoKit
import Editor
import ImageIO
import Imaging
import Recognition
import ScreenCaptureKit
import SnaplineUI
import UniformTypeIdentifiers

/// `--demo-video` (`make demovideo`): the landing page's product video and stills. The real editor
/// opens on a drawn mock page (`DemoScene`), and a scripted pointer marks it up the way a person
/// would, through the views' own mouse handling: an arrow to a button with a label on a pill,
/// numbered steps, the API key's text blurred, a Backdrop, then Copy and its toast. ScreenCaptureKit
/// records only this process's own windows (the editor, its popovers and toast, a drawn pointer, and
/// a plain gradient window behind them), named one by one in the stream's filter, into an H.264 MP4;
/// no other app's window is ever in the filter. Writes `demo-<light|dark>.mp4`, a poster JPEG and a
/// first-frame JPEG, frames to check, the annotated stills, `demo-manifest.txt` (each output's size
/// and SHA-256) and `demo.txt` (the report, ending `RESULT ok` only when everything was written and
/// read back) into `--out <folder>` (default `<build folder>/demo`); exits non-zero on any failure.
/// `--only light|dark` records one appearance. `--demo-fail writer|stream|filter` breaks the
/// recording partway through, to try the failure path.
extension AppDelegate {
    func runDemoVideo() {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { args.dropFirst($0 + 1).first } }
        let out = value("--out").map { URL(filePath: $0) } ?? Self.buildDir.appending(path: "demo")
        let only = value("--only")
        let report = DemoReport()
        if let only, only != "light", only != "dark" { report.fail("--only takes light or dark, not \(only)") }
        let breakAt = value("--demo-fail").flatMap { DemoBreak(rawValue: $0) }
        if let v = value("--demo-fail"), breakAt == nil { report.fail("--demo-fail takes writer, stream or filter, not \(v)") }
        do { try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) } catch {
            report.fail("can't make \(out.path): \(error.localizedDescription)")
        }
        // Real input never reaches the demo's windows while it runs (the user may be using the Mac);
        // only the script's own events, sent with `DemoHand.injecting` set, go through.
        let blocked: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                              .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .mouseEntered, .mouseExited,
                                              .cursorUpdate, .scrollWheel, .keyDown, .keyUp, .flagsChanged, .magnify, .rotate, .swipe]
        let monitor = NSEvent.addLocalMonitorForEvents(matching: blocked) { DemoHand.injecting ? $0 : nil }
        let appearance = NSApp.appearance
        Task {
            // Each appearance cleans up after itself (stream, writer, windows, toast); the first failure ends the run.
            for dark in [false, true] where report.ok && (only == nil || only == (dark ? "dark" : "light")) {
                await recordDemo(dark: dark, out: out, breakAt: breakAt, report: report)
                try? await Task.sleep(for: .milliseconds(600))
            }
            if report.ok { report.writeManifest(to: out.appending(path: "demo-manifest.txt")) }
            // The one way out: real input back, the appearance as it was, the report with its result
            // on the last line, and the exit status.
            if let monitor { NSEvent.removeMonitor(monitor) }
            NSApp.appearance = appearance
            report.note(report.ok ? "RESULT ok" : "RESULT FAILED: " + report.failures.joined(separator: "; "))
            let text = report.lines.joined(separator: "\n") + "\n"
            var wrote = true
            do { try text.write(to: out.appending(path: "demo.txt"), atomically: true, encoding: .utf8) } catch {
                wrote = false
                print("FAIL can't write demo.txt: \(error.localizedDescription)")
            }
            print(text)
            exit(report.ok && wrote ? 0 : 1)
        }
    }

    /// One appearance's video, posters and stills, noted in `report` (a failure ends it early, with
    /// the stream stopped, the unfinished file removed and every window the demo opened closed).
    private func recordDemo(dark: Bool, out: URL, breakAt: DemoBreak?, report: DemoReport) async {
        let name = dark ? "dark" : "light"
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        NSApp.appearance = appearance
        Toast.appearanceForSelfTest = appearance
        // A Retina screen if there is one: the video is drawn at 2×.
        let screen = NSScreen.screens.max { $0.backingScaleFactor < $1.backingScaleFactor } ?? NSScreen.main!
        let scale = screen.backingScaleFactor
        let scene = DemoScene.image(scale: scale, dark: dark)
        // Copies go to a pasteboard of the demo's own, never the user's clipboard; nothing is saved
        // and the user's settings (last backdrop, close after copy) are neither read nor written.
        let scratch = NSPasteboard(name: NSPasteboard.Name("dev.snapline.selftest.demo"))
        defer { scratch.releaseGlobally() }
        let actions = EditorActions(copy: { PasteboardWriter.shared.write($0, to: scratch) }, save: { _ in nil }, saveAs: { _ in nil },
                                    pin: { _ in }, closesAfterOutput: { false })
        let backdrop = Backdrop(fill: Backdrop.gradientPresets[dark ? 3 : 8])
        let prefs = EditorPreferences(lastBackdrop: backdrop)
        let editor = EditorWindowController(image: scene, scale: scale, preferences: prefs, actions: actions)
        editor.setAnnotationPasteboardForSelfTest(scratch)
        editor.show()
        guard let win = editor.window else { return report.fail("\(name): no editor window") }
        Toast.anchorForSelfTest(win)
        defer {
            Toast.anchorForSelfTest(nil)
            Toast.appearanceForSelfTest = nil
            Toast.hideNow()
            if win.isVisible { win.close() }
        }
        try? await Task.sleep(for: .milliseconds(300))

        // The editor centred on the screen, a little high; the recorded region around it leaves room
        // for the window to grow when the Backdrop frames the image.
        let vf = screen.visibleFrame
        var frame = win.frame
        frame.origin = CGPoint(x: (vf.midX - frame.width / 2).rounded(), y: (vf.midY - frame.height / 2 + 20).rounded())
        win.setFrame(frame, display: true)
        // Sized "by hand", as far as the editor knows: the Backdrop then zooms the image to fit
        // rather than growing the window, so the recorded region can hug it.
        editor.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification, object: win))
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        for _ in 0..<20 where !NSApp.isActive { try? await Task.sleep(for: .milliseconds(100)) }
        // AppKit marks a captured window with a sharing capsule in place of its traffic lights; the
        // lights as they look now, lit, are drawn over that spot instead (see DemoTrafficLights).
        let lights: DemoTrafficLights
        do { lights = try await DemoTrafficLights.make(editor: win) } catch {
            return report.fail("\(name): the editor's traffic lights couldn't be drawn for the recording (\(error.localizedDescription))")
        }
        defer { lights.remove() }
        if let png = lights.png {
            try? FileManager.default.createDirectory(at: out.appending(path: "frames"), withIntermediateDirectories: true)
            try? png.write(to: out.appending(path: "frames/\(name)-traffic-lights.png"))
        }
        let m = Self.demoMargin
        let region = frame.insetBy(dx: -m, dy: -m).integral
        // The text-only blur's word finder loads its model once; done now, the blur lands at once.
        let warm = ContinuousClock.now
        _ = await OCRProcess.wordBoxes(scene, in: DemoScene.Spot.keyField.applying(CGAffineTransform(scaleX: scale, y: scale)))
        report.note("  ocr-warm-up: \(ContinuousClock.now - warm)")
        report.note("\(name): screen=\(screen.frame) scale=\(scale) window=\(frame) region=\(region) active=\(NSApp.isActive) key=\(win.isKeyWindow)")
        report.note("  traffic lights: \(lights.lit ? "lit" : "WARNING not lit (Inlay wasn't the active app when they were taken)")")
        let backdropWindow = DemoBackdropWindow(frame: region, dark: dark)
        backdropWindow.order(.below, relativeTo: win.windowNumber)
        let hand = DemoHand(excluding: [backdropWindow.windowNumber])
        defer { hand.pointer.window.orderOut(nil); backdropWindow.orderOut(nil) }
        func image(_ x: CGFloat, _ y: CGFloat) -> CGPoint { editor.screenPointForSelfTest(.image(CGPoint(x: x * scale, y: y * scale))) ?? .zero }
        let rest = image(650, 250)
        hand.place(at: rest)
        hand.pointer.window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(500))

        // Record only Inlay's windows, in the region, at the screen's pixels.
        let url = out.appending(path: "demo-\(name).mp4")
        try? FileManager.default.removeItem(at: url)
        let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        guard let displays = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).displays,
              let display = displays.first(where: { $0.displayID == displayID }) else {
            return report.fail("\(name): ScreenCaptureKit lists no display; no video recorded")
        }
        let recorder: DemoRecorder
        do { recorder = try DemoRecorder(url: url, width: Int(region.width * scale), height: Int(region.height * scale), bitrate: Self.demoBitrate) } catch {
            return report.fail("\(name): can't write \(url.lastPathComponent) (\(error.localizedDescription))")
        }
        // Whatever happens next, the stream stops and an unfinished file goes (a no-op once finished).
        defer { recorder.abort() }
        let windows = DemoWindows(display: display, recorder: recorder, region: region, lights: lights)
        defer { windows.stop() }
        do {
            // Region in the display's own top-left points.
            let primary = NSScreen.screens.first?.frame.height ?? screen.frame.height
            let cg = CGRect(x: region.minX, y: primary - region.maxY, width: region.width, height: region.height)
            let source = cg.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            try await recorder.startCapture(filter: windows.filter(), sourceRect: source)
        } catch {
            return report.fail("\(name): ScreenCaptureKit couldn't start (\(error.localizedDescription)); no video recorded")
        }
        guard await recorder.beginRecording() else {
            return report.fail("\(name): the recording didn't begin (\(recorder.failure ?? "no frames from ScreenCaptureKit within 3 s"))")
        }
        // Windows the demo opens from here (popovers, the "…" menu, the toast) join the filter as they appear.
        windows.watch()

        var marks: [(String, Double)] = []
        var inactive: [String] = []
        func mark(_ s: String) throws {
            marks.append((s, recorder.elapsed))
            if !NSApp.isActive { inactive.append(s) }
            report.note("  \(s): window=\(win.frame) active=\(NSApp.isActive) key=\(win.isKeyWindow)")
            if s == "counters", let breakAt {
                if breakAt == .filter { windows.failNextRefresh = true } else { recorder.breakForSelfTest(breakAt) }
            }
            if let f = recorder.failure { throw DemoError(f) }
        }
        func pause(_ s: Double) async { try? await Task.sleep(for: .milliseconds(Int(s * 1000))) }
        func control(_ t: DemoTarget) -> CGPoint { editor.screenPointForSelfTest(t) ?? hand.position }

        // The script. Scene points (DemoScene.Spot) times the scale are image pixels. It stops at the
        // first mark after the recording failed.
        func script() async throws {
            try mark("start")
            await pause(0.4)
            // 1. An arrow to Regenerate.
            await hand.move(to: control(.tool(.arrow)))
            await hand.click()
            await pause(0.1)
            await hand.move(to: image(664, 380))
            await pause(0.06)
            await hand.drag(to: image(720, 461), duration: 0.38)
            try mark("arrow")
            await pause(0.18)
            // 2. Numbered steps, Counter by its key (C): the email, then Save.
            hand.press(key: 8, characters: "c")
            await pause(0.1)
            await hand.move(to: image(490, 293))
            await hand.click()
            await pause(0.16)
            await hand.move(to: image(373, 351))
            await hand.click()
            try mark("counters")
            await pause(0.18)
            // 3. A short label on a pill by the arrow.
            await hand.move(to: control(.tool(.text)))
            await hand.click()
            await pause(0.08)
            await hand.move(to: control(.textStyle(.background)))
            await hand.click()
            await pause(0.08)
            await hand.move(to: image(558, 346))
            await hand.click()
            await pause(0.1)
            for ch in "Rotate this key" {
                editor.typeIntoTextForSelfTest(String(ch))
                await pause(ch == " " ? 0.06 : 0.036 + Double.random(in: 0...0.018))
            }
            try mark("label")
            await pause(0.2)
            // 4. The key's text blurred (Blur Text: only the words).
            await hand.move(to: control(.tool(.blur)))
            await hand.click()
            await pause(0.08)
            await hand.move(to: control(.concealMode(.blurText)))
            await hand.click()
            await pause(0.08)
            await hand.move(to: image(230, 461))
            await hand.drag(to: image(594, 503), duration: 0.45)
            try mark("blur")
            await pause(0.4)
            // Esc lets go of the blur (selected once its words were found), as a person tidies up.
            if editor.scriptSelectedID != nil { hand.press(key: 53) }
            await pause(0.1)
            // 5. A Backdrop, from the "…" (the tool starts with the demo's preset).
            await hand.move(to: control(.tool(.backdrop)))
            await hand.click()
            await pause(0.2)
            await hand.move(to: control(.tool(.backdrop)))
            await hand.click()
            await pause(0.6)
            try mark("backdrop")
            // Back to Select (the Backdrop's options tuck away), then View ▸ Fit (⌘1): the framed picture whole.
            await hand.move(to: control(.tool(.crop)))
            await hand.click()
            await pause(0.2)
            hand.press(key: 18, characters: "1", modifiers: .command)
            await pause(0.45)
            try mark("fit")
            // 6. Copy, and its toast.
            await hand.move(to: control(.copyButton))
            await hand.click()
            try mark("copied")
            await pause(1.15)
        }
        try? await script()
        windows.stop()
        if let failure = await recorder.finish(crossfade: 0.6) {
            return report.fail("\(name): demo-\(name).mp4 not written: \(failure)")
        }
        report.note(String(format: "%@: demo-%@.mp4 written %dx%d %d frames (%.2f s) appended-late=%d routed=%@ file=%.0f KB", name, name,
                           recorder.width, recorder.height, recorder.frames, Double(recorder.frames) / 30,
                           recorder.late, hand.routedThroughApp ? "app" : "views", Self.fileKB(url)))
        report.note("  windows in the filter: \(windows.included.count), refreshes: "
                    + windows.refreshes.map { String(format: "%.0f ms", $0 * 1000) }.joined(separator: " "))
        if !inactive.isEmpty {
            // Not a failure, but worth a look: an inactive window has a lighter shadow than the published video's.
            report.note("  WARNING Inlay wasn't the active app at \(inactive.joined(separator: ", ")) (another app took focus): the editor looks inactive there")
        }
        report.note("  marks: " + marks.map { String(format: "%@=%.2f", $0.0, $0.1) }.joined(separator: " "))
        let doc = editor.editorDocument
        report.note("  annotations: " + doc.annotations.map { "\($0.shape)".prefix(60) }.joined(separator: " | "))
        win.close()

        // The video read back: one H.264 track at the recorded size, as long as the frames written.
        let duration = Double(recorder.frames) / Double(DemoRecorder.fps)
        do {
            let asset = AVURLAsset(url: url)
            let seconds = try await asset.load(.duration).seconds
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw DemoError("no video track") }
            let size = try await track.load(.naturalSize)
            guard Int(size.width) == recorder.width, Int(size.height) == recorder.height else { throw DemoError("it is \(size), not \(recorder.width)x\(recorder.height)") }
            guard abs(seconds - duration) < 0.1 else { throw DemoError(String(format: "it lasts %.2f s, not %.2f s", seconds, duration)) }
            report.output(url, width: recorder.width, height: recorder.height, duration: seconds)
        } catch {
            return report.fail("\(name): demo-\(name).mp4 doesn't read back (\(error.localizedDescription))")
        }

        // The stills, exported from the finished document: the markup, then with the key blurred,
        // then with the Backdrop.
        let all = doc.annotations
        let stills: [(String, Int, Bool)] = [("annotate-markup", min(4, all.count), false), ("annotate-redact", min(5, all.count), false),
                                             ("annotate-backdrop", all.count, true)]
        for (still, count, framed) in stills {
            let e = EditorWindowController(image: scene, scale: scale, preferences: prefs, actions: actions)
            for a in all.prefix(count) { e.apply(.add(a)) }
            if framed, let b = doc.backdrop { e.apply(.backdrop(old: nil, new: b)) }
            // The redaction close up: the API key card, with the arrow and its label above it.
            let crop = still == "annotate-redact" ? Self.demoRedactCrop.applying(CGAffineTransform(scaleX: scale, y: scale)).integral : nil
            let file = out.appending(path: "\(still)-\(name)-full.png")
            do {
                guard let full = e.exportImage() else { throw DemoError("not exported") }
                guard let img = crop.map({ full.cropping(to: $0) }) ?? full else { throw DemoError("not cropped") }
                try ImageEncoder.encode(img, as: .png, downscaleTo1x: false, scale: 1).write(to: file)
                try report.checkImage(file, width: img.width, height: img.height)
                report.note("  \(file.lastPathComponent) \(img.width)x\(img.height)")
            } catch {
                return report.fail("\(name): \(file.lastPathComponent): \(error.localizedDescription)")
            }
        }

        // The poster (all marked up, framed, before Copy), the first frame (shown while the video
        // loads), and frames to look at.
        let copied = marks.first { $0.0 == "copied" }?.1 ?? duration - 2
        var times: [(String, Double)] = [("poster", copied + 0.6), ("start", 0)]
        times += marks.dropFirst().map { ($0.0, $0.1 + 0.2) }
        times += [("toast", copied + 0.6), ("fade", duration - 0.35), ("last", duration - 1 / 30)]
        let jpegs = ["poster": (out.appending(path: "demo-\(name).jpg"), 0.82), "start": (out.appending(path: "demo-\(name)-start.jpg"), 0.8)]
        await Self.extractFrames(url, times: times, prefix: "\(name)-", jpegs: jpegs, into: out.appending(path: "frames"),
                                 size: (recorder.width, recorder.height), report: report)
    }

    /// The redaction still's part of the scene (points).
    static let demoRedactCrop = CGRect(x: 206, y: 326, width: 596, height: 202)

    /// Room around the editor in the recording (points): its shadow and some of the backdrop.
    static let demoMargin: CGFloat = 36
    /// H.264 average bit rate: small files; the picture is mostly still UI.
    static let demoBitrate = 2_000_000

    fileprivate static func fileKB(_ url: URL) -> Double {
        Double((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0) / 1024
    }

    /// Frames of the video at `times` as PNGs into `dir`; those named in `jpegs` also as JPEGs (at
    /// the quality given), each read back at the video's `size`. Any frame missing or not written fails the run.
    private static func extractFrames(_ url: URL, times: [(String, Double)], prefix: String, jpegs: [String: (URL, Double)],
                                      into dir: URL, size: (Int, Int), report: DemoReport) async {
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) } catch {
            return report.fail("can't make \(dir.path): \(error.localizedDescription)")
        }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        for (label, t) in times {
            do {
                let img = try await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
                if let (file, quality) = jpegs[label] {
                    try writeJPEG(img, to: file, quality: quality)
                    try report.checkImage(file, width: size.0, height: size.1)
                    report.note(String(format: "  %@ %dx%d from %.2f s (%.0f KB)", file.lastPathComponent, img.width, img.height, t, fileKB(file)))
                }
                try ImageEncoder.encode(img, as: .png, downscaleTo1x: false, scale: 1).write(to: dir.appending(path: "\(prefix)\(label).png"))
            } catch {
                return report.fail(String(format: "%@ frame %@ at %.2f s: %@", url.lastPathComponent, label, t, error.localizedDescription))
            }
        }
        report.note("  frames: \(times.map { String(format: "%@@%.2f", $0.0, $0.1) }.joined(separator: " "))")
    }

    private static func writeJPEG(_ img: CGImage, to url: URL, quality: Double) throws {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw DemoError("can't create \(url.lastPathComponent)")
        }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw DemoError("\(url.lastPathComponent) not written") }
    }
}

/// What a failure in the demo's own words looks like.
struct DemoError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// `--demo-fail`: what to break partway through the recording.
enum DemoBreak: String {
    /// The writer stops taking frames.
    case writer
    /// The capture stops, as if the system ended it.
    case stream
    /// Adding a newly opened window to the capture fails.
    case filter
}

/// The run's report: its lines, its failures, and the outputs written and read back (for the manifest).
@MainActor
final class DemoReport {
    private(set) var lines: [String] = []
    private(set) var failures: [String] = []
    private var outputs: [(name: String, width: Int, height: Int, duration: Double?, url: URL)] = []
    var ok: Bool { failures.isEmpty }

    func note(_ line: String) { lines.append(line) }

    func fail(_ why: String) {
        failures.append(why)
        lines.append("FAIL " + why)
    }

    func output(_ url: URL, width: Int, height: Int, duration: Double?) {
        outputs.append((url.lastPathComponent, width, height, duration, url))
    }

    /// Reads `url` back as an image `width`×`height` and lists it as an output.
    func checkImage(_ url: URL, width: Int, height: Int) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw DemoError("\(url.lastPathComponent) doesn't read back")
        }
        guard img.width == width, img.height == height else {
            throw DemoError("\(url.lastPathComponent) reads back \(img.width)x\(img.height), not \(width)x\(height)")
        }
        output(url, width: width, height: height, duration: nil)
    }

    /// `demo-manifest.txt`: a line per output, `name width height seconds|- sha256`.
    func writeManifest(to url: URL) {
        var text = ""
        for o in outputs {
            guard let data = try? Data(contentsOf: o.url) else { return fail("\(o.name) is gone before the manifest") }
            let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            text += "\(o.name) \(o.width) \(o.height) \(o.duration.map { String(format: "%.3f", $0) } ?? "-") \(sha)\n"
        }
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
            fail("can't write \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }
}

/// What the recording shows: exactly this process's own windows, named one by one in a display
/// filter (`SCContentFilter(display:including:)`), taken from ScreenCaptureKit's list of the current
/// process's windows. No other app's window is ever in the filter, so none can be captured however
/// it moves or whenever it opens. A window the demo opens later (a popover, the "…" menu, the toast)
/// is added as soon as it is on screen; until then it simply isn't in the picture.
@MainActor
final class DemoWindows {
    let display: SCDisplay
    let recorder: DemoRecorder
    /// The recorded region (global AppKit points): windows elsewhere (the menu bar's status item) don't matter.
    let region: CGRect
    let lights: DemoTrafficLights
    /// The windows in the filter now.
    private(set) var included: Set<CGWindowID> = []
    /// How long each refresh took, from seeing the new window to the stream having the new filter (seconds).
    private(set) var refreshes: [Double] = []
    /// `--demo-fail filter`: the next refresh fails.
    var failNextRefresh = false
    private var task: Task<Void, Never>?

    init(display: SCDisplay, recorder: DemoRecorder, region: CGRect, lights: DemoTrafficLights) {
        self.display = display
        self.recorder = recorder
        self.region = region
        self.lights = lights
    }

    /// Windows AppKit adds to a window while it is captured, to mark the sharing session: never recorded.
    static func marksSharing(_ w: NSWindow) -> Bool { String(describing: type(of: w)).contains("Sharing") }

    /// This process's windows on screen in the recorded region now.
    func shown() -> Set<CGWindowID> {
        Set(NSApp.windows.lazy.filter { [region] w in w.isVisible && w.windowNumber > 0 && w.frame.intersects(region) && !Self.marksSharing(w) }
            .map { CGWindowID($0.windowNumber) })
    }

    /// A filter of every window of this process the window server has, shown or not.
    func filter() async throws -> SCContentFilter {
        let content = try await SCShareableContent.currentProcess
        let pid = getpid()
        var own = Set<CGWindowID>(), sharing = Set<CGWindowID>()
        for w in NSApp.windows where w.windowNumber > 0 {
            if Self.marksSharing(w) { sharing.insert(CGWindowID(w.windowNumber)) } else { own.insert(CGWindowID(w.windowNumber)) }
        }
        // The list is the current process's own; a window naming another owner, or none and not
        // known to AppKit here, is left out all the same, as are AppKit's sharing marks.
        let mine = content.windows.filter { w in
            !sharing.contains(w.windowID) && (w.owningApplication.map { $0.processID == pid } ?? own.contains(w.windowID))
        }
        guard !mine.isEmpty else { throw DemoError("ScreenCaptureKit lists none of Inlay's windows") }
        included = Set(mine.map(\.windowID))
        return SCContentFilter(display: display, including: mine)
    }

    /// Adds windows to the filter as they appear, every few milliseconds, until `stop()`. A refresh
    /// that fails, or a window that stays out of the list for a second, fails the recording.
    func watch() {
        task = Task { @MainActor [weak self] in
            var missingSince: Double?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                guard let self else { return }
                lights.keepCovered()
                let missing = shown().subtracting(included)
                guard !missing.isEmpty, !Task.isCancelled else { missingSince = nil; continue }
                let start = ProcessInfo.processInfo.systemUptime
                do {
                    if failNextRefresh { throw DemoError("refresh broken by --demo-fail filter") }
                    let filter = try await filter()
                    try await recorder.update(filter)
                } catch {
                    return recorder.fail("a new window couldn't join the capture (\(error.localizedDescription))")
                }
                let now = ProcessInfo.processInfo.systemUptime
                if shown().subtracting(included).isEmpty {
                    refreshes.append(now - start)
                    missingSince = nil
                } else if now - (missingSince ?? now) > 1 {
                    return recorder.fail("windows \(missing.sorted()) of Inlay's stayed out of ScreenCaptureKit's list")
                } else if missingSince == nil {
                    missingSince = start
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}

/// The editor's traffic lights for the recording. While a window is captured through a filter that
/// names it, AppKit puts a "sharing" capsule in its titlebar where the close, minimise and zoom
/// buttons were (dimming and moving them), and that would be in the video. So, before the stream
/// starts, one screenshot of the editor window alone (ScreenCaptureKit, that window only) takes the
/// three buttons as they look on screen; a small window of the demo's own draws just those three
/// discs over them, and the titlebar's own buttons, with whatever AppKit adds beside them, are hidden
/// until `remove()`.
@MainActor
final class DemoTrafficLights {
    private let editor: NSWindow
    private let container: NSView
    private let overlay: NSWindow
    /// What is drawn, for checking by eye.
    let png: Data?
    /// The lights were taken lit (coloured), not as an inactive window's grey.
    let lit: Bool

    static func make(editor: NSWindow) async throws -> DemoTrafficLights {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { editor.standardWindowButton($0) }
        guard buttons.count == 3, let container = buttons[0].superview?.superview else { throw DemoError("no traffic lights") }
        editor.contentView?.layoutSubtreeIfNeeded()
        // The buttons with a few points around them, in the window (points from its bottom left).
        let discs = buttons.map { $0.convert($0.bounds, to: nil) }
        let rect = discs.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -3, dy: -3).integral
        let content = try await SCShareableContent.currentProcess
        guard let window = content.windows.first(where: { $0.windowID == CGWindowID(editor.windowNumber) }) else {
            throw DemoError("ScreenCaptureKit doesn't list the editor window")
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        guard abs(filter.contentRect.width - editor.frame.width) < 1, abs(filter.contentRect.height - editor.frame.height) < 1 else {
            throw DemoError("the editor's screenshot would be \(filter.contentRect.size), not \(editor.frame.size)")
        }
        let k = CGFloat(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = Int((filter.contentRect.width * k).rounded())
        config.height = Int((filter.contentRect.height * k).rounded())
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        let crop = CGRect(x: rect.minX * k, y: (editor.frame.height - rect.maxY) * k, width: rect.width * k, height: rect.height * k).integral
        // Lit, as in an active app's key window: taken again (the editor brought forward) until the
        // close button is red, for up to a second and a half.
        let close = discs[0].offsetBy(dx: -rect.minX, dy: -rect.minY)
        let probe = CGPoint(x: close.midX * k, y: (rect.height - close.midY) * k)
        var shot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        var lit = Self.isRed(shot.cropping(to: crop), at: probe)
        for _ in 0..<15 where !lit {
            editor.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try? await Task.sleep(for: .milliseconds(100))
            shot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            lit = Self.isRed(shot.cropping(to: crop), at: probe)
        }
        guard let part = shot.cropping(to: crop),
              let ctx = CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw DemoError("the traffic lights' screenshot couldn't be cut out")
        }
        // Only the three discs (and their rims): around them the window shows through as it is.
        for d in discs { ctx.addEllipse(in: d.offsetBy(dx: -rect.minX, dy: -rect.minY).insetBy(dx: -0.75, dy: -0.75).applying(CGAffineTransform(scaleX: k, y: k))) }
        ctx.clip()
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        guard let image = ctx.makeImage() else { throw DemoError("the traffic lights couldn't be drawn") }
        return DemoTrafficLights(editor: editor, container: container, image: image, rect: rect, lit: lit)
    }

    /// Whether `img`'s pixel at `p` (from its top left) is a saturated red: the close button lit.
    private static func isRed(_ img: CGImage?, at p: CGPoint) -> Bool {
        guard let img, let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return false }
        ctx.draw(img, in: CGRect(x: -p.x.rounded(.down), y: -(CGFloat(img.height) - p.y).rounded(.down), width: CGFloat(img.width), height: CGFloat(img.height)))
        let px = data.assumingMemoryBound(to: UInt8.self)
        let (r, g, b) = (Int(px[0]), Int(px[1]), Int(px[2]))
        return r > 180 && r - max(g, b) > 60
    }

    private init(editor: NSWindow, container: NSView, image: CGImage, rect: CGRect, lit: Bool) {
        self.editor = editor
        self.container = container
        self.lit = lit
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = rect.size
        png = rep.representation(using: .png, properties: [:])
        let picture = NSImage(size: rect.size)
        picture.addRepresentation(rep)
        overlay = NSWindow(contentRect: editor.convertToScreen(rect), styleMask: .borderless, backing: .buffered, defer: false)
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.ignoresMouseEvents = true
        overlay.isReleasedWhenClosed = false
        overlay.animationBehavior = .none
        let view = NSImageView(frame: CGRect(origin: .zero, size: rect.size))
        view.image = picture
        view.imageScaling = .scaleNone
        overlay.contentView = view
        editor.addChildWindow(overlay, ordered: .above)
        overlay.orderFront(nil)
        keepCovered()
    }

    /// The titlebar's own buttons (and AppKit's capsule among them) stay hidden; AppKit may lay the titlebar out again.
    func keepCovered() {
        if !container.isHidden { container.isHidden = true }
    }

    func remove() {
        editor.removeChildWindow(overlay)
        overlay.orderOut(nil)
        container.isHidden = false
    }
}

/// The plain backdrop behind the demo's editor: the landing page's soft four-corner gradient.
@MainActor
final class DemoBackdropWindow: NSWindow {
    init(frame: CGRect, dark: Bool) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        hasShadow = false
        animationBehavior = .none
        collectionBehavior = [.ignoresCycle, .stationary]
        contentView = DemoBackdropView(dark: dark)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class DemoBackdropView: NSView {
    let dark: Bool
    init(dark: Bool) {
        self.dark = dark
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // The page's `.bd` stage: corner colours fading into a base (y-up here, so top is maxY).
        let (a, b, c, d, base): (UInt32, UInt32, UInt32, UInt32, UInt32) = dark
            ? (0x2E4234, 0x33354E, 0x4C3930, 0x2A3C42, 0x2A2C2A)
            : (0xCFE0D2, 0xD9DCEF, 0xF2DACD, 0xDAE6EA, 0xE5E7E1)
        func col(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }
        let W = bounds.width, H = bounds.height
        ctx.setFillColor(col(base))
        ctx.fill(bounds)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        for (hex, fx, fy, rx, ry) in [(a, 0.10, 0.92, 0.62, 0.72), (b, 0.92, 0.94, 0.58, 0.68), (c, 0.90, 0.04, 0.62, 0.72), (d, 0.06, 0.06, 0.60, 0.70)] {
            guard let g = CGGradient(colorsSpace: space, colors: [col(hex), col(hex, 0)] as CFArray, locations: [0, 0.72]) else { continue }
            ctx.saveGState()
            // An ellipse: a circle scaled to the CSS radii (percent of the box).
            ctx.translateBy(x: W * fx, y: H * fy)
            ctx.scaleBy(x: W * rx, y: H * ry)
            ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
            ctx.restoreGState()
        }
    }
}

/// The demo's pointer: a window drawing the system's arrow (or the canvas's cursor) at the
/// scripted pointer's place, above everything else of Inlay's.
@MainActor
final class DemoPointer {
    let window: NSWindow
    private let view = NSImageView()
    private(set) var cursor = NSCursor.arrow

    init() {
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 32, height: 32), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        view.imageScaling = .scaleNone
        window.contentView = view
        show(.arrow, at: .zero)
    }

    /// Shows `cursor` with its hot spot at `p` (screen points, kept to whole pixels).
    func show(_ cursor: NSCursor, at p: CGPoint) {
        if cursor !== self.cursor || view.image == nil {
            self.cursor = cursor
            view.image = cursor.image
            window.setContentSize(cursor.image.size)
            view.frame = CGRect(origin: .zero, size: cursor.image.size)
        }
        let s = cursor.image.size, hot = cursor.hotSpot, k = window.backingScaleFactor
        window.setFrameOrigin(CGPoint(x: ((p.x - hot.x) * k).rounded() / k, y: ((p.y - (s.height - hot.y)) * k).rounded() / k))
    }
}

/// The scripted pointer: moves along eased paths and clicks and drags through AppKit's own event
/// handling (`NSApp.sendEvent`, so popovers' monitors see the clicks too) while Inlay is active, or
/// straight into the views under it when it isn't. Hover (tracking-area enter, move and exit) goes
/// to the views under the pointer as the window server would send it.
@MainActor
final class DemoHand {
    /// Set while the script's own events are being delivered: the demo's monitor lets only these through.
    nonisolated(unsafe) static var injecting = false
    let pointer = DemoPointer()
    private(set) var position = CGPoint.zero
    private let excluded: Set<Int>
    private var hovered: NSView?
    private var pressed: (window: NSWindow, view: NSView)?
    private var eventNumber = 0
    /// Clicks went through `NSApp.sendEvent` (Inlay was active) rather than straight to views.
    private(set) var routedThroughApp = false

    init(excluding: Set<Int>) {
        excluded = excluding.union([pointer.window.windowNumber])
    }

    func place(at p: CGPoint) {
        position = p
        hover()
    }

    /// Moves to `target` along a slightly bowed, minimum-jerk path, as a hand does; a little longer the further it goes.
    func move(to target: CGPoint, duration: Double? = nil) async {
        let from = position, dx = target.x - from.x, dy = target.y - from.y
        let distance = hypot(dx, dy)
        guard distance > 0.5 else { return }
        let total = duration ?? (0.12 + 0.065 * log2(1 + distance / 16))
        // Bowed to one side by a few percent of the distance.
        let bow = min(18, distance * 0.06)
        let nx = -dy / distance, ny = dx / distance
        let start = ProcessInfo.processInfo.systemUptime
        while true {
            let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / total)
            let s = t * t * t * (10 - 15 * t + 6 * t * t)
            let arc = sin(.pi * s) * bow
            position = CGPoint(x: from.x + dx * s + nx * arc, y: from.y + dy * s + ny * arc)
            if pressed != nil { dragged() } else { hover() }
            if t >= 1 { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    func click() async {
        down()
        try? await Task.sleep(for: .milliseconds(70))
        up()
    }

    /// Presses here, moves to `target` (drawing as it goes) and lets go.
    func drag(to target: CGPoint, duration: Double) async {
        down()
        try? await Task.sleep(for: .milliseconds(40))
        await move(to: target, duration: duration)
        try? await Task.sleep(for: .milliseconds(40))
        up()
    }

    /// Presses and releases the key `code` (no modifiers) in the key window, as the keyboard would.
    func press(key code: UInt16, characters: String? = nil, modifiers: NSEvent.ModifierFlags = []) {
        guard let w = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.windowController is EditorWindowController }) else { return }
        Self.injecting = true
        defer { Self.injecting = false }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let chars = characters ?? (code == 53 ? "\u{1B}" : "")
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: w.windowNumber, context: nil, characters: chars,
                                           charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { continue }
            if NSApp.isActive { NSApp.sendEvent(e); continue }
            // Not the active app: the menu's shortcuts, then the key window's first responder, as AppKit would.
            if type == .keyDown, !modifiers.isEmpty, NSApp.mainMenu?.performKeyEquivalent(with: e) == true { continue }
            if type == .keyDown { w.firstResponder?.keyDown(with: e) } else { w.firstResponder?.keyUp(with: e) }
        }
    }

    private func down() {
        guard let (w, v) = hit() else { return }
        pressed = (w, v)
        deliver(.leftMouseDown, to: w, view: v)
    }

    private func dragged() {
        pointer.show(pointer.cursor, at: position)
        guard let (w, v) = pressed else { return }
        deliver(.leftMouseDragged, to: w, view: v)
    }

    private func up() {
        guard let (w, v) = pressed else { return }
        deliver(.leftMouseUp, to: w, view: v)
        pressed = nil
        hover()
    }

    private func deliver(_ type: NSEvent.EventType, to w: NSWindow, view: NSView) {
        guard let e = mouseEvent(type, in: w) else { return }
        Self.injecting = true
        defer { Self.injecting = false }
        if NSApp.isActive {
            routedThroughApp = true
            NSApp.sendEvent(e)
        } else {
            switch type {
            case .leftMouseDown: view.mouseDown(with: e)
            case .leftMouseDragged: view.mouseDragged(with: e)
            default: view.mouseUp(with: e)
            }
        }
    }

    /// The topmost of Inlay's windows under the pointer that takes the mouse, and the view there.
    private func hit() -> (NSWindow, NSView)? {
        for n in NSWindow.windowNumbers(options: []) ?? [] {
            guard let w = NSApp.window(withWindowNumber: n.intValue), w.isVisible, !w.ignoresMouseEvents, !excluded.contains(w.windowNumber),
                  w.frame.contains(position) else { continue }
            let local = w.convertPoint(fromScreen: position)
            guard let root = w.contentView?.superview ?? w.contentView, let v = root.hitTest(local) else { return nil }
            return (w, v)
        }
        return nil
    }

    private static func isCanvas(_ v: NSView) -> Bool { String(describing: type(of: v)) == "CanvasView" }
    private static func takesHover(_ v: NSView) -> Bool { v is SLControl || v is SLMenuPanel || isCanvas(v) }

    /// Enter, move and exit for the view under the pointer, and the cursor it asks for.
    private func hover() {
        let target = hit()
        let view = target.flatMap { Self.takesHover($0.1) ? $0.1 : nil }
        Self.injecting = true
        defer { Self.injecting = false }
        if hovered !== view {
            if let old = hovered, let w = old.window, let e = enterExit(.mouseExited, in: w) { old.mouseExited(with: e) }
            hovered = view
            if let v = view, let w = v.window, let e = enterExit(.mouseEntered, in: w) { v.mouseEntered(with: e) }
        }
        var cursor = NSCursor.arrow
        if let v = view, let w = v.window, let e = mouseEvent(.mouseMoved, in: w) {
            if Self.isCanvas(v) {
                NSCursor.arrow.set()
                v.mouseMoved(with: e)
                // What the canvas set: its crosshair, or the cursor for what's under it.
                cursor = NSCursor.current === NSCursor.arrow ? NSCursor.crosshair : NSCursor.current
            } else {
                v.mouseMoved(with: e)
            }
        }
        pointer.show(cursor, at: position)
    }

    private func mouseEvent(_ type: NSEvent.EventType, in w: NSWindow) -> NSEvent? {
        eventNumber += 1
        return NSEvent.mouseEvent(with: type, location: w.convertPoint(fromScreen: position), modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                  eventNumber: eventNumber, clickCount: type == .mouseMoved || type == .leftMouseDragged ? 0 : 1,
                                  pressure: type == .leftMouseUp || type == .mouseMoved ? 0 : 1)
    }

    private func enterExit(_ type: NSEvent.EventType, in w: NSWindow) -> NSEvent? {
        eventNumber += 1
        return NSEvent.enterExitEvent(with: type, location: w.convertPoint(fromScreen: position), modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                      eventNumber: eventNumber, trackingNumber: 0, userData: nil)
    }
}

/// Records a ScreenCaptureKit stream into an H.264 MP4 at a constant 30 fps: a clock appends the
/// newest frame on every tick (a still screen sends no new frames), then a short dissolve back to
/// the first frame makes the video loop without a jump. Any failure (the capture ending, the writer
/// refusing a frame or stopping, a wait running past its deadline) stops the clock at once, so no
/// stale frame follows it, and `finish` reports it and removes the file instead of closing it.
final class DemoRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let fps: Int32 = 30
    let width: Int, height: Int
    private let url: URL
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var first: CVPixelBuffer?
    private var stream: SCStream?
    private var timer: DispatchSourceTimer?
    private var startTime = 0.0
    private var failed: String?
    private var closed = false
    private let samples = DispatchQueue(label: "dev.snapline.demo.samples")
    private let ticks = DispatchQueue(label: "dev.snapline.demo.ticks", qos: .userInteractive)
    /// Frames appended so far (each at its index / fps).
    private(set) var frames = 0
    /// Ticks that found the writer not ready (the frame went in on a later tick).
    private(set) var late = 0

    init(url: URL, width: Int, height: Int, bitrate: Int) throws {
        self.url = url
        self.width = width
        self.height = height
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate,
                                              AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                                              AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
                                              AVVideoMaxKeyFrameIntervalKey: 90,
                                              AVVideoExpectedSourceFrameRateKey: Int(Self.fps)],
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(input) else { throw DemoError("the writer won't take an H.264 track") }
        writer.add(input)
        super.init()
    }

    /// Why the recording failed, once it has.
    var failure: String? { lock.withLock { failed } }

    /// Records the first failure and stops the clock: nothing more is appended.
    func fail(_ why: String) {
        let isFirst = lock.withLock {
            guard failed == nil else { return false }
            failed = why
            return true
        }
        guard isFirst else { return }
        ticks.async { [self] in
            timer?.cancel()
            timer = nil
        }
    }

    private var writerProblem: String {
        "status \(writer.status.rawValue)" + (writer.error.map { ": \($0.localizedDescription)" } ?? "")
    }

    @MainActor func update(_ filter: SCContentFilter) async throws {
        guard let stream = lock.withLock({ stream }) else { throw DemoError("the capture has stopped") }
        if let error = await Self.bounded(3, { done in stream.updateContentFilter(filter) { done($0) } }) { throw error }
    }

    @MainActor func startCapture(filter: SCContentFilter, sourceRect: CGRect) async throws {
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.sourceRect = sourceRect
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = false
        config.capturesAudio = false
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 8
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: samples)
        lock.withLock { stream = s }
        if let error = await Self.bounded(5, { done in s.startCapture { done($0) } }) { throw error }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let buffer = sample.imageBuffer else { return }
        lock.withLock { if failed == nil { latest = buffer } }
    }

    /// The system ended the capture (the display went away, the permission was withdrawn, …): what
    /// follows would be the last frame frozen, so the recording fails instead.
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        lock.withLock { if self.stream === stream { self.stream = nil } }
        fail("the capture stopped (\(error.localizedDescription))")
    }

    /// Seconds since recording began.
    var elapsed: Double { ProcessInfo.processInfo.systemUptime - startTime }

    /// Waits for the stream's first frame, then starts the clock: frame 0 is the screen as it is now.
    func beginRecording() async -> Bool {
        for _ in 0..<300 where lock.withLock({ latest == nil && failed == nil }) { try? await Task.sleep(for: .milliseconds(10)) }
        guard failure == nil, let now = lock.withLock({ latest }) else { return false }
        guard writer.startWriting() else {
            fail("the writer didn't start (\(writerProblem))")
            return false
        }
        writer.startSession(atSourceTime: .zero)
        first = Self.copy(now)
        startTime = ProcessInfo.processInfo.systemUptime
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: ticks)
        t.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick() }
        ticks.sync {
            timer = t
            t.resume()
        }
        return true
    }

    private func tick() {
        guard failure == nil else { return }
        guard writer.status == .writing else { return fail("the writer stopped (\(writerProblem))") }
        let due = Int(elapsed * Double(Self.fps))
        guard let buffer = lock.withLock({ latest }) else { return }
        while frames <= due {
            guard input.isReadyForMoreMediaData else { late += 1; return }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frames), timescale: Self.fps)) else {
                return fail("frame \(frames) wasn't written (\(writerProblem))")
            }
            frames += 1
        }
    }

    /// Stops, dissolves from the last frame back to the first over `crossfade` seconds, and closes
    /// the file. Returns why it failed (the file then removed), or nil once the file is complete.
    func finish(crossfade: Double) async -> String? {
        stopClock()
        if failure == nil, let s = takeStream(), let error = await Self.bounded(5, { done in s.stopCapture { done($0) } }) {
            fail("the capture didn't stop cleanly (\(error.localizedDescription))")
        }
        if failure == nil, writer.status != .writing { fail("the writer stopped (\(writerProblem))") }
        if failure == nil { dissolve(crossfade) }
        if failure == nil {
            input.markAsFinished()
            let writer = writer
            if let error = await Self.bounded(30, { done in writer.finishWriting { done(nil) } }) {
                fail("the file wasn't finished (\(error.localizedDescription))")
            } else if writer.status != .completed {
                fail("the file wasn't finished (\(writerProblem))")
            }
        }
        if let failure {
            abort()
            return failure
        }
        lock.withLock { closed = true }
        return nil
    }

    /// The loop's dissolve, each frame appended once the writer is ready (for at most 3 s).
    private func dissolve(_ crossfade: Double) {
        guard let last = lock.withLock({ latest }), let first else { return fail("no frames to dissolve between") }
        guard let pool = adaptor.pixelBufferPool else { return fail("the writer has no pixel buffers (\(writerProblem))") }
        let context = CIContext(options: [.cacheIntermediates: false])
        let from = CIImage(cvPixelBuffer: last), to = CIImage(cvPixelBuffer: first)
        let n = max(1, Int(crossfade * Double(Self.fps)))
        for i in 1...n {
            var t = Double(i) / Double(n)
            t = t * t * (3 - 2 * t)
            let mix = from.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: to, kCIInputTimeKey: t])
            var out: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
            guard let out else { return fail("no pixel buffer for dissolve frame \(i)") }
            CVBufferPropagateAttachments(first, out)
            context.render(mix, to: out, bounds: from.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { return fail("the writer stopped during the dissolve (\(writerProblem))") }
                guard ProcessInfo.processInfo.systemUptime < deadline else { return fail("the writer wasn't ready for 3 s during the dissolve") }
                Thread.sleep(forTimeInterval: 0.005)
            }
            guard adaptor.append(out, withPresentationTime: CMTime(value: CMTimeValue(frames), timescale: Self.fps)) else {
                return fail("dissolve frame \(i) wasn't written (\(writerProblem))")
            }
            frames += 1
        }
    }

    /// Stops everything at once and removes the unfinished file; nothing once the file is complete.
    /// Safe to call more than once, and from cleanup that can't wait.
    func abort() {
        let skip = lock.withLock {
            defer { closed = true }
            return closed
        }
        guard !skip else { return }
        stopClock()
        takeStream()?.stopCapture { _ in }
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: url)
    }

    /// `--demo-fail`: the writer stops taking frames, or the capture ends as if the system ended it.
    func breakForSelfTest(_ what: DemoBreak) {
        switch what {
        case .writer: ticks.async { [self] in writer.cancelWriting() }
        case .stream:
            guard let s = lock.withLock({ stream }) else { return }
            s.stopCapture { _ in }
            self.stream(s, didStopWithError: DemoError("stopped by --demo-fail stream"))
        case .filter: break
        }
    }

    private func stopClock() {
        ticks.sync {
            timer?.cancel()
            timer = nil
        }
    }

    @discardableResult private func takeStream() -> SCStream? {
        lock.withLock {
            defer { stream = nil }
            return stream
        }
    }

    /// Waits for `start`'s callback for at most `seconds`: the error it passed (nil for none), or a timeout.
    static func bounded(_ seconds: Double, isolation: isolated (any Actor)? = #isolation,
                        _ start: (@escaping @Sendable ((any Error)?) -> Void) -> Void) async -> (any Error)? {
        await withCheckedContinuation { (c: CheckedContinuation<(any Error)?, Never>) in
            let once = Once()
            let done: @Sendable ((any Error)?) -> Void = { e in if once.claim() { c.resume(returning: e) } }
            start(done)
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { done(DemoError(String(format: "no answer within %.0f s", seconds))) }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func claim() -> Bool {
            lock.withLock {
                defer { used = true }
                return !used
            }
        }
    }

    /// A copy of `src` the capture can't reuse.
    private static func copy(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        var dst: CVPixelBuffer?
        let w = CVPixelBufferGetWidth(src), h = CVPixelBufferGetHeight(src)
        CVPixelBufferCreate(nil, w, h, CVPixelBufferGetPixelFormatType(src),
                            [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &dst)
        guard let dst else { return nil }
        CVPixelBufferLockBaseAddress(src, .readOnly)
        CVPixelBufferLockBaseAddress(dst, [])
        defer {
            CVPixelBufferUnlockBaseAddress(dst, [])
            CVPixelBufferUnlockBaseAddress(src, .readOnly)
        }
        guard let s = CVPixelBufferGetBaseAddress(src), let d = CVPixelBufferGetBaseAddress(dst) else { return nil }
        let sRow = CVPixelBufferGetBytesPerRow(src), dRow = CVPixelBufferGetBytesPerRow(dst)
        for y in 0..<h { memcpy(d + y * dRow, s + y * sRow, min(sRow, dRow)) }
        CVBufferPropagateAttachments(src, dst)
        return dst
    }
}
#endif
