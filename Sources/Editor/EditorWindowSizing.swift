import CoreGraphics
import SnaplineUI

/// Where the editor window opens and how far its image is zoomed, Shottr-style: the image at
/// 100% whenever that fits on the screen (scaled to fit otherwise), the window hugging it with
/// a small even margin, never below a modest minimum, centred on the screen's visible frame
/// and always fully inside it. A tall image (a scrolling capture) fits its width instead and
/// scrolls, rather than shrinking to a sliver (`fitZoom`).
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
    /// A long image (at least twice as tall as wide) whose whole-fit zoom is below this share of
    /// its fit-the-width zoom is tall: it fits its width and scrolls.
    static let tallShare: CGFloat = 0.5

    /// The zoom that shows a `size` image in `room` (both in points): whole, at up to 100%; or,
    /// for a tall image, as wide as the room allows (up to 100%), scrolling vertically.
    static func fitZoom(_ size: CGSize, room: CGSize) -> CGFloat {
        let width = min(1, max(1, room.width) / max(size.width, 1))
        let whole = min(width, max(1, room.height) / max(size.height, 1))
        return isTall(size, whole: whole, width: width) ? width : whole
    }

    /// A long image that fitted whole would show at under `tallShare` of its width-fit zoom.
    static func isTall(_ size: CGSize, whole: CGFloat, width: CGFloat) -> Bool {
        size.height >= 2 * size.width && whole < width * tallShare
    }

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
        let magnification = fitZoom(CGSize(width: w, height: h), room: CGSize(width: roomW, height: roomH))
        // A minimum larger than the screen gives way to the screen.
        // Whole points, rounded up (ignoring float noise) so the scaled image always fits.
        func whole(_ v: CGFloat) -> CGFloat { (v - 0.001).rounded(.up) }
        // A tall image, fitted to its width, takes the inset screen's height and scrolls.
        let width = min(visibleFrame.width, max(minSize.width, min(maxW, whole(w * magnification + 2 * margin))))
        let height = min(visibleFrame.height, max(minSize.height, min(maxH, whole(h * magnification + 2 * margin + chromeHeight))))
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
    /// and at most `maxHeight` tall under `chromeHeight` of title bar: never above 100%. A tall
    /// image fits the width instead (see `fitZoom`).
    static func zoomToShow(_ canvas: CGSize, width: CGFloat, maxHeight: CGFloat, chromeHeight: CGFloat,
                           margin: CGFloat = margin) -> CGFloat {
        max(0.01, fitZoom(canvas, room: CGSize(width: width - 2 * margin, height: maxHeight - chromeHeight - 2 * margin)))
    }

    /// A restored capture's saved window frame, when it still lies whole on one of the screens'
    /// `visibleFrames` and is at least `minSize`; else nil, and the window opens at its usual size.
    static func restored(_ saved: CGRect, minSize: CGSize, visibleFrames: [CGRect]) -> CGRect? {
        guard saved.width >= minSize.width - 0.5, saved.height >= minSize.height - 0.5,
              visibleFrames.contains(where: { $0.insetBy(dx: -1, dy: -1).contains(saved) }) else { return nil }
        return saved
    }

    /// The window re-fitted to a document whose size changed (the canvas grew past the image or
    /// shrank back, a crop, a backdrop), by the rules it opened with: the canvas at 100% when that
    /// fits the visible frame (less its inset), else scaled to fit; or at `zoom`, the user's own,
    /// when given. The window hugs the canvas, never below `minSize`, never past the visible frame.
    ///
    /// - Parameters:
    ///   - canvasSize: the canvas (backdrop included) in points at 100%.
    ///   - canvasTopLeft: where the canvas's top-left corner is on screen now, at `currentZoom` (the
    ///     editor keeps the image's pixels in place while the canvas grows or shrinks around them).
    ///     The new window puts it there again, so the image doesn't move: a canvas grown 30 pt to the
    ///     left grows the window 30 pt to the left. Nil, or a change of zoom, centres the new window
    ///     on `frame`'s centre instead. Either way the window is then moved as little as it takes
    ///     to lie on the screen (inside its inset when it fits there).
    ///   - frame: the window's frame now.
    ///   - chromeHeight: the title bar, and any room kept over the canvas for the options.
    static func refit(canvasSize: CGSize, canvasTopLeft: CGPoint?, currentZoom: CGFloat, zoom: CGFloat? = nil, frame: CGRect,
                      chromeHeight: CGFloat, visibleFrame: CGRect, minSize: CGSize = minSize, margin: CGFloat = margin) -> Layout {
        let maxW = max(1, visibleFrame.width - 2 * screenInset), maxH = max(1, visibleFrame.height - 2 * screenInset)
        let w = max(1, canvasSize.width), h = max(1, canvasSize.height)
        let m = zoom ?? fitZoom(CGSize(width: w, height: h), room: CGSize(width: maxW - 2 * margin, height: maxH - chromeHeight - 2 * margin))
        func whole(_ v: CGFloat) -> CGFloat { (v - 0.001).rounded(.up) }
        // As big as the canvas at that zoom with its margins, up to the inset screen (a zoom of the
        // user's may not fit; the canvas scrolls then), never below the minimum.
        let width = min(visibleFrame.width, max(minSize.width, min(maxW, whole(w * m + 2 * margin))))
        let height = min(visibleFrame.height, max(minSize.height, min(maxH, whole(h * m + 2 * margin + chromeHeight))))
        var f: CGRect
        if let anchor = canvasTopLeft, abs(m - currentZoom) < 0.0005 {
            // The canvas sits centred in the canvas area of a window bigger than it, else a margin in.
            let cw = w * m, ch = h * m
            let left = max(margin, (width - cw) / 2), top = max(margin, (height - chromeHeight - ch) / 2)
            f = CGRect(x: (anchor.x - left).rounded(), y: (anchor.y + top + chromeHeight - height).rounded(), width: width, height: height)
        } else {
            f = CGRect(x: (frame.midX - width / 2).rounded(), y: (frame.midY - height / 2).rounded(), width: width, height: height)
        }
        return Layout(frame: onScreen(f, in: visibleFrame), magnification: m)
    }

    /// `frame` moved as little as it takes to lie inside `visibleFrame`. A window that had to be
    /// pulled back across an edge stops the screen's inset short of it, where it fits that.
    static func onScreen(_ frame: CGRect, in visibleFrame: CGRect) -> CGRect {
        var f = frame
        for horizontal in [true, false] {
            let length = horizontal ? f.width : f.height, start = horizontal ? f.minX : f.minY
            let lo = horizontal ? visibleFrame.minX : visibleFrame.minY, hi = horizontal ? visibleFrame.maxX : visibleFrame.maxY
            var origin = min(max(start, lo), hi - length)
            if origin != start, length <= hi - lo - 2 * screenInset { origin = min(max(start, lo + screenInset), hi - screenInset - length) }
            if horizontal { f.origin.x = origin } else { f.origin.y = origin }
        }
        return f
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
