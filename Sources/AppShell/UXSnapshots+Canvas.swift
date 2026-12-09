#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor

/// Round 13 (lane a) of `make uxshots`: where crop, the extended canvas and the Backdrop meet, on
/// the medium mock (1686×970 px). Text typed past the image (the canvas grows to it); a shape cut by
/// a crop, then the canvas extended past the cut (it stays cut), and the same rasterized (its export
/// is the same); the extended canvas's checkerboard at 10% and 15% (8 pt squares on screen,
/// anchored to the image); a magnifier at the image's edge (its ring goes on past it); and the
/// default Backdrop, whose export shows the shadow in the screenshot's rounded-off corners.
extension AppDelegate {
    static let round13a = [("text-outside", 1686, 970), ("crop-cut", 1686, 970), ("crop-cut-rasterized", 1686, 970),
                           ("checker-10", 1686, 970), ("checker-15", 1686, 970), ("magnifier-edge", 1686, 970),
                           ("backdrop-default", 1686, 970)]
    /// The cases whose export is written beside the window shot.
    static let round13aExports: Set<String> = ["text-outside", "crop-cut", "crop-cut-rasterized", "magnifier-edge", "backdrop-default"]

    /// Sets up case `name` in `editor`; returns what the report notes about it.
    static func snapRound13a(_ name: String, _ editor: EditorWindowController) async -> String {
        try? await Task.sleep(for: .milliseconds(100))
        func box(_ r: CGRect) -> Annotation {
            var s = AnnotationStyle.default
            s.fill = .opaque
            return Annotation(id: UUID(), shape: .rect(r), style: s)
        }
        switch name {
        case "text-outside":
            editor.zoomForSelfTest(0.5)
            let before = editor.imageOriginInWindowForSelfTest
            editor.typeTextForSelfTest(at: CGPoint(x: 1686 + 60, y: 300), "Typed past the image")
            let d = editor.editorDocument
            return " typing canvas-grew-to=\(editor.canvasRectForSelfTest) doc-canvas=\(d.canvasRect) image-origin-before=\(before) "
                + "after=\(editor.imageOriginInWindowForSelfTest)"
        case "crop-cut", "crop-cut-rasterized":
            editor.zoomForSelfTest(0.5)
            // Drawn across the image's right part, cropped to x < 1500 (it's cut there), then a box drawn
            // past the crop extends the canvas over the cut: the cut part must stay cut.
            editor.apply(.add(box(CGRect(x: 1300, y: 300, width: 600, height: 180))))
            editor.apply(.crop(old: editor.editorDocument.cropRect, new: CGRect(x: 0, y: 0, width: 1500, height: 970)))
            editor.apply(.add(box(CGRect(x: 1640, y: 700, width: 200, height: 120))))
            var note = " cut=\(editor.editorDocument.clips.values.map { "\($0)" }.joined()) canvas=\(editor.editorDocument.canvasRect)"
            if name == "crop-cut-rasterized" {
                let before = editor.exportImage()
                editor.rasterizeForSelfTest()
                let after = editor.exportImage()
                note += " export-before=\(before.map { "\($0.width)x\($0.height)" } ?? "nil") after=\(after.map { "\($0.width)x\($0.height)" } ?? "nil")"
                note += " identical=\(before.flatMap { b in after.map { Self.samePixels(b, $0) } } ?? false)"
            }
            editor.currentTool = .crop
            return note
        case "checker-10", "checker-15":
            editor.dragForSelfTest(tool: .rectangle, from: CGPoint(x: -900, y: 200), to: CGPoint(x: -300, y: 600))
            editor.dragForSelfTest(tool: .rectangle, from: CGPoint(x: 1686 + 300, y: 500), to: CGPoint(x: 1686 + 900, y: 1300))
            editor.currentTool = .crop
            editor.zoomForSelfTest(name == "checker-10" ? 0.1 : 0.15)
            return " " + editor.checkerSummaryForSelfTest
        case "magnifier-edge":
            editor.zoomForSelfTest(0.5)
            editor.apply(.add(box(CGRect(x: 1686 + 200, y: 120, width: 200, height: 120))))
            editor.apply(.add(Annotation(id: UUID(), shape: .magnifier(center: CGPoint(x: 1686 - 30, y: 520), radius: 160, zoom: 2), style: .default)))
            editor.currentTool = .crop
            return ""
        case "backdrop-default":
            editor.currentTool = .backdrop
            return ""
        default:
            return ""
        }
    }

    /// Whether two images have the same size and pixels (as premultiplied sRGBA).
    private static func samePixels(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        func bytes(_ img: CGImage) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: img.width * img.height * 4)
            out.withUnsafeMutableBytes { buf in
                CGContext(data: buf.baseAddress, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            }
            return out
        }
        return bytes(a) == bytes(b)
    }
}
/// Round 15 (lane e) of `make uxshots`: the premium editor. The toolbar at 700 pt, at the user's
/// 995 pt (more than nine tools, every readout) and very wide (every tool, no "…"); a capture
/// drawn on past its left and bottom edges (the window re-fits around the grown canvas, the image
/// where it was on screen), dark and light; a Backdrop with a mesh preset, 16:9 and Balance, with
/// its presets grid open, dark and light; the text, arrow and filled-shape styles with a curved
/// arrow selected (its control handle); and the zoom pill after ⌘+.
extension AppDelegate {
    static let round15 = [("r15-toolbar-700", 1686, 970), ("r15-toolbar-995", 1686, 970), ("r15-toolbar-wide", 1686, 970),
                          ("r15-extended-fit", 1200, 700), ("light-r15-extended-fit", 1200, 700),
                          ("dark-r15-backdrop", 1200, 700), ("light-r15-backdrop", 1200, 700),
                          ("r15-styles", 1686, 970), ("light-r15-styles", 1686, 970), ("r15-zoom-hud", 1200, 700)]
    static let round15Exports: Set<String> = ["r15-extended-fit", "dark-r15-backdrop", "r15-styles"]

    /// Sets up case `name` in `editor`; returns what the report notes about it. `write` takes extra pictures.
    static func snapRound15(_ name: String, _ editor: EditorWindowController, write: (CGImage, String) -> Void) async -> String {
        try? await Task.sleep(for: .milliseconds(150))
        guard let win = editor.window else { return "" }
        let visible = win.screen?.visibleFrame ?? win.frame
        func setWidth(_ w: CGFloat) {
            let width = min(w, visible.width)
            win.setFrame(CGRect(x: max(visible.minX, win.frame.midX - width / 2), y: win.frame.minY, width: width, height: win.frame.height), display: true)
        }
        switch name {
        case "r15-toolbar-700": setWidth(700); editor.currentTool = .arrow
        case "r15-toolbar-995": setWidth(995); editor.currentTool = .arrow
        case "r15-toolbar-wide": setWidth(1880); editor.currentTool = .counter
        case "r15-extended-fit", "light-r15-extended-fit":
            let frame = win.frame, before = editor.imageOnScreenForSelfTest
            editor.dragForSelfTest(tool: .rectangle, from: CGPoint(x: -260, y: 120), to: CGPoint(x: 380, y: 420))
            editor.dragForSelfTest(tool: .arrow, from: CGPoint(x: 600, y: 500), to: CGPoint(x: 300, y: 940))
            try? await Task.sleep(for: .milliseconds(400))
            editor.currentTool = .crop
            return " frame-before=\(frame) after=\(win.frame) image-on-screen-before=\(before.map { "\($0)" } ?? "-") "
                + "after=\(editor.imageOnScreenForSelfTest.map { "\($0)" } ?? "-") canvas=\(editor.editorDocument.canvasRect)"
        case "dark-r15-backdrop", "light-r15-backdrop":
            editor.currentTool = .backdrop
            var b = editor.editorDocument.backdrop ?? .default
            b.fill = Backdrop.gradientPresets[2]
            b.aspect = .sixteenNine
            b.autoBalance = true
            editor.apply(.backdrop(old: editor.editorDocument.backdrop, new: b))
            try? await Task.sleep(for: .milliseconds(400))
            // With the keyboard's focus ring: on the chip in use (dark), one along from it (light).
            if let grid = editor.openBackdropPresetsForSelfTest(focusSteps: name.hasPrefix("dark") ? 0 : 1) {
                try? await Task.sleep(for: .milliseconds(300))
                if let view = grid.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let img = rep.cgImage { write(img, "editor-\(name)-presets.png") }
                }
                return " presets=\(grid.frame) window=\(win.frame)"
            }
            return " presets=none"
        case "r15-styles", "light-r15-styles":
            func style(_ color: Int, step: Int = 2, fill: FillMode = .none, arrow: ArrowKind = .straight, text: TextStyle = .plain) -> AnnotationStyle {
                AnnotationStyle(color: RGBAColor.palette[color], sizeStep: step, line: .solid, fill: fill, arrow: arrow, text: text)
            }
            func add(_ shape: Shape, _ s: AnnotationStyle) -> Annotation {
                let a = Annotation(id: UUID(), shape: shape, style: s)
                editor.apply(.add(a))
                return a
            }
            _ = add(.text(origin: CGPoint(x: 440, y: 150), string: "Plain text"), style(0, step: 3))
            _ = add(.text(origin: CGPoint(x: 440, y: 260), string: "Outlined"), style(1, step: 3, text: .outline))
            _ = add(.text(origin: CGPoint(x: 440, y: 370), string: "On a pill"), style(0, step: 3, text: .background))
            _ = add(.arrow(from: CGPoint(x: 1000, y: 200), to: CGPoint(x: 1300, y: 160)), style(0, step: 3))
            let curved = add(.arrow(from: CGPoint(x: 1000, y: 420), to: CGPoint(x: 1400, y: 330), control: CGPoint(x: 1180, y: 520)),
                             style(2, step: 3, arrow: .curved))
            _ = add(.arrow(from: CGPoint(x: 1000, y: 600), to: CGPoint(x: 1400, y: 600)), style(3, step: 3, arrow: .double))
            _ = add(.rect(CGRect(x: 440, y: 520, width: 320, height: 160)), style(0, fill: .translucent))
            _ = add(.oval(CGRect(x: 440, y: 730, width: 320, height: 160)), style(2, fill: .opaque))
            editor.currentTool = .arrow
            editor.selectForSelfTest(curved)
        case "r15-zoom-hud":
            editor.currentTool = .crop
            editor.zoomInForSelfTest(hold: 3)
        default: break
        }
        return ""
    }
}
#endif
