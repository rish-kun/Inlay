#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Capture
import Editor
import Imaging
import Overlay
import Pin
import Recognition
import ScrollCapture
import Vision

/// Self-test hooks for `make bench/overlaytest/editortest/snapshot`. Compiled only into the
/// separate Inlay-selftest.app; the shipped app has none of this.
extension AppDelegate {
    /// Handles the self-test launch flags. Compiled only into the self-test build.
    func runSelfTestIfRequested() -> Bool {
        let args = CommandLine.arguments
        if args.contains("--overlay-selftest") { runOverlaySelfTest(); return true }
        if args.contains("--editor-snapshot") { runEditorSnapshot(); return true }
        if args.contains("--settings-snapshot") { runSettingsSnapshot(); return true }
        if args.contains("--editor-selftest") { runEditorSelfTest(); return true }
        if args.contains("--ocr-selftest") { runOCRSelfTest(); return true }
        if args.contains("--scroll-selftest") { runScrollSelfTest(); return true }
        if args.contains("--flow-selftest") { runFlowSelfTest(); return true }
        if args.contains("--stack-selftest") { runStackSelfTest(); return true }
        if args.contains("--ux-snapshots") { runUXSnapshots(); return true }
        if args.contains("--demo-video") { runDemoVideo(); return true }
        return false
    }

    /// `--scroll-selftest`: a window with a tall generated page, scrolled programmatically by
    /// 237 pt eight times under a manual-mode session; prints the stitched height against the
    /// expected one, and memory before and after. Then automatic runs that must stop by
    /// themselves at the page's end (`autoScrollRuns`).
    func runScrollSelfTest() {
        Task {
            await capture.warmUp()
            let steps = 8, step: CGFloat = 237
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .floating   // above other apps' windows, so the region shows it
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = false
            scroll.hasHorizontalScroller = false
            let doc = FlippedPage(frame: NSRect(x: 0, y: 0, width: 520, height: 3000))
            scroll.documentView = doc
            window.contentView = scroll
            window.center()
            // Clear of anything floating above it (a system alert would sit in every frame).
            if let spot = Self.uncoveredFrame(size: window.frame.size, preferring: window.frame) { window.setFrame(spot, display: false) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            try? await Task.sleep(for: .milliseconds(700))
            let before = Self.footprintMB()
            guard let screen = window.screen else { exit(3) }
            let display = DisplayInfo(screen: screen)
            let onScreen = window.convertToScreen(scroll.convert(scroll.bounds, to: nil))
            let region = ScreenGeometry.appKitToCG(onScreen, primaryHeight: DisplayInfo.primaryHeight).integral
            var line = ""
            for run in 1...2 {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
            try? await Task.sleep(for: .milliseconds(400))
            let session = ScrollSession(region: region, display: display, mode: .manual, maxHeight: 20_000, speed: 2)
            var started = false
            session.onProgress = { _ in started = true }
            Task { @MainActor in
                // Scroll only once the session has its first frame.
                while !started { try? await Task.sleep(for: .milliseconds(50)) }
                try? await Task.sleep(for: .milliseconds(300))
                for i in 1...steps {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: CGFloat(i) * step))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try? await Task.sleep(for: .milliseconds(500))
                }
                try? await Task.sleep(for: .milliseconds(400))
                session.finish()
            }
            let start = ContinuousClock.now
            do {
                let outcome = await session.run()
                let secs = Double((ContinuousClock.now - start).components.seconds)
                if case .image(let img, let scale) = outcome {
                    let expected = Int((region.height + CGFloat(steps) * step) * scale)
                    line += "run-\(run) scroll-height=\(img.height) expected=\(expected) width=\(img.width) seconds=\(Int(secs))"
                } else {
                    line += "run-\(run) scroll-failed \(outcome)"
                }
                line += String(format: " peak-mb=%.1f", Self.footprintMB())
            }
            try? await Task.sleep(for: .seconds(1))
            malloc_zone_pressure_relief(nil, 0)
            line += String(format: " after-run-%d-mb=%.1f\n", run, Self.footprintMB())
            }
            line += await Self.autoScrollRuns(scroll: scroll, doc: doc, region: region, display: display)
            window.close()
            window.contentView = nil   // drop the test page's own (tall) backing store
            try? await Task.sleep(for: .seconds(2))
            malloc_zone_pressure_relief(nil, 0)
            try? await Task.sleep(for: .milliseconds(500))
            print(line + String(format: " footprint-before-mb=%.1f after-mb=%.1f", before, Self.footprintMB()))
            if ProcessInfo.processInfo.environment["SNAPLINE_STAY"] == nil { exit(0) }
        }
    }

    /// A frame of `size` on some screen that no window above the floating level overlaps (alerts,
    /// notifications): `preferring` when it's clear, else the first clear corner or centre of a
    /// screen's visible frame. Nil when there's none (the test then runs where it is).
    static func uncoveredFrame(size: CGSize, preferring: CGRect) -> CGRect? {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let primary = DisplayInfo.primaryHeight
        let covers: [CGRect] = info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int ?? 0) > Int(CGWindowLevelForKey(.floatingWindow)),
                  (w[kCGWindowOwnerPID as String] as? Int32) != getpid(),
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d),
                  r.width < 1000 else { return nil }   // menu bars span their screen and never reach the window
            return ScreenGeometry.cgToAppKit(r, primaryHeight: primary)
        }
        func clear(_ f: CGRect) -> Bool { !covers.contains { $0.intersects(f) } }
        if clear(preferring) { return preferring }
        for screen in NSScreen.screens {
            let v = screen.visibleFrame.insetBy(dx: 20, dy: 20)
            guard v.width >= size.width, v.height >= size.height else { continue }
            let spots = [CGPoint(x: v.midX - size.width / 2, y: v.midY - size.height / 2), CGPoint(x: v.minX, y: v.maxY - size.height),
                         CGPoint(x: v.maxX - size.width, y: v.maxY - size.height), CGPoint(x: v.minX, y: v.minY),
                         CGPoint(x: v.maxX - size.width, y: v.minY)]
            if let f = spots.map({ CGRect(origin: $0, size: size) }).first(where: clear) { return f }
        }
        return nil
    }

    /// Automatic scrolling on the same page, with nobody finishing it: the session scrolls the page
    /// itself through its `scrollDriver` (no wheel events, the pointer never moves) and must stop at
    /// the page's end with all of it. `plain` jumps each step; `smooth` animates each step over
    /// 300 ms and scrolls 1.3× what it's asked (as some apps do), on a page that loads its last
    /// third a second after reaching its end; `up` starts at the bottom and scrolls up.
    static func autoScrollRuns(scroll: NSScrollView, doc: NSView, region: CGRect, display: DisplayInfo) async -> String {
        var line = ""
        let fullHeight: CGFloat = 3000
        for name in ["plain", "smooth", "up"] {
            let smooth = name == "smooth"
            doc.setFrameSize(NSSize(width: doc.frame.width, height: smooth ? 2000 : fullHeight))
            doc.needsDisplay = true
            let maxY = { doc.frame.height - scroll.contentView.bounds.height }
            func set(_ y: CGFloat) {
                scroll.contentView.scroll(to: CGPoint(x: 0, y: min(max(y, 0), maxY())))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            set(name == "up" ? maxY() : 0)
            try? await Task.sleep(for: .milliseconds(400))
            let session = ScrollSession(region: region, display: display, mode: .auto(name == "up" ? .up : .down), maxHeight: 20_000, speed: 2)
            var grown = false
            // Positive scrolls up: the page's top comes into view (the flipped page's y falls).
            session.scrollDriver = { points in
                let from = scroll.contentView.bounds.origin.y
                guard smooth else { set(from - points); return }
                let to = from - points * 1.3
                Task { @MainActor in
                    for i in 1...6 {
                        set(from + (to - from) * CGFloat(i) / 6)
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    // The end reached: the rest of the page arrives a second later.
                    if !grown, scroll.contentView.bounds.origin.y >= maxY() - 1 {
                        grown = true
                        try? await Task.sleep(for: .seconds(1))
                        doc.setFrameSize(NSSize(width: doc.frame.width, height: fullHeight))
                        doc.needsDisplay = true
                    }
                }
            }
            let start = ContinuousClock.now
            let outcome = await session.run()
            let secs = Double((ContinuousClock.now - start).components.seconds)
            let expected = Int(fullHeight * display.scale)
            if case .image(let img, _) = outcome {
                let ok = abs(img.height - expected) <= Int(2 * display.scale) && session.stopReason == .reachedEnd
                line += "auto-\(name) scroll-height=\(img.height) expected=\(expected) stop=\(session.stopReason.map { "\($0)" } ?? "none")"
                line += " seconds=\(Int(secs)) \(ok ? "ok" : "FAIL")\n"
            } else {
                line += "auto-\(name) scroll-failed \(outcome) FAIL\n"
            }
        }
        return line
    }

    /// `--ocr-selftest`: recognizes a full-display capture twice and prints time and memory.
    func runOCRSelfTest() {
        Task {
            await capture.warmUp()
            try? await Task.sleep(for: .seconds(1))
            var lines = [String(format: "footprint-idle-mb=%.1f", Self.footprintMB())]
            if ProcessInfo.processInfo.environment["SNAPLINE_OCR_VARIANTS"] != nil { await Self.visionVariants(capture: capture); exit(0) }
            for i in 0..<2 {
                let ms = await Self.timeOCR(capture: capture)
                lines.append(String(format: "ocr-run-%d-ms=%.0f footprint-mb=%.1f", i + 1, ms, Self.footprintMB()))
            }
            try? await Task.sleep(for: .seconds(3))
            malloc_zone_pressure_relief(nil, 0)
            try? await Task.sleep(for: .seconds(1))
            lines.append(String(format: "footprint-after-mb=%.1f", Self.footprintMB()))
            print(lines.joined(separator: "\n"))
            exit(0)
        }
    }

    static func visionVariants(capture: CaptureService) async {
        let display = DisplayInfo.containingMouse()
        guard let cap = try? await capture.captureDisplay(display, showsCursor: false) else { return }
        for (name, level, auto) in [("fast-auto", RecognizeTextRequest.RecognitionLevel.fast, true), ("fast-en", .fast, false),
                                    ("accurate-en", .accurate, false), ("accurate-en-2", .accurate, false), ("accurate-auto", .accurate, true)] {
            var req = RecognizeTextRequest()
            req.recognitionLevel = level
            if auto { req.automaticallyDetectsLanguage = true } else { req.recognitionLanguages = [Locale.Language(identifier: "en-US")] }
            let t = ContinuousClock.now
            let r = (try? await req.perform(on: cap.image, orientation: .up)) ?? []
            let d = ContinuousClock.now - t
            print(name, "ms", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15, "lines", r.count,
                  String(format: "mb %.1f", footprintMB()))
        }
        for frac in [Float(0.01), 0.005, 0.003] {
            var req = RecognizeTextRequest()
            req.recognitionLevel = .fast
            req.automaticallyDetectsLanguage = true
            req.minimumTextHeightFraction = frac
            let t = ContinuousClock.now
            let r = (try? await req.perform(on: cap.image, orientation: .up)) ?? []
            let d = ContinuousClock.now - t
            print("fast-min-\(frac) ms", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15, "lines", r.count)
        }
        for (name, syms) in [("qr", [BarcodeSymbology.qr]), ("qr+3", [.qr, .aztec, .dataMatrix, .pdf417]), ("qr-again", [.qr])] {
            var req = DetectBarcodesRequest()
            req.symbologies = syms
            let t = ContinuousClock.now
            let r = (try? await req.perform(on: cap.image, orientation: .up)) ?? []
            let d = ContinuousClock.now - t
            print(name, "ms", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15, "codes", r.count)
        }
        var full = RecognizeTextRequest()
        full.automaticallyDetectsLanguage = true
        full.usesLanguageCorrection = true
        let t = ContinuousClock.now
        _ = try? await full.perform(on: cap.image, orientation: .up)
        let d = ContinuousClock.now - t
        print("accurate-auto-correction ms", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15)
    }

    static func timeOCR(capture: CaptureService) async -> Double {
        let display = DisplayInfo.containingMouse()
        guard let cap = try? await capture.captureDisplay(display, showsCursor: false) else { return -1 }
        let start = ContinuousClock.now
        let timeout = Double(ProcessInfo.processInfo.environment["SNAPLINE_OCR_TIMEOUT"] ?? "") ?? 3
        let r = ProcessInfo.processInfo.environment["SNAPLINE_OCR_INPROCESS"] != nil
            ? await Recognizer.recognize(cap.image, language: nil, timeout: .seconds(timeout))
            : await OCRProcess.recognize(cap.image, language: nil)
        print("lines", r.lines.count)
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    /// `--editor-selftest`: opens and closes an editor on a full-display capture 3 times and
    /// prints open time plus memory footprint before and after, then exits.
    func runEditorSelfTest() {
        Task {
            await capture.warmUp()
            try? await Task.sleep(for: .seconds(1))
            var lines = [String(format: "footprint-idle-mb=%.1f", Self.footprintMB())]
            for _ in 0..<3 {
                if let line = await openAndCloseEditorOnce() { lines.append(line) }
                try? await Task.sleep(for: .milliseconds(800))
                lines.append(String(format: "footprint-closed-mb=%.1f", Self.footprintMB()))
            }
            print(lines.joined(separator: "\n"))
            if ProcessInfo.processInfo.environment["SNAPLINE_STAY"] == nil { exit(0) }
        }
    }

    /// Kept in its own scope so the capture and editor are released before memory is measured.
    func openAndCloseEditorOnce() async -> String? {
        let display = DisplayInfo.containingMouse()
        guard let cap = try? await capture.captureDisplay(display, showsCursor: false) else { return nil }
        let start = ContinuousClock.now
        weak var weakEditor: EditorWindowController?
        do {
            let editor = coordinator!.openEditor(cap.image, scale: display.scale)
            weakEditor = editor
        }
        try? await Task.sleep(for: .milliseconds(10))
        let d = ContinuousClock.now - start
        var line = String(format: "editor-open-ms<=%.1f footprint-open-mb=%.1f",
                          Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000, Self.footprintMB())
        // Every annotation kind plus 10 blurs (each 600×400 px), as a heavy editing session.
        let which = ProcessInfo.processInfo.environment["SNAPLINE_ANNOT"] ?? "all"
        if let editor = weakEditor {
            for a in Self.gallery() where which == "all" || (which == "gallery") || (which == "magnifier" && { if case .magnifier = a.shape { true } else { false } }())
                || (which == "highlight" && { if case .highlight = a.shape { true } else { false } }()) { editor.apply(.add(a)) }
            let t0 = ContinuousClock.now
            defer {
                let d = ContinuousClock.now - t0
                line += String(format: " ten-blurs-ms=%.0f", Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000)
            }
            for i in 0..<10 where which == "all" || which == "conceal" {
                var s = AnnotationStyle.default
                s.sizeStep = i % 8
                let r = CGRect(x: 100 + i * 250, y: 300 + (i % 3) * 400, width: 600, height: 400)
                let modes: [ConcealMode] = switch ProcessInfo.processInfo.environment["SNAPLINE_MODE"] {
                case "blur": [.blur]
                case "pixelate": [.pixelate]
                case "erase": [.erase]
                default: [.blur, .pixelate, .erase]
                }
                editor.apply(.add(Annotation(id: UUID(), shape: .conceal(r, mode: modes[i % modes.count], regions: []), style: s)))
            }
        }
        if which == "all", let editor = weakEditor {
            if ProcessInfo.processInfo.environment["SNAPLINE_PLAIN"] == nil {
                var b = Backdrop.default
                if let v = ProcessInfo.processInfo.environment["SNAPLINE_INNER"].flatMap(Double.init) { b.innerRadius = v }
                if let v = ProcessInfo.processInfo.environment["SNAPLINE_SHADOW"].flatMap(Double.init) { b.shadow = v }
                editor.apply(.backdrop(old: nil, new: b))
            }
            let t = ContinuousClock.now
            if ProcessInfo.processInfo.environment["SNAPLINE_NOEXPORT"] == nil { _ = editor.exportImage() }
            let d = ContinuousClock.now - t
            line += String(format: " export-with-backdrop-ms=%.0f", Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000)
        }
        try? await Task.sleep(for: .milliseconds(1500))
        line += String(format: " footprint-annotated-mb=%.1f", Self.footprintMB())
        try? await Task.sleep(for: .milliseconds(300))
        weakEditor?.close()
        try? await Task.sleep(for: .milliseconds(300))
        return line + (weakEditor == nil ? " released=yes" : " released=NO")
    }

    /// `--editor-snapshot`: opens an editor on a screen capture, screenshots the editor window
    /// itself to editor-snapshot.png in the build folder and exits. Checks the UI's look.
    func runEditorSnapshot() {
        let url = Self.buildDir.appending(path: "editor-snapshot.png")
        Task {
            await capture.warmUp()
            let display = DisplayInfo.containingMouse()
            guard let cap = try? await capture.captureDisplay(display, showsCursor: false) else { exit(1) }
            let editor = coordinator!.openEditor(cap.image, scale: display.scale)
            if CommandLine.arguments.contains("--rect") {
                for a in Self.gallery() { editor.apply(.add(a)) }
            }
            try? await Task.sleep(for: .milliseconds(900))
            guard let id = editor.window.map({ CGWindowID($0.windowNumber) }),
                  let shot = try? await capture.captureWindow(id: id, ignoreShadow: true, showsCursor: false),
                  let data = try? ImageEncoder.encode(shot, as: .png, downscaleTo1x: false, scale: 1) else { exit(2) }
            try? data.write(to: url)
            print("wrote \(url.path) \(shot.width)x\(shot.height)")
            // The same editor with a backdrop, through the Backdrop tool.
            editor.currentTool = .backdrop
            try? await Task.sleep(for: .milliseconds(700))
            if let b = try? await capture.captureWindow(id: id, ignoreShadow: true, showsCursor: false),
               let d = try? ImageEncoder.encode(b, as: .png, downscaleTo1x: false, scale: 1) {
                try? d.write(to: url.deletingLastPathComponent().appending(path: "backdrop-snapshot.png"))
                print("wrote backdrop-snapshot.png")
            }
            // The post-capture thumbnail, on its own.
            ThumbnailPanel.show(image: cap.image, scale: display.scale, hide: .manual, fileName: { "x" },
                                actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
            try? await Task.sleep(for: .milliseconds(500))
            if let thumb = NSApp.windows.first(where: { $0.isVisible && $0 is NSPanel && $0.level == .floating }),
               let t = try? await capture.captureWindow(id: CGWindowID(thumb.windowNumber), ignoreShadow: false, showsCursor: false),
               let d = try? ImageEncoder.encode(t, as: .png, downscaleTo1x: false, scale: 1) {
                try? d.write(to: url.deletingLastPathComponent().appending(path: "thumbnail-snapshot.png"))
                print("wrote thumbnail-snapshot.png")
            }
            ThumbnailPanel.dismiss()
            // A pin of part of the capture, at 100% and then zoomed.
            let before = Self.footprintMB()
            if let part = cap.image.cropping(to: CGRect(x: 200, y: 200, width: 1000, height: 640)) {
                let pin = PinManager.shared.pin(ImageCopy.region(part, pixelRect: CGRect(x: 0, y: 0, width: 1000, height: 640)) ?? part,
                                                scale: display.scale, actions: PinActions(edit: { _, _ in }, fileName: { "x" }))
                try? await Task.sleep(for: .milliseconds(500))
                if let w = pin.window, let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: false, showsCursor: false),
                   let d = try? ImageEncoder.encode(shot, as: .png, downscaleTo1x: false, scale: 1) {
                    try? d.write(to: url.deletingLastPathComponent().appending(path: "pin-snapshot.png"))
                    print("wrote pin-snapshot.png \(shot.width)x\(shot.height)")
                }
                pin.close()
            }
            try? await Task.sleep(for: .milliseconds(800))
            print(String(format: "pin-footprint-before-mb=%.1f after-close-mb=%.1f pins=%d", before, Self.footprintMB(), PinManager.shared.count))
            exit(0)
        }
    }

    /// One of each annotation style, laid out in a grid (image pixels), for eyeballing snapshots.
    static func gallery() -> [Annotation] {
        func style(_ edit: (inout AnnotationStyle) -> Void) -> AnnotationStyle {
            var s = AnnotationStyle.default
            edit(&s)
            return s
        }
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        return [
            Annotation(id: UUID(), shape: .rect(CGRect(x: 200, y: 200, width: 400, height: 240)), style: .default),
            Annotation(id: UUID(), shape: .rect(CGRect(x: 700, y: 200, width: 400, height: 240)), style: style { $0.fill = .handDrawn }),
            Annotation(id: UUID(), shape: .oval(CGRect(x: 1200, y: 200, width: 400, height: 240)), style: style { $0.fill = .translucent; $0.color = RGBAColor.palette[2] }),
            Annotation(id: UUID(), shape: .arrow(from: p(200, 700), to: p(600, 550)), style: .default),
            Annotation(id: UUID(), shape: .arrow(from: p(700, 700), to: p(1100, 550), control: p(800, 520)), style: style { $0.arrow = .curved }),
            Annotation(id: UUID(), shape: .arrow(from: p(1200, 700), to: p(1600, 550)), style: style { $0.arrow = .double; $0.color = RGBAColor.palette[1] }),
            Annotation(id: UUID(), shape: .arrow(from: p(1700, 700), to: p(2100, 550)), style: style { $0.arrow = .handDrawn; $0.sizeStep = 4 }),
            Annotation(id: UUID(), shape: .text(origin: p(200, 850), string: "Plain text"), style: style { $0.sizeStep = 4 }),
            Annotation(id: UUID(), shape: .text(origin: p(700, 850), string: "Background"), style: style { $0.sizeStep = 4; $0.text = .background }),
            Annotation(id: UUID(), shape: .text(origin: p(1300, 850), string: "Outline"), style: style { $0.sizeStep = 4; $0.text = .outline }),
            Annotation(id: UUID(), shape: .text(origin: p(1800, 850), string: "Light"), style: style { $0.sizeStep = 4; $0.text = .background; $0.color = RGBAColor.palette[6] }),
            Annotation(id: UUID(), shape: .highlight(CGRect(x: 200, y: 1050, width: 500, height: 60)), style: style { $0.color = RGBAColor.highlighterPalette[0] }),
            Annotation(id: UUID(), shape: .highlight(CGRect(x: 750, y: 1050, width: 500, height: 60)), style: style { $0.color = RGBAColor.highlighterPalette[4] }),
            Annotation(id: UUID(), shape: .counter(center: p(1400, 1080), number: 1), style: .default),
            Annotation(id: UUID(), shape: .counter(center: p(1500, 1080), number: 2), style: style { $0.color = RGBAColor.palette[6]; $0.sizeStep = 4 }),
            Annotation(id: UUID(), shape: .counter(center: p(1620, 1080), number: 12), style: style { $0.color = RGBAColor.palette[2] }),
            Annotation(id: UUID(), shape: .spotlight(CGRect(x: 150, y: 150, width: 2100, height: 1050), oval: false), style: .default),
            Annotation(id: UUID(), shape: .ruler(from: p(200, 1250), to: p(900, 1250), label: "700 px"), style: .default),
            Annotation(id: UUID(), shape: .ruler(from: p(1000, 1180), to: p(1000, 1400), label: "110 pt"), style: style { $0.color = RGBAColor.palette[2] }),
            Annotation(id: UUID(), shape: .magnifier(center: p(2700, 300), radius: 110, zoom: 2), style: .default),
        ]
    }

    /// `--settings-snapshot`: screenshots the Settings window on each tab into the build cache.
    func runSettingsSnapshot() {
        Task {
            await capture.warmUp()
            SettingsWindowController.show(hotkeys: hotkeys)
            let dir = Self.buildDir
            for tab in 0..<5 {
                SettingsWindowController.selectTabForSelfTest(tab)
                try? await Task.sleep(for: .milliseconds(700))
                guard let w = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }),
                      let shot = try? await capture.captureWindow(id: CGWindowID(w.windowNumber), ignoreShadow: true, showsCursor: false),
                      let data = try? ImageEncoder.encode(shot, as: .png, downscaleTo1x: false, scale: 1) else { exit(2) }
                try? data.write(to: dir.appending(path: "settings-\(tab).png"))
            }
            print("wrote settings-0.png settings-1.png settings-2.png settings-3.png settings-4.png")
            exit(0)
        }
    }

    /// The build folder the self-test app sits in (output files go next to it).
    static var buildDir: URL { Bundle.main.bundleURL.deletingLastPathComponent() }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    /// `--flow-selftest`: a real area capture driven by injected pointer input (moves, then a
    /// drag), timed stage by stage until the editor window is on screen (as WindowServer sees
    /// it); with the thumbnail chosen, through the card and an injected Enter.
    /// SNAPLINE_IDLE=<seconds> waits first, to measure a capture after the app sat idle.
    func runFlowSelfTest() {
        Task {
            await capture.warmUp()
            let idle = ProcessInfo.processInfo.environment["SNAPLINE_IDLE"].flatMap(Double.init) ?? 1
            try? await Task.sleep(for: .seconds(idle))
            func cpuMs() -> Double {
                var u = rusage(); getrusage(RUSAGE_SELF, &u)
                return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000
            }
            let pid = getpid()
            // With the thumbnail (the default), mouse-up shows the card and Enter opens the editor.
            let viaCard = settings.areaPresentation == .thumbnail
            // The capture's after-capture copy goes to a pasteboard of the test's own, not the user's clipboard.
            coordinator?.pasteboard = NSPasteboard(name: .init("dev.snapline.selftest.flow"))
            let cardLayer = Int(CGWindowLevelForKey(.floatingWindow))
            let watcher = Thread {
                let until = Date().addingTimeInterval(20)
                var cardSeen = !viaCard
                while Date() < until {
                    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                        .filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }
                    if !cardSeen, list.contains(where: { ($0[kCGWindowLayer as String] as? Int) == cardLayer }) {
                        FlowTrace.mark("CARD ON SCREEN (WindowServer)")
                        cardSeen = true
                    }
                    if list.contains(where: { ($0[kCGWindowLayer as String] as? Int) == 0
                        && (($0[kCGWindowBounds as String] as? [String: Any])?["Width"] as? Double ?? 0) > 300 }) {
                        FlowTrace.mark("EDITOR WINDOW ON SCREEN (WindowServer)")
                        return
                    }
                    usleep(3000)
                }
            }
            let fp0 = Self.footprintMB(), cpu0 = cpuMs()
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            FlowTrace.begin()
            FlowTrace.mark(String(format: "trigger (footprint %.0f MB), after area capture: %@", fp0, viaCard ? "thumbnail" : "editor"))
            let flow = Task { await coordinator!.perform(.area, triggeredAt: .now) }
            try? await Task.sleep(for: .milliseconds(800))
            if let hold = ProcessInfo.processInfo.environment["SNAPLINE_HOLD"].flatMap(Double.init) {
                FlowTrace.mark("holding overlay still")
                try? await Task.sleep(for: .seconds(hold))
                FlowTrace.mark("hold over")
            }
            let cpu1 = cpuMs()
            FlowTrace.mark(String(format: "overlay settled (footprint %.0f MB, cpu so far %.0f ms)", Self.footprintMB(), cpu1 - cpu0))
            // Main-thread CPU spent handling the injected events themselves (thread CPU clock).
            func threadMs() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
            var hoverHandle = 0.0, dragHandle = 0.0
            for i in 0..<120 {   // 1 s of hovering at 120 Hz
                let t = threadMs()
                overlay!.injectForSelfTest(kind: 0, at: CGPoint(x: 500 + CGFloat(i) * 3, y: 700 - CGFloat(i) * 2))
                hoverHandle += threadMs() - t
                try? await Task.sleep(for: .milliseconds(8))
            }
            let cpu2 = cpuMs()
            FlowTrace.mark(String(format: "hover done: cpu %.0f ms over ~1 s of moves (handling %.1f ms)", cpu2 - cpu1, hoverHandle))
            overlay!.injectForSelfTest(kind: 1, at: CGPoint(x: 600, y: 700))
            for i in 1...120 {
                let t = threadMs()
                overlay!.injectForSelfTest(kind: 2, at: CGPoint(x: 600 + CGFloat(i) * 5, y: 700 - CGFloat(i) * 3.5))
                dragHandle += threadMs() - t
                try? await Task.sleep(for: .milliseconds(8))
            }
            let cpu3 = cpuMs()
            FlowTrace.mark(String(format: "drag done: cpu %.0f ms over ~1 s of drag (handling %.1f ms)", cpu3 - cpu2, dragHandle))
            watcher.start()
            overlay!.injectForSelfTest(kind: 3, at: CGPoint(x: 1200, y: 280))
            await flow.value
            FlowTrace.mark("perform returned")
            if viaCard {
                try? await Task.sleep(for: .milliseconds(500))
                FlowTrace.mark(Self.cardKeyCheck(frontmostBefore: frontmost))
                FlowTrace.mark(String(format: "card up (footprint %.0f MB); Enter via the card's hot key handler", Self.footprintMB()))
                let enter = Self.pressCardHotKey(36, via: hotkeys)
                FlowTrace.mark(enter)
                // Fires once the run-loop turn that built the editor has laid out, drawn and committed it.
                CATransaction.setCompletionBlock { FlowTrace.mark("editor first frame committed") }
            }
            try? await Task.sleep(for: .seconds(1))
            let cpu4 = cpuMs()
            FlowTrace.mark(String(format: "+1 s (footprint %.0f MB, cpu since mouse-up %.0f ms incl. watcher)", Self.footprintMB(), cpu4 - cpu3))
            try? await Task.sleep(for: .seconds(2))
            FlowTrace.mark(String(format: "+3 s (footprint %.0f MB, cpu in last 2 s %.0f ms)", Self.footprintMB(), cpuMs() - cpu4))
            print(FlowTrace.dump())
            NSApp.windows.filter { $0.windowController is EditorWindowController }.forEach { $0.close() }
            try? await Task.sleep(for: .milliseconds(300))
            print(await self.flowCoverage())
            for w in NSApp.windows where w.isVisible { w.close() }
            exit(0)
        }
    }

    /// The card and the keyboard, with the card up. Proves, inside Inlay: the card isn't key and
    /// refuses key even when asked (as a click would ask), Inlay has no key window at all, Return,
    /// Enter and Esc are held as hot keys, and a stray key sent through `NSApp.sendEvent` runs no
    /// card action and leaves the card up. It can't prove the other app received the key: that
    /// needs a second app and posted events. It rests on the window server's rule that keystrokes
    /// go only to the key window, which no Inlay window is.
    static func cardKeyCheck(frontmostBefore: pid_t?) -> String {
        guard let card = ThumbnailPanel.windowForSelfTest else { return "card-keys FAIL: no card" }
        let keyAtShow = card.isKeyWindow
        card.makeKey()
        let keyWhenAsked = card.isKeyWindow
        let ran = ThumbnailPanel.actionsPerformedForSelfTest
        let stray = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: card.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                                     isARepeat: false, keyCode: 0)!
        NSApp.sendEvent(stray)
        let actedOn = ThumbnailPanel.actionsPerformedForSelfTest != ran || !ThumbnailPanel.isShowing
        let held = ThumbnailPanel.grabbedKeyCountForSelfTest
        let hint = ThumbnailPanel.keyHintShownForSelfTest
        let monitors = ThumbnailPanel.installedWatchCountForSelfTest
        let pass = !keyAtShow && !keyWhenAsked && NSApp.keyWindow == nil && held == ThumbnailPanel.keyCodeCount && !actedOn && hint
            && monitors >= 4
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return "card-keys \(pass ? "PASS" : "FAIL"): key=\(keyAtShow) key-after-makeKey=\(keyWhenAsked) "
            + "snapline-key-window=\(NSApp.keyWindow == nil ? "none" : "SOME") hotkeys-held=\(held)/\(ThumbnailPanel.keyCodeCount) "
            + "key-hint=\(hint) monitors=\(monitors) stray-key-acted-on=\(actedOn) frontmost-unchanged=\(front == frontmostBefore) snapline-active=\(NSApp.isActive)"
    }

    /// Presses the card's key the way the system does: a hot-key event for the id the card
    /// registered, through `HotkeyCenter`'s installed Carbon handler and the card's own callback.
    static func pressCardHotKey(_ keyCode: UInt16, via hotkeys: HotkeyCenter) -> String {
        guard let id = ThumbnailPanel.hotKeyIDForSelfTest(keyCode) else { return "card-hotkey FAIL: key \(keyCode) not held" }
        let ran = ThumbnailPanel.actionsPerformedForSelfTest
        let status = hotkeys.sendHotKeyEventForSelfTest(id: id)
        let acted = ThumbnailPanel.actionsPerformedForSelfTest == ran + 1 && !ThumbnailPanel.isShowing
        return "card-hotkey \(status == noErr && acted ? "PASS" : "FAIL"): key \(keyCode) as hot key \(id), "
            + "carbon-status=\(status) card-acted=\(acted) hotkeys-released=\(ThumbnailPanel.grabbedKeyCountForSelfTest == 0)"
    }

    /// `--overlay-selftest`: opens and cancels the overlay 5 times, prints latencies, exits.
    func runOverlaySelfTest() {
        Task {
            await capture.warmUp()
            try? await Task.sleep(for: .milliseconds(500))
            var lines: [String] = []
            for _ in 0..<5 {
                guard let overlay else { break }
                let t = ContinuousClock.now
                let run = Task { await overlay.run(mode: .area, showsCursor: false, triggeredAt: t) }
                try? await Task.sleep(for: .milliseconds(350))
                overlay.cancel()
                _ = await run.value
                lines.append(String(format: "overlay-latency-ms=%.1f", overlay.lastLatencyMs ?? -1))
                try? await Task.sleep(for: .milliseconds(200))
            }
            if let overlay { lines += await Self.overlayKeyChecks(overlay) }
            print(lines.joined(separator: "\n"))
            exit(0)
        }
    }

    /// The overlay's keys and modifiers, driven through its injection hooks (no posted events, and
    /// in this build ⌘ precision never moves the real pointer). One PASS/FAIL line per check.
    static func overlayKeyChecks(_ overlay: OverlayController) async -> [String] {
        var lines: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            lines.append("overlay-keys \(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": " + detail())")
        }
        func near(_ a: CGRect?, _ b: CGRect) -> Bool {
            guard let a else { return false }
            return abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
        }
        // Area mode: loupe toggle, zoom, Space-move mid-drag, nudges, Shift square, ⌘ precision.
        var run = Task { await overlay.run(mode: .area, showsCursor: false, triggeredAt: .now) }
        try? await Task.sleep(for: .milliseconds(400))
        overlay.injectForSelfTest(kind: 0, at: CGPoint(x: 500, y: 400))
        overlay.injectKeyForSelfTest(37)
        check("L hides the loupe", overlay.stateForSelfTest.contains("loupe=false"), overlay.stateForSelfTest)
        overlay.injectKeyForSelfTest(37)
        check("L shows it again", overlay.stateForSelfTest.contains("loupe=true"), overlay.stateForSelfTest)
        overlay.injectKeyForSelfTest(6)
        overlay.injectForSelfTest(kind: 0, at: CGPoint(x: 520, y: 410))
        check("Z held zooms", overlay.stateForSelfTest.contains("zoomed=true"), overlay.stateForSelfTest)
        overlay.injectKeyForSelfTest(6, up: true)
        check("Z released unzooms", overlay.stateForSelfTest.contains("zoomed=false"), overlay.stateForSelfTest)
        overlay.injectKeyForSelfTest(13, characters: "z")             // AZERTY: Z sits at US W
        check("Z by its letter zooms (AZERTY)", overlay.stateForSelfTest.contains("zoomed=true"), overlay.stateForSelfTest)
        overlay.injectKeyForSelfTest(13, up: true)
        check("that key's release unzooms", overlay.stateForSelfTest.contains("zoomed=false"), overlay.stateForSelfTest)
        overlay.injectKeyForSelfTest(37, characters: "д")             // Russian: L by its US position
        check("L by position on a non-Latin layout", overlay.stateForSelfTest.contains("loupe=false"), overlay.stateForSelfTest)
        overlay.injectKeyForSelfTest(37, characters: "д")
        overlay.injectForSelfTest(kind: 1, at: CGPoint(x: 600, y: 500))
        overlay.injectForSelfTest(kind: 2, at: CGPoint(x: 700, y: 450))
        check("drag selects", near(overlay.selectionForSelfTest, CGRect(x: 600, y: 450, width: 100, height: 50)), "\(String(describing: overlay.selectionForSelfTest))")
        overlay.injectKeyForSelfTest(49)
        overlay.injectForSelfTest(kind: 2, at: CGPoint(x: 750, y: 480))
        check("Space mid-drag moves", near(overlay.selectionForSelfTest, CGRect(x: 650, y: 480, width: 100, height: 50)), "\(String(describing: overlay.selectionForSelfTest))")
        check("Space mid-drag keeps area mode", overlay.stateForSelfTest.contains("mode=area"), overlay.stateForSelfTest)
        overlay.injectKeyForSelfTest(49, up: true)
        overlay.injectForSelfTest(kind: 2, at: CGPoint(x: 770, y: 480))
        check("Space released resizes", near(overlay.selectionForSelfTest, CGRect(x: 650, y: 480, width: 120, height: 50)), "\(String(describing: overlay.selectionForSelfTest))")
        overlay.injectKeyForSelfTest(124, flags: .option)
        overlay.injectKeyForSelfTest(2)
        check("⌥→ then D nudge 11 pt", near(overlay.selectionForSelfTest, CGRect(x: 661, y: 480, width: 120, height: 50)), "\(String(describing: overlay.selectionForSelfTest))")
        overlay.injectKeyForSelfTest(13, flags: .shift)
        check("⇧W grows by 1 pt", near(overlay.selectionForSelfTest, CGRect(x: 661, y: 480, width: 120, height: 51)), "\(String(describing: overlay.selectionForSelfTest))")
        overlay.injectKeyForSelfTest(6, characters: "w")              // AZERTY: W sits at US Z
        check("W by its letter nudges (AZERTY)", near(overlay.selectionForSelfTest, CGRect(x: 661, y: 481, width: 120, height: 51)), "\(String(describing: overlay.selectionForSelfTest))")
        overlay.injectForSelfTest(kind: 3, at: CGPoint(x: 770, y: 480))   // ends the run: an area result
        _ = await run.value
        try? await Task.sleep(for: .milliseconds(300))

        run = Task { await overlay.run(mode: .area, showsCursor: false, triggeredAt: .now) }
        try? await Task.sleep(for: .milliseconds(400))
        overlay.injectForSelfTest(kind: 0, at: CGPoint(x: 400, y: 400))
        overlay.injectForSelfTest(kind: 1, at: CGPoint(x: 400, y: 400))
        overlay.injectForSelfTest(kind: 2, at: CGPoint(x: 500, y: 460))
        overlay.injectFlagsForSelfTest(.shift)
        check("Shift squares at once", near(overlay.selectionForSelfTest, CGRect(x: 400, y: 400, width: 100, height: 100)), "\(String(describing: overlay.selectionForSelfTest))")
        overlay.injectFlagsForSelfTest([])
        check("Shift up unsquares", near(overlay.selectionForSelfTest, CGRect(x: 400, y: 400, width: 100, height: 60)), "\(String(describing: overlay.selectionForSelfTest))")
        overlay.injectFlagsForSelfTest(.command)
        overlay.injectForSelfTest(kind: 2, at: CGPoint(x: 540, y: 460))
        check("⌘ moves at a quarter speed", overlay.pointerForSelfTest == CGPoint(x: 510, y: 460)
              && near(overlay.selectionForSelfTest, CGRect(x: 400, y: 400, width: 110, height: 60)),
              "pointer \(String(describing: overlay.pointerForSelfTest)) selection \(String(describing: overlay.selectionForSelfTest))")
        overlay.injectFlagsForSelfTest([])
        check("⌘ up: full speed", overlay.stateForSelfTest.contains("precision=false"), overlay.stateForSelfTest)
        overlay.injectFlagsForSelfTest(.command)
        overlay.injectForSelfTest(kind: 2, at: CGPoint(x: 560, y: 460), flags: [])   // ⌘'s key-up was missed
        check("a drag without ⌘ ends precision", overlay.stateForSelfTest.contains("precision=false"), overlay.stateForSelfTest)
        overlay.injectFlagsForSelfTest(.command)
        overlay.injectKeyForSelfTest(6)
        overlay.resignForSelfTest()                                   // another app takes the keyboard
        check("losing the keyboard ends precision and zoom", overlay.stateForSelfTest.contains("precision=false")
              && overlay.stateForSelfTest.contains("zoomed=false"), overlay.stateForSelfTest)
        overlay.injectFlagsForSelfTest([])
        overlay.injectKeyForSelfTest(53)
        _ = await run.value
        try? await Task.sleep(for: .milliseconds(300))

        // The capture hotkey's ⌘, still held as the overlay appears, doesn't slow the pointer.
        run = Task { await overlay.run(mode: .area, showsCursor: false, triggeredAt: .now) }
        try? await Task.sleep(for: .milliseconds(400))
        overlay.commandHeldAtStartForSelfTest()
        overlay.injectForSelfTest(kind: 0, at: CGPoint(x: 300, y: 300))
        overlay.injectFlagsForSelfTest([.command, .shift])
        check("the hotkey's ⌘ doesn't engage precision", overlay.stateForSelfTest.contains("precision=false"), overlay.stateForSelfTest)
        overlay.injectFlagsForSelfTest([])
        overlay.injectFlagsForSelfTest(.command)
        check("a ⌘ pressed in the overlay does", overlay.stateForSelfTest.contains("precision=true"), overlay.stateForSelfTest)
        overlay.injectFlagsForSelfTest([])
        overlay.injectKeyForSelfTest(53)
        _ = await run.value
        try? await Task.sleep(for: .milliseconds(300))

        // Space with a still pointer: window mode hit-tests where the pointer is, at once.
        run = Task { await overlay.run(mode: .area, showsCursor: false, triggeredAt: .now) }
        try? await Task.sleep(for: .milliseconds(400))
        let display = DisplayInfo.containingMouse()
        let local = CGPoint(x: display.appKitFrame.width / 2, y: display.appKitFrame.height / 2)
        overlay.injectForSelfTest(kind: 0, at: local)
        overlay.injectKeyForSelfTest(49)
        let cg = CGPoint(x: display.appKitFrame.minX + local.x, y: DisplayInfo.primaryHeight - (display.appKitFrame.minY + local.y))
        let expected = WindowHitTester.window(at: cg, in: WindowHitTester.candidates(), excludingPID: getpid())?.id
        check("Space then still pointer: window mode", overlay.stateForSelfTest.contains("mode=window"), overlay.stateForSelfTest)
        check("highlight without a move", overlay.hoveredWindowForSelfTest == expected,
              "hovered \(String(describing: overlay.hoveredWindowForSelfTest)) expected \(String(describing: expected))")
        if expected != nil {
            overlay.injectKeyForSelfTest(36)
            let result = await run.value
            if case .window(let id) = result { check("Return captures that window", id == expected, "got \(id)") }
            else { check("Return captures that window", false, "\(result)") }
        } else {
            lines.append("overlay-keys SKIP Return: no window under the screen's centre")
            overlay.cancel()
            _ = await run.value
        }
        return lines
    }
}

/// The scroll self-test's page: lines of word-like blocks, drawn once into the layer.
final class FlippedPage: NSView {
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.98, alpha: 1).setFill()
        dirtyRect.fill()
        var state: UInt64 = 7
        func next(_ n: Int) -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int((state >> 33) % UInt64(n)) }
        var y: CGFloat = 0
        while y < bounds.height {
            var x: CGFloat = CGFloat(10 + next(20))
            let g = CGFloat(20 + next(80)) / 255
            NSColor(white: g, alpha: 1).setFill()
            while x < bounds.width - 20 {
                let w = CGFloat(8 + next(50))
                CGRect(x: x, y: y, width: min(w, bounds.width - 20 - x), height: 9).fill()
                x += w + 5 + CGFloat(next(8))
            }
            y += 9 + 5 + CGFloat(next(12))
        }
    }
}
#endif
