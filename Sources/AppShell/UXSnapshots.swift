#if SNAPLINE_SELFTEST
import AppKit
import Annotations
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
            note("screen visible=\(screen.visibleFrame) scale=\(scale) appearance=\(NSApp.effectiveAppearance.name.rawValue) (editor-dark-* force darkAqua, editor-light-* aqua)")
            // Image sizes in pixels: small, Shottr's reference (1686x970), large, tall, wide.
            let cases: [(String, Int, Int)] = [("small", 320, 180), ("medium", 1686, 970), ("large", 3600, 2200),
                                               ("tall", 700, 2600), ("wide", 2800, 260)]
            // Plus the medium image in an editor narrowed to 640 pt with the options panel showing
            // (the view keeps its top-left and margin), and narrowed to the window's minimum width;
            // the medium image with the Arrow tool (its options float over the canvas's top right;
            // the window never changes size for them); and the small image with Counter, a tool from
            // the overflow, which the "…" button then shows. Then the Backdrop options (at the
            // reference size, the minimum width and on the small image), the longest options (Arrow,
            // and Ruler's hint) at the minimum width, and the reference image zoomed to 250% before
            // picking Arrow. Then the transitions: the small image through Backdrop → Arrow → Select
            // (the window follows the framed image, then the plain one), and the minimum width at
            // 1600% (the compact size and zoom readout, its slot fixed). Then the Backdrop options
            // widened to two rows and narrowed to 600 pt while they show (they re-flow to three).
            // Then in the dark appearance: the reference with the toolbar, the narrow window with its
            // "…" menu open, and the Backdrop options; and the same in the light one, plus the Arrow and
            // Blur options. Last, the reference with annotations made through the document:
            // every tool's rendering, one selected with its handles; then spotlights and an erase.
            // Then object removal (an area selected in Select & Crop, then Delete: the yellow button
            // is erased into the page), a rectangle copied and pasted twice (the last paste selected),
            // and the annotated reference turned clockwise (the window re-fits the tall image).
            // Round 9: Blur's modes at the minimum width in the light appearance (icons there; words
            // in the wider blur shots). Round 10: the options folded into their tab (Arrow).
            // Round 11 (lane a): the canvas extending past the image. Zoomed out to 50%, a rectangle drawn
            // in the empty space right of the image and an arrow from the image to it (the image keeps
            // its place; the canvas past it is a checkerboard), dark and light; then with a Backdrop,
            // which wraps the extended canvas. Their exports are written too.
            // Round 12 (lane b): the compact panel on the small and wide captures with Arrow and Blur (folded
            // to a tab where the image is shorter than three panels), the Backdrop at the window's minimum
            // height (folded rather than covering the canvas), Blur's "…" pixelate menu, and a shape
            // selected with Select & Crop (the image's place before and after, which must match).
            let extra = [("narrow", 1686, 970), ("minimum", 1686, 970), ("optionsbar", 1686, 970), ("overflowtool", 320, 180),
                         ("backdrop", 1686, 970), ("backdrop-minimum", 1686, 970), ("backdrop-small", 320, 180),
                         ("arrow-minimum", 1686, 970), ("ruler-minimum", 1686, 970), ("zoomed", 1686, 970),
                         ("backdrop-select-small", 320, 180), ("zoomed-minimum", 1686, 970),
                         ("backdrop-600", 1686, 970), ("dark-toolbar", 1686, 970), ("dark-narrow", 1686, 970), ("dark-backdrop", 1686, 970),
                         ("blur", 1686, 970), ("blur-minimum", 1686, 970),
                         ("light-toolbar", 1686, 970), ("light-narrow", 1686, 970), ("light-optionsbar", 1686, 970),
                         ("light-blur", 1686, 970), ("light-backdrop", 1686, 970), ("annotated", 1686, 970), ("annotated-effects", 1686, 970),
                         ("removed", 1686, 970), ("pasted", 1686, 970), ("rotated", 1686, 970),
                         ("light-blur-minimum", 1686, 970), ("folded", 1686, 970),
                         ("extended", 1686, 970), ("light-extended", 1686, 970), ("extended-backdrop", 1686, 970),
                         ("small-arrow", 320, 180), ("small-blur", 320, 180), ("wide-arrow", 2800, 260), ("wide-blur", 2800, 260),
                         ("backdrop-short", 1686, 970), ("blur-more", 1686, 970), ("light-blur-more", 1686, 970), ("select-still", 1686, 970),
                         ("strip-arrow", 1686, 100)] + Self.round13a + Self.round14f + Self.round15 + Self.round16Callouts
            let tools: [String: Tool] = ["optionsbar": .arrow, "overflowtool": .counter, "backdrop": .backdrop, "backdrop-minimum": .backdrop,
                                         "backdrop-small": .backdrop, "arrow-minimum": .arrow, "ruler-minimum": .ruler, "zoomed": .arrow,
                                         "dark-backdrop": .backdrop, "blur": .blur, "blur-minimum": .blur,
                                         "light-optionsbar": .arrow, "light-blur": .blur, "light-backdrop": .backdrop,
                                         "light-blur-minimum": .blur, "folded": .arrow,
                                         "small-arrow": .arrow, "small-blur": .blur, "wide-arrow": .arrow, "wide-blur": .blur,
                                         "blur-more": .blur, "light-blur-more": .blur, "strip-arrow": .arrow]
            // `--only toast` (`make uxshots ONLY=toast`): just the toast's shots.
            let args = CommandLine.arguments
            let onlyToasts = args.firstIndex(of: "--only").map { args.dropFirst($0 + 1).first == "toast" } ?? false
            // `make uxshots ONLY=capture`: just the capture UI's (mode bar, crosshair, size pill, countdown).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "capture" }) ?? false {
                await snapCapture(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=layout`: just the layout window's, the Combine… pill and the sample collage.
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "layout" }) ?? false {
                await snapLayouts(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=compare`: just before and after's (the Compare window, its pill, the samples).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "compare" }) ?? false {
                await snapCompare(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=effects`: just the Effects tool's and the effects gallery.
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "effects" }) ?? false {
                await snapEffects(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=styles`: just per-app styles' (Settings ▸ Styles, the toast with Undo).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "styles" }) ?? false {
                await snapStyles(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=advanced`: just Settings ▸ Advanced (light and dark), e.g. its command-line rows.
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "advanced" }) ?? false {
                await snapshotHistorySettings(write: write, note: note)
                await snapAdvancedCommandLine(write: write, note: note)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=text`: just text being typed in each style (UXSnapshots+Text.swift).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "text" }) ?? false {
                await snapTextTyping(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=redact`: just Redact Sensitive Info's (the review, the toast, Settings ▸ Privacy).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "redact" }) ?? false {
                await snapRedaction(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=record`: just screen recording's (the control pill, the result card, Trim and
            // Export), plus one real recording of the self-test app's own window (UXSnapshots+Record.swift).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "record" }) ?? false {
                await snapRecording(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=pins`: just see-through pins' (UXSnapshots+Pins.swift).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "pins" }) ?? false {
                await snapPins(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=guides`: the Guide window and Store Images (light and dark), and sample exports.
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "guides" }) ?? false {
                await snapGuides(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=devices`: just the device frames' (the Backdrop's device, and the scenes).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "devices" }) ?? false {
                await snapDevices(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=onboarding`: the welcome guide's steps, light and dark (UXSnapshots+Onboarding.swift).
            if args.firstIndex(of: "--only").map({ args.dropFirst($0 + 1).first == "onboarding" }) ?? false {
                await snapOnboarding(on: screen, note: note, write: write)
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            // `make uxshots ONLY=editor15`: just round 15's editor shots.
            let onlyEditor15 = args.firstIndex(of: "--only").map { args.dropFirst($0 + 1).first == "editor15" } ?? false
            // `make uxshots ONLY=callouts`: just the zoom callouts' editor shots.
            let onlyCallouts = args.firstIndex(of: "--only").map { args.dropFirst($0 + 1).first == "callouts" } ?? false
            for (name, w, h) in onlyToasts ? [] : onlyEditor15 ? Self.round15 : onlyCallouts ? Self.round16Callouts : cases + extra {
                let img = Self.round14fImage(name, w, h) ?? Self.mockUI(width: w, height: h)
                let editor = coordinator!.openEditor(img, scale: scale)
                if name.hasPrefix("dark-") { editor.window?.appearance = NSAppearance(named: .darkAqua) }
                if name.hasPrefix("light-") { editor.window?.appearance = NSAppearance(named: .aqua) }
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
                if name == "zoomed", let win = editor.window {
                    try? await Task.sleep(for: .milliseconds(100))
                    editor.zoomForSelfTest(2.5)
                    extraNote = String(format: " height-before-tool=%.0f", win.frame.height)
                }
                if name == "zoomed-minimum" { editor.zoomForSelfTest(16) }
                if name.hasSuffix("-short"), let win = editor.window {   // the Backdrop, then the window dragged to its minimum height
                    editor.currentTool = .backdrop
                    try? await Task.sleep(for: .milliseconds(300))
                    editor.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification, object: win))
                    win.setFrame(CGRect(x: win.frame.minX, y: win.frame.maxY - win.minSize.height, width: win.frame.width, height: win.minSize.height),
                                 display: true)
                }
                if name == "select-still" {
                    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 440, y: 380, width: 240, height: 110)), style: .default)
                    editor.apply(.add(a))
                    editor.currentTool = .crop
                    try? await Task.sleep(for: .milliseconds(100))
                    let before = editor.imageOriginInWindowForSelfTest
                    editor.clickForSelfTest(at: CGPoint(x: 560, y: 380))
                    try? await Task.sleep(for: .milliseconds(100))
                    let after = editor.imageOriginInWindowForSelfTest
                    extraNote = " image-origin-before-select=\(before) after=\(after) \(before == after ? "still" : "MOVED")"
                }
                if let tool = tools[name] { editor.currentTool = tool }
                if Self.round13a.contains(where: { $0.0 == name }) { extraNote += await Self.snapRound13a(name, editor) }
                if Self.round14f.contains(where: { $0.0 == name }) { extraNote += await Self.snapRound14f(name, editor) }
                if Self.round15.contains(where: { $0.0 == name }) { extraNote += await Self.snapRound15(name, editor, write: write) }
                if Self.round16Callouts.contains(where: { $0.0 == name }) { extraNote += await Self.snapRound16Callouts(name, editor) }
                if name == "folded" { editor.foldOptionsForSelfTest(true) }
                if name.hasPrefix("annotated") { Self.annotate(editor, effects: name == "annotated-effects") }
                if name.hasSuffix("extended") || name == "extended-backdrop" {
                    try? await Task.sleep(for: .milliseconds(100))
                    editor.zoomForSelfTest(0.5)
                    editor.currentTool = .rectangle   // its options panel shows first: measured from here
                    let before = editor.imageOriginInWindowForSelfTest
                    editor.dragForSelfTest(tool: .rectangle, from: CGPoint(x: 1686 + 160, y: 330), to: CGPoint(x: 1686 + 620, y: 640))
                    editor.dragForSelfTest(tool: .arrow, from: CGPoint(x: 1380, y: 620), to: CGPoint(x: 1686 + 140, y: 500))
                    let after = editor.imageOriginInWindowForSelfTest
                    editor.currentTool = name == "extended-backdrop" ? .backdrop : .crop
                    let d = editor.editorDocument
                    extraNote = " canvas=\(d.canvasRect) output=\(d.outputSize) image-origin-before-drawing=\(before) after=\(after) "
                        + editor.fillSummaryForSelfTest
                }
                // The mock's yellow button: x 1152…1637, y 824…922 px.
                if name == "removed" { editor.removeAreaForSelfTest(CGRect(x: 1140, y: 812, width: 510, height: 122)) }
                if name == "pasted" {
                    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 440, y: 380, width: 240, height: 110)), style: .default)
                    editor.apply(.add(a))
                    await editor.copyPasteForSelfTest(a, times: 2)
                }
                if name == "rotated" {
                    Self.annotate(editor, effects: false)
                    try? await Task.sleep(for: .milliseconds(200))
                    let before = editor.window?.frame ?? .zero
                    editor.rotateForSelfTest(clockwise: true)
                    extraNote = " frame-before-turn=\(before)"
                }
                // Window heights step by step through a transition.
                let steps: [(String, @MainActor () -> Void)] = switch name {
                case "backdrop-select-small": [("backdrop", { editor.currentTool = .backdrop }), ("arrow", { editor.currentTool = .arrow }),
                                               ("select", { editor.currentTool = .crop })]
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
                    // The annotated exports too, at native pixels: what Copy and Save hand out.
                    if name.hasPrefix("annotated") || ["removed", "pasted", "rotated", "extended", "extended-backdrop"].contains(name)
                        || Self.round13aExports.contains(name) || Self.round14f.contains(where: { $0.0 == name })
                        || Self.round15Exports.contains(name) || Self.round16CalloutExports.contains(name),
                       let out = editor.exportImage() {
                        note("  export-\(name).png \(out.width)x\(out.height)px alpha=\(out.alphaInfo.rawValue)")
                        write(out, "export-\(name).png")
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
                                write(shot, name == "narrow" ? "editor-overflow.png" : "editor-\(name.dropLast("narrow".count))overflow.png")
                            }
                        }
                    }
                    if name.hasSuffix("blur-more") {
                        // Blur's "…" menu open under its segment: drawn from its own view (a window
                        // capture of a child window comes back as the whole window group, scaled
                        // down), on its own and into the editor's shot at its place.
                        let closed = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false)
                        editor.pressConcealMoreForSelfTest()
                        try? await Task.sleep(for: .milliseconds(300))
                        if let menu = win.childWindows?.first, let view = menu.contentView,
                           let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                            view.cacheDisplay(in: view.bounds, to: rep)
                            note("blur-more-menu frame=\(menu.frame) panel=\(editor.optionsPanelFrameForSelfTest ?? .zero) in window=\(win.frame)"
                                 + " inside-window=\(win.frame.contains(menu.frame))")
                            if let menuShot = rep.cgImage {
                                write(menuShot, "editor-\(name)-menu.png")
                                if let closed, let open = Self.drawing(menuShot, at: menu.frame, into: closed, of: win.frame) {
                                    write(open, "editor-\(name).png")
                                }
                            }
                        }
                    }
                    if name == "folded" { editor.foldOptionsForSelfTest(false) }   // one choice per session
                    win.close()
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if onlyEditor15 || onlyCallouts {
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
            }
            if !onlyToasts { await snapOptionsPanels(scale: scale, note: note, write: write) }
            await snapToasts(on: screen, note: note, write: write)
            await snapCards(on: screen, note: note, write: write)
            if onlyToasts {
                try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
                exit(0)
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
                // Very tall or wide: the top or left at a readable size, fading out where the well cuts it;
                // tall but phone-shaped (and wide but banner-shaped): whole, letterboxed.
                ("thumbnail-tall", CGPoint(x: vf.midX, y: vf.midY), 700, 2600),
                ("thumbnail-phone", CGPoint(x: vf.midX, y: vf.midY), 780, 1688),
                ("thumbnail-wide", CGPoint(x: vf.midX, y: vf.midY), 2800, 260),
                ("thumbnail-banner", CGPoint(x: vf.midX, y: vf.midY), 1920, 400),
                // A thin tall one no wider than its own 100 pt; a strip as tall as the well; a sliver at its own 50 pt.
                ("thumbnail-ultrawide", CGPoint(x: vf.midX, y: vf.midY), 3000, 150),
                ("thumbnail-ultratall", CGPoint(x: vf.midX, y: vf.midY), 200, 4000),
                ("thumbnail-sliver", CGPoint(x: vf.midX, y: vf.midY), 6000, 100),
                ("thumbnail-pressed", CGPoint(x: vf.midX, y: vf.midY), 1686, 970),
                // Return and Esc claimed: the "↩ Edit" and "Close esc" legends over the row; and a button's
                // tooltip, in its own window under the card, or above a card on the screen's bottom edge.
                ("thumbnail-keyhint", CGPoint(x: vf.midX, y: vf.midY), 1686, 970),
                ("thumbnail-tooltip", CGPoint(x: vf.midX, y: vf.midY), 1686, 970),
                ("thumbnail-tooltip-corner", nil, 1686, 970),
                ("thumbnail-button-pressed", CGPoint(x: vf.midX, y: vf.midY), 1686, 970),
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
                // As the pointer leaves them: over the button, its chip lit and the close badge shown.
                if name == "thumbnail-tooltip" { ThumbnailPanel.hoverButtonForSelfTest(3); ThumbnailPanel.showTipForSelfTest(3) }
                if name == "thumbnail-tooltip-corner" { ThumbnailPanel.hoverButtonForSelfTest(4); ThumbnailPanel.showTipForSelfTest(4) }
                if name == "thumbnail-button-pressed" { ThumbnailPanel.hoverButtonForSelfTest(1, pressed: true) }
                try? await Task.sleep(for: .milliseconds(350))
                guard let thumb = ThumbnailPanel.windowForSelfTest else { continue }
                let f = thumb.frame
                let onScreen = vf.contains(f) ? "inside visible frame" : "OUTSIDE visible frame"
                // The card itself: its window adds a margin for the shadow.
                let cardRect = ThumbnailPanel.cardFrameForSelfTest ?? f
                let pointer = end.map { cardRect.insetBy(dx: -4, dy: -4).contains($0) ? " COVERS end point" : " clear of end point" } ?? ""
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
            // The selection overlay (dims, size label, loupe) over a mock image, in its own window:
            // a drag, the pointer before a drag, window mode, a selection at the screen's corner, Z held.
            let overlayMock = Self.mockUI(width: 1686, height: 970)
            for scene in OverlayController.MockScene.allCases {
                let overlay = OverlayController.mockWindow(image: overlayMock, scale: scale, on: screen, scene: scene)
                try? await Task.sleep(for: .milliseconds(400))
                let name = scene == .drag ? "overlay.png" : "overlay-\(scene.rawValue).png"
                note("\(name) frame=\(overlay.frame)")
                if let o = try? await capture.captureWindow(id: CGWindowID(overlay.windowNumber), ignoreShadow: true, showsCursor: false) { write(o, name) }
                overlay.close()
            }
            await snapCapture(on: screen, note: note, write: write)
            // Lane a: capture history (Restore Previous): its cost on the large mock, and its settings.
            await runHistoryBench(note: note)
            await runOutputBench(note: note)
            await snapshotHistorySettings(write: write, note: note)
            try? report.joined(separator: "\n").write(to: dir.appending(path: "ux.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
    }

    /// Every tool's options panel on the reference mock, at its 1686 px window and at the minimum
    /// width, light and dark: one sheet each (`panels-<appearance>-<width>.png`), the tools'
    /// panels cropped from the window (with a little canvas around them) and stacked in
    /// `Tool.allCases` order. Each panel's summary goes to the report.
    private func snapOptionsPanels(scale: CGFloat, note: (String) -> Void, write: (CGImage, String) -> Void) async {
        for dark in [false, true] {
            for minimum in [false, true] {
                let editor = coordinator!.openEditor(Self.mockUI(width: 1686, height: 970), scale: scale)
                guard let win = editor.window else { continue }
                win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                if minimum { Self.setWidth(win, win.minSize.width) }
                try? await Task.sleep(for: .milliseconds(150))
                let sheet = "panels-\(dark ? "dark" : "light")-\(minimum ? "minimum" : "1686").png"
                note("\(sheet) window=\(win.frame.size)")
                var crops: [CGImage] = []
                for tool in Tool.allCases where tool != .crop {
                    editor.currentTool = tool
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let panel = editor.optionsPanelFrameForSelfTest,
                          let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false)
                    else { continue }
                    note("  \(tool) \(editor.uxSummary.components(separatedBy: " panel=").last ?? "")")
                    // The panel with 6 pt of canvas around it, in the shot's pixels (y down).
                    let k = CGFloat(shot.width) / win.frame.width
                    let r = panel.insetBy(dx: -6, dy: -6)
                    let px = CGRect(x: r.minX * k, y: (win.frame.height - r.maxY) * k, width: r.width * k, height: r.height * k).integral
                    if let crop = shot.cropping(to: px) { crops.append(crop) }
                }
                if let stacked = Self.stack(crops) { write(stacked, sheet) }
                if !minimum {
                    // The keyboard in the panel (⌥Tab, then → to the second arrow kind): its focus ring.
                    editor.currentTool = .arrow
                    editor.focusOptionsForSelfTest(steps: 3)
                    try? await Task.sleep(for: .milliseconds(250))
                    if let panel = editor.optionsPanelFrameForSelfTest,
                       let shot = try? await capture.captureWindow(id: CGWindowID(win.windowNumber), ignoreShadow: true, showsCursor: false) {
                        let k = CGFloat(shot.width) / win.frame.width, r = panel.insetBy(dx: -6, dy: -6)
                        let px = CGRect(x: r.minX * k, y: (win.frame.height - r.maxY) * k, width: r.width * k, height: r.height * k).integral
                        note("panels-\(dark ? "dark" : "light")-keyboard.png \(editor.uxSummary.components(separatedBy: " panel=").last ?? "")")
                        if let crop = shot.cropping(to: px) { write(crop, "panels-\(dark ? "dark" : "light")-keyboard.png") }
                    }
                }
                win.close()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    /// `shot` (a capture of a window at `windowFrame`, without its shadow) with `child` drawn in at
    /// `childFrame` (screen points), shadowed as a menu window is: a popover where it opened. The
    /// picture grows (transparent) to hold a child reaching past the window.
    private static func drawing(_ child: CGImage, at childFrame: CGRect, into shot: CGImage, of windowFrame: CGRect) -> CGImage? {
        let k = CGFloat(shot.width) / windowFrame.width, all = windowFrame.union(childFrame)
        guard let c = CGContext(data: nil, width: Int((all.width * k).rounded()), height: Int((all.height * k).rounded()), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func place(_ r: CGRect) -> CGRect { CGRect(x: (r.minX - all.minX) * k, y: (r.minY - all.minY) * k, width: r.width * k, height: r.height * k) }
        c.draw(shot, in: place(windowFrame))
        c.setShadow(offset: CGSize(width: 0, height: -3 * k), blur: 12 * k, color: CGColor(gray: 0, alpha: 0.25))
        c.draw(child, in: place(childFrame))
        return c.makeImage()
    }

    /// `images` one above the other, right-aligned (as the panels are), 8 px apart.
    private static func stack(_ images: [CGImage]) -> CGImage? {
        guard let width = images.map(\.width).max(), !images.isEmpty else { return nil }
        let height = images.reduce(0) { $0 + $1.height } + 8 * (images.count - 1)
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        var y = height
        for img in images {
            y -= img.height
            c.draw(img, in: CGRect(x: width - img.width, y: y, width: img.width, height: img.height))
            y -= 8
        }
        return c.makeImage()
    }

    /// Resizes `window` to `width` about its centre, keeping its height and bottom edge.
    private static func setWidth(_ window: NSWindow?, _ width: CGFloat) {
        guard let window else { return }
        window.setFrame(CGRect(x: window.frame.midX - width / 2, y: window.frame.minY, width: width, height: window.frame.height), display: true)
    }

    /// Annotations on the reference mock (1686x970 px), made through the document as the tools
    /// would: arrows of each kind, rectangle and oval, text plain and on a background, counters,
    /// blur, pixelate and blur-text over the mock's text lines, a highlighter, a ruler, a magnifier,
    /// and the rectangle selected; or (`effects`) spotlights and an erase.
    private static func annotate(_ editor: EditorWindowController, effects: Bool) {
        func style(_ color: Int = 0, step: Int = 2, fill: FillMode = .none, arrow: ArrowKind = .straight, text: TextStyle = .plain) -> AnnotationStyle {
            AnnotationStyle(color: RGBAColor.palette[color], sizeStep: step, line: .solid, fill: fill, arrow: arrow, text: text)
        }
        func add(_ shape: Shape, _ s: AnnotationStyle = style()) -> Annotation {
            let a = Annotation(id: UUID(), shape: shape, style: s)
            editor.apply(.add(a))
            return a
        }
        // The mock's text lines start at x 420, 17 px tall, every 38.8 px from y 152.8.
        func line(_ i: Int) -> CGFloat { 152.8 + 38.8 * CGFloat(i) }
        if effects {
            // Two holes in the dim, and the title bar erased into the page around it.
            _ = add(.spotlight(CGRect(x: 410, y: 140, width: 520, height: 120), oval: false))
            _ = add(.spotlight(CGRect(x: 1000, y: 330, width: 260, height: 160), oval: true))
            _ = add(.conceal(CGRect(x: 405, y: 45, width: 705, height: 65), mode: .erase, regions: []))
            return
        }
        _ = add(.arrow(from: CGPoint(x: 520, y: 330), to: CGPoint(x: 700, y: 210)))
        _ = add(.arrow(from: CGPoint(x: 780, y: 330), to: CGPoint(x: 960, y: 210), control: CGPoint(x: 930, y: 340)), style(arrow: .curved))
        _ = add(.arrow(from: CGPoint(x: 1040, y: 330), to: CGPoint(x: 1220, y: 210)), style(arrow: .double))
        _ = add(.arrow(from: CGPoint(x: 1300, y: 330), to: CGPoint(x: 1480, y: 210)), style(arrow: .handDrawn))
        let rect = add(.rect(CGRect(x: 440, y: 380, width: 240, height: 110)))
        _ = add(.oval(CGRect(x: 720, y: 380, width: 220, height: 110)), style(1, fill: .translucent))
        _ = add(.rect(CGRect(x: 980, y: 380, width: 200, height: 110)), style(5, fill: .handDrawn))
        _ = add(.text(origin: CGPoint(x: 1220, y: 384), string: "On a background"), style(2, step: 3, text: .background))
        _ = add(.text(origin: CGPoint(x: 1220, y: 448), string: "Plain text"), style(3, step: 3))
        _ = add(.counter(center: CGPoint(x: 470, y: 560), number: 1))
        _ = add(.counter(center: CGPoint(x: 530, y: 560), number: 2))
        _ = add(.conceal(CGRect(x: 600, y: line(10) - 8, width: 220, height: 80), mode: .blur, regions: []))
        _ = add(.conceal(CGRect(x: 860, y: line(10) - 8, width: 220, height: 80), mode: .pixelate, regions: []))
        _ = add(.conceal(CGRect(x: 1120, y: line(10) - 8, width: 260, height: 80), mode: .blurText,
                         regions: [CGRect(x: 1120, y: line(10) - 3, width: 260, height: 23), CGRect(x: 1120, y: line(11) - 3, width: 213, height: 23)]))
        _ = add(.highlight(CGRect(x: 416, y: line(14) - 8, width: 520, height: 33)),
                AnnotationStyle(color: RGBAColor.highlighterPalette[0], sizeStep: 2, line: .solid, fill: .none))
        _ = add(.ruler(from: CGPoint(x: 420, y: 790.5), to: CGPoint(x: 1100, y: 790.5), label: "340 pt"), style(2))
        _ = add(.magnifier(center: CGPoint(x: 1180, y: 840), radius: 90, zoom: 2.5))   // over the button's corner
        editor.selectForSelfTest(rect)
    }

    /// A made-up app window (a dark sidebar unless `sidebar` is false, title, text lines, a card,
    /// buttons on light grey) at any size.
    static func mockUI(width: Int, height: Int, sidebar: Bool = true) -> CGImage {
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
        var y = H - 3 * u
        if sidebar {
            fill(CGRect(x: 0, y: 0, width: side, height: H), 0x22263A)
            while y > u { fill(CGRect(x: u, y: y, width: side - 2 * u, height: u * 0.7), 0x4A5070, radius: u * 0.3); y -= 2 * u }
        }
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
