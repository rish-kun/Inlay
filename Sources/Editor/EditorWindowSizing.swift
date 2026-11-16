import CoreGraphics
import SnaplineUI

/// Where the editor window opens and how far its image is zoomed, Shottr-style: the image at
/// 100% whenever that fits on the screen (scaled to fit otherwise), the window hugging it with
/// a small even margin, never below a modest minimum, centred on the screen's visible frame
/// and always fully inside it.
enum EditorWindowSizing {
    struct Layout: Equatable {
        /// Window frame in screen coordinates (equal to the content rect: the title bar is drawn inside).
        var frame: CGRect
        var magnification: CGFloat
    }

    /// The smallest editor window. Its width is a floor: the editor raises it to what its
    /// toolbar needs for its core tools, the "…" button and the size and zoom readout
    /// (`EditorToolbar.minimumWidth`). Its height is the title bar over `minCanvasHeight`
    /// (the options float over the canvas, so they take no height of their own).
    static let minSize = CGSize(width: 400, height: SLTheme.titleBarHeight + minCanvasHeight)
    /// The least canvas height kept under the title bar.
    static let minCanvasHeight: CGFloat = 120
    /// Canvas padding around the image on every side.
    static let margin: CGFloat = 8
    /// The gap kept between the window and each edge of the visible frame.
    static let screenInset: CGFloat = 12

    /// - Parameters:
    ///   - imageSize: the image in points (pixels ÷ backing scale).
    ///   - chromeHeight: the title bar over the canvas.
    ///   - visibleFrame: the visible frame of the screen the window opens on.
    ///   - center: where to centre the window (an editor re-fitting a turned image), else the visible frame's centre.
    static func layout(imageSize: CGSize, chromeHeight: CGFloat, visibleFrame: CGRect,
                       minSize: CGSize = minSize, margin: CGFloat = margin, center: CGPoint? = nil) -> Layout {
        // The image shows at 100% when the whole window fits inside the inset visible frame;
        // otherwise it scales down just enough to fit there (so the zoom never jumps below
        // what the screen allows).
        let maxW = max(1, visibleFrame.width - 2 * screenInset), maxH = max(1, visibleFrame.height - 2 * screenInset)
        let roomW = max(1, maxW - 2 * margin), roomH = max(1, maxH - chromeHeight - 2 * margin)
        let w = max(1, imageSize.width), h = max(1, imageSize.height)
        let magnification = min(1, roomW / w, roomH / h)
        // A minimum larger than the screen gives way to the screen.
        // Whole points, rounded up (ignoring float noise) so the scaled image always fits.
        func whole(_ v: CGFloat) -> CGFloat { (v - 0.001).rounded(.up) }
        let width = min(visibleFrame.width, max(minSize.width, whole(w * magnification + 2 * margin)))
        let height = min(visibleFrame.height, max(minSize.height, whole(h * magnification + 2 * margin + chromeHeight)))
        let c = center ?? CGPoint(x: visibleFrame.midX, y: visibleFrame.midY)
        let origin = CGPoint(x: (c.x - width / 2).rounded(), y: (c.y - height / 2).rounded())
        var frame = CGRect(origin: origin, size: CGSize(width: width, height: height))
        frame.origin.x = min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - width)
        frame.origin.y = min(max(frame.minY, visibleFrame.minY), visibleFrame.maxY - height)
        return Layout(frame: frame, magnification: magnification)
    }

    /// The height of a window showing an image `imageHeight` points tall on screen whole, with
    /// margins, under `chromeHeight` (the title bar, and any room kept for the options panel):
    /// never below the minimum canvas under that, at most `maxHeight`.
    static func documentHeight(imageHeight: CGFloat, chromeHeight: CGFloat, maxHeight: CGFloat, margin: CGFloat = margin) -> CGFloat {
        let floor = chromeHeight + minCanvasHeight
        return min(max(maxHeight, floor), max(floor, (imageHeight + 2 * margin + chromeHeight - 0.001).rounded(.up)))
    }

    /// The zoom that shows a `canvas`-point image whole, with margins, in a window `width` wide
    /// and at most `maxHeight` tall under `chromeHeight` of title bar: never above 100%.
    static func zoomToShow(_ canvas: CGSize, width: CGFloat, maxHeight: CGFloat, chromeHeight: CGFloat,
                           margin: CGFloat = margin) -> CGFloat {
        max(0.01, min(1, (width - 2 * margin) / max(canvas.width, 1), (maxHeight - chromeHeight - 2 * margin) / max(canvas.height, 1)))
    }

    /// A restored capture's saved window frame, when it still lies whole on one of the screens'
    /// `visibleFrames` and is at least `minSize`; else nil, and the window opens at its usual size.
    static func restored(_ saved: CGRect, minSize: CGSize, visibleFrames: [CGRect]) -> CGRect? {
        guard saved.width >= minSize.width - 0.5, saved.height >= minSize.height - 0.5,
              visibleFrames.contains(where: { $0.insetBy(dx: -1, dy: -1).contains(saved) }) else { return nil }
        return saved
    }

    /// `frame` made `height` tall with its top edge kept, moved up only as far as the bottom of
    /// `visibleFrame` requires.
    static func resized(_ frame: CGRect, toHeight height: CGFloat, in visibleFrame: CGRect) -> CGRect {
        var f = frame
        f.size.height = height
        f.origin.y = max(visibleFrame.minY, frame.maxY - height)
        return f
    }
}
