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
#endif
