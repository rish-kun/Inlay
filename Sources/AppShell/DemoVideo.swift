#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import AVFoundation
import CoreImage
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
/// records only Inlay's own windows (the editor, its popovers and toast, a drawn pointer, and a
/// plain gradient window behind them), never anything else on the screen, into an H.264 MP4.
/// Writes `demo-<light|dark>.mp4`, a poster JPEG, frames to check and the annotated stills into
/// `--out <folder>` (default `<build folder>/demo`). `--only light|dark` records one appearance.
extension AppDelegate {
    func runDemoVideo() {
        let args = CommandLine.arguments
        let out = args.firstIndex(of: "--out").flatMap { args.dropFirst($0 + 1).first }.map { URL(filePath: $0) }
            ?? Self.buildDir.appending(path: "demo")
        let only = args.firstIndex(of: "--only").flatMap { args.dropFirst($0 + 1).first }
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // Real input never reaches the demo's windows while it runs (the user may be using the Mac);
        // only the script's own events, sent with `DemoHand.injecting` set, go through.
        let blocked: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                              .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .mouseEntered, .mouseExited,
                                              .cursorUpdate, .scrollWheel, .keyDown, .keyUp, .flagsChanged, .magnify, .rotate, .swipe]
        let monitor = NSEvent.addLocalMonitorForEvents(matching: blocked) { DemoHand.injecting ? $0 : nil }
        Task {
            var report: [String] = []
            for dark in [false, true] where only == nil || only == (dark ? "dark" : "light") {
                report.append(contentsOf: await recordDemo(dark: dark, out: out))
                try? await Task.sleep(for: .milliseconds(600))
            }
            if let monitor { NSEvent.removeMonitor(monitor) }
            let text = report.joined(separator: "\n")
            try? text.write(to: out.appending(path: "demo.txt"), atomically: true, encoding: .utf8)
            print(text)
            exit(report.contains { $0.hasPrefix("FAIL") } ? 1 : 0)
        }
    }

    /// One appearance's video, poster and stills; returns the report's lines.
    private func recordDemo(dark: Bool, out: URL) async -> [String] {
        let name = dark ? "dark" : "light"
        var lines: [String] = []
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
        guard let win = editor.window else { return ["FAIL \(name): no editor window"] }
        Toast.anchorForSelfTest(win)
        defer { Toast.anchorForSelfTest(nil); Toast.appearanceForSelfTest = nil; Toast.hideNow() }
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
        let m = Self.demoMargin
        let region = frame.insetBy(dx: -m, dy: -m).integral
        // The text-only blur's word finder loads its model once; done now, the blur lands at once.
        let warm = ContinuousClock.now
        _ = await OCRProcess.wordBoxes(scene, in: DemoScene.Spot.keyField.applying(CGAffineTransform(scaleX: scale, y: scale)))
        lines.append("  ocr-warm-up: \(ContinuousClock.now - warm)")
        lines.append("\(name): screen=\(screen.frame) scale=\(scale) window=\(frame) region=\(region) active=\(NSApp.isActive) key=\(win.isKeyWindow)")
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
        let recorder: DemoRecorder
        let url = out.appending(path: "demo-\(name).mp4")
        try? FileManager.default.removeItem(at: url)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                return lines + ["FAIL \(name): ScreenCaptureKit lists no display"]
            }
            let filter = Self.demoFilter(display, content)
            // Region in the display's own top-left points.
            let primary = NSScreen.screens.first?.frame.height ?? screen.frame.height
            let cg = CGRect(x: region.minX, y: primary - region.maxY, width: region.width, height: region.height)
            let source = cg.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            recorder = try DemoRecorder(url: url, width: Int(region.width * scale), height: Int(region.height * scale), bitrate: Self.demoBitrate)
            try await recorder.startCapture(filter: filter, sourceRect: source, display: display.displayID)
        } catch {
            win.close()
            return lines + ["FAIL \(name): ScreenCaptureKit couldn't start (\(error.localizedDescription)); no video recorded"]
        }
        guard await recorder.beginRecording() else {
            win.close()
            return lines + ["FAIL \(name): no frames from ScreenCaptureKit"]
        }

        // Apps that open windows during the recording are left out too.
        let watcher = Task { @MainActor in
            var known = Set((try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true))?.applications.map(\.processID) ?? [])
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
                      let display = content.displays.first(where: { $0.displayID == recorder.displayID }) else { continue }
                let now = Set(content.applications.map(\.processID))
                if !now.isSubset(of: known) { await recorder.update(Self.demoFilter(display, content)) }
                known.formUnion(now)
            }
        }
        defer { watcher.cancel() }
        var marks: [(String, Double)] = []
        func mark(_ s: String) {
            marks.append((s, recorder.elapsed))
            lines.append("  \(s): window=\(win.frame) active=\(NSApp.isActive) key=\(win.isKeyWindow)")
        }
        mark("start")
        func pause(_ s: Double) async { try? await Task.sleep(for: .milliseconds(Int(s * 1000))) }
        func control(_ t: DemoTarget) -> CGPoint { editor.screenPointForSelfTest(t) ?? hand.position }

        // The script. Scene points (DemoScene.Spot) times the scale are image pixels.
        await pause(0.4)
        // 1. An arrow to Regenerate.
        await hand.move(to: control(.tool(.arrow)))
        await hand.click()
        await pause(0.1)
        await hand.move(to: image(664, 380))
        await pause(0.06)
        await hand.drag(to: image(720, 461), duration: 0.38)
        mark("arrow")
        await pause(0.18)
        // 2. Numbered steps, Counter by its key (C): the email, then Save.
        hand.press(key: 8, characters: "c")
        await pause(0.1)
        await hand.move(to: image(490, 293))
        await hand.click()
        await pause(0.16)
        await hand.move(to: image(373, 351))
        await hand.click()
        mark("counters")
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
        mark("label")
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
        mark("blur")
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
        mark("backdrop")
        // Back to Select (the Backdrop's options tuck away), then View ▸ Fit (⌘1): the framed picture whole.
        await hand.move(to: control(.tool(.crop)))
        await hand.click()
        await pause(0.2)
        hand.press(key: 18, characters: "1", modifiers: .command)
        await pause(0.45)
        mark("fit")
        // 6. Copy, and its toast.
        await hand.move(to: control(.copyButton))
        await hand.click()
        mark("copied")
        await pause(1.15)
        let ok = await recorder.finish(crossfade: 0.6)
        lines.append(String(format: "%@: demo-%@.mp4 %@ %dx%d %d frames (%.2f s) appended-late=%d routed=%@ file=%.0f KB", name, name,
                            ok ? "written" : "FAILED", recorder.width, recorder.height, recorder.frames, Double(recorder.frames) / 30,
                            recorder.late, hand.routedThroughApp ? "app" : "views", Self.fileKB(url)))
        lines.append("  marks: " + marks.map { String(format: "%@=%.2f", $0.0, $0.1) }.joined(separator: " "))
        let doc = editor.editorDocument
        lines.append("  annotations: " + doc.annotations.map { "\($0.shape)".prefix(60) }.joined(separator: " | "))
        win.close()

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
            guard let full = e.exportImage(), case let img = crop.flatMap({ full.cropping(to: $0) }) ?? full,
                  let data = try? ImageEncoder.encode(img, as: .png, downscaleTo1x: false, scale: 1) else {
                lines.append("FAIL \(name): \(still) not exported"); continue
            }
            let file = out.appending(path: "\(still)-\(name)-full.png")
            try? data.write(to: file)
            lines.append("  \(file.lastPathComponent) \(img.width)x\(img.height)")
        }

        // The poster (all marked up, framed, before Copy) and frames to look at.
        if ok {
            let total = Double(recorder.frames) / 30
            let copied = marks.first { $0.0 == "copied" }?.1 ?? total - 2
            var times: [(String, Double)] = [("poster", copied + 0.6), ("start", 0)]
            times += marks.dropFirst().map { ($0.0, $0.1 + 0.2) }
            times += [("toast", copied + 0.6), ("fade", total - 0.35), ("last", total - 1 / 30)]
            lines.append(contentsOf: await Self.extractFrames(url, times: times, prefix: "\(name)-", poster: out.appending(path: "demo-\(name).jpg"),
                                                             into: out.appending(path: "frames")))
        }
        return lines
    }

    /// Inlay's windows only: the display with every other app's windows (and the desktop's) left
    /// out. (A filter naming Inlay's app instead makes macOS mark each captured window with its
    /// sharing capsule in place of the traffic lights.) Rebuilt while recording, for apps that open
    /// windows meanwhile.
    static func demoFilter(_ display: SCDisplay, _ content: SCShareableContent) -> SCContentFilter {
        SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID != getpid() }, exceptingWindows: [])
    }

    /// The redaction still's part of the scene (points).
    static let demoRedactCrop = CGRect(x: 206, y: 326, width: 596, height: 202)

    /// Room around the editor in the recording (points): its shadow and some of the backdrop.
    static let demoMargin: CGFloat = 36
    /// H.264 average bit rate: small files; the picture is mostly still UI.
    static let demoBitrate = 2_000_000

    private static func fileKB(_ url: URL) -> Double {
        Double((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0) / 1024
    }

    /// Frames of the video at `times` as PNGs into `dir`; the one named "poster" also as a JPEG at `poster`.
    private static func extractFrames(_ url: URL, times: [(String, Double)], prefix: String, poster: URL, into dir: URL) async -> [String] {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        var lines: [String] = []
        for (label, t) in times {
            guard let img = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else {
                lines.append("  frame \(label) at \(t): none"); continue
            }
            if label == "poster" {
                guard let d = CGImageDestinationCreateWithURL(poster as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
                CGImageDestinationFinalize(d)
                lines.append(String(format: "  %@ %dx%d from %.2f s (%.0f KB)", poster.lastPathComponent, img.width, img.height, t, fileKB(poster)))
            }
            if let data = try? ImageEncoder.encode(img, as: .png, downscaleTo1x: false, scale: 1) {
                try? data.write(to: dir.appending(path: "\(prefix)\(label).png"))
            }
        }
        lines.append("  frames: \(times.map { String(format: "%@@%.2f", $0.0, $0.1) }.joined(separator: " "))")
        return lines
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
/// the first frame makes the video loop without a jump.
final class DemoRecorder: NSObject, SCStreamOutput, @unchecked Sendable {
    static let fps: Int32 = 30
    let width: Int, height: Int
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var first: CVPixelBuffer?
    private var stream: SCStream?
    private var timer: DispatchSourceTimer?
    private var startTime = 0.0
    private let samples = DispatchQueue(label: "dev.snapline.demo.samples")
    private let ticks = DispatchQueue(label: "dev.snapline.demo.ticks", qos: .userInteractive)
    /// Frames appended so far (each at its index / fps).
    private(set) var frames = 0
    /// Ticks that found the writer not ready (the frame went in on a later tick).
    private(set) var late = 0

    init(url: URL, width: Int, height: Int, bitrate: Int) throws {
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
        writer.add(input)
        super.init()
    }

    /// The display recorded.
    private(set) var displayID: CGDirectDisplayID = 0

    @MainActor func update(_ filter: SCContentFilter) async {
        try? await stream?.updateContentFilter(filter)
    }

    @MainActor func startCapture(filter: SCContentFilter, sourceRect: CGRect, display: CGDirectDisplayID) async throws {
        displayID = display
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
        let s = SCStream(filter: filter, configuration: config, delegate: nil)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: samples)
        try await s.startCapture()
        stream = s
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let buffer = sample.imageBuffer else { return }
        lock.withLock { latest = buffer }
    }

    /// Seconds since recording began.
    var elapsed: Double { ProcessInfo.processInfo.systemUptime - startTime }

    /// Waits for the stream's first frame, then starts the clock: frame 0 is the screen as it is now.
    func beginRecording() async -> Bool {
        for _ in 0..<300 where lock.withLock({ latest == nil }) { try? await Task.sleep(for: .milliseconds(10)) }
        guard let now = lock.withLock({ latest }), writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        first = Self.copy(now)
        startTime = ProcessInfo.processInfo.systemUptime
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: ticks)
        t.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        return true
    }

    private func tick() {
        let due = Int(elapsed * Double(Self.fps))
        guard let buffer = lock.withLock({ latest }) else { return }
        while frames <= due {
            guard input.isReadyForMoreMediaData else { late += 1; return }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frames), timescale: Self.fps))
            frames += 1
        }
    }

    /// Stops, dissolves from the last frame back to the first over `crossfade` seconds, and closes the file.
    func finish(crossfade: Double) async -> Bool {
        ticks.sync {
            timer?.cancel()
            timer = nil
        }
        try? await stream?.stopCapture()
        stream = nil
        if let last = lock.withLock({ latest }), let first, let pool = adaptor.pixelBufferPool {
            let context = CIContext(options: [.cacheIntermediates: false])
            let from = CIImage(cvPixelBuffer: last), to = CIImage(cvPixelBuffer: first)
            let n = max(1, Int(crossfade * Double(Self.fps)))
            for i in 1...n {
                var t = Double(i) / Double(n)
                t = t * t * (3 - 2 * t)
                let mix = from.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: to, kCIInputTimeKey: t])
                var out: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
                guard let out else { break }
                CVBufferPropagateAttachments(first, out)
                context.render(mix, to: out, bounds: from.extent, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                while !input.isReadyForMoreMediaData { try? await Task.sleep(for: .milliseconds(5)) }
                adaptor.append(out, withPresentationTime: CMTime(value: CMTimeValue(frames), timescale: Self.fps))
                frames += 1
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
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
