import CoreGraphics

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
    /// toolbar needs for its core tools, the "…" button and the zoom readout (`EditorToolbar.minimumWidth`).
    /// The height leaves a small capture room for the options bar.
    static let minSize = CGSize(width: 400, height: 200)
    /// Canvas padding around the image on every side.
    static let margin: CGFloat = 8
    /// The gap kept between the window and each edge of the visible frame.
    static let screenInset: CGFloat = 12

    /// - Parameters:
    ///   - imageSize: the image in points (pixels ÷ backing scale).
    ///   - chromeHeight: the bars above and below the canvas.
    ///   - visibleFrame: the visible frame of the screen the window opens on.
    static func layout(imageSize: CGSize, chromeHeight: CGFloat, visibleFrame: CGRect,
                       minSize: CGSize = minSize, margin: CGFloat = margin) -> Layout {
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
        let origin = CGPoint(x: (visibleFrame.midX - width / 2).rounded(), y: (visibleFrame.midY - height / 2).rounded())
        var frame = CGRect(origin: origin, size: CGSize(width: width, height: height))
        frame.origin.x = min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - width)
        frame.origin.y = min(max(frame.minY, visibleFrame.minY), visibleFrame.maxY - height)
        return Layout(frame: frame, magnification: magnification)
    }

    /// How much taller than `baseHeight` (its height before any growth for a bottom bar) a
    /// window must be for the image (`imageHeight` points on screen) to show whole, with
    /// margins, between `titleHeight` of title bar and a `barHeight` bottom bar (0: none), the
    /// window staying at most `maxHeight` tall.
    ///
    /// An image that fit the window gets at most the bar's height: the viewport space the bar
    /// takes. One that already overflowed because the user zoomed in or sized the window
    /// (`userSized`) gets nothing; the bar just covers a little more of it.
    static func barGrowth(baseHeight: CGFloat, imageHeight: CGFloat, barHeight: CGFloat, titleHeight: CGFloat,
                          maxHeight: CGFloat, userSized: Bool, margin: CGFloat = margin) -> CGFloat {
        let viewport = baseHeight - titleHeight, needed = imageHeight + 2 * margin
        if barHeight <= 0 || (userSized && needed > viewport + 0.5) { return 0 }
        let lack = needed - (viewport - barHeight)
        return min(max(0, (lack - 0.001).rounded(.up)), max(0, maxHeight - baseHeight))
    }

    /// The zoom that shows a `canvas`-point image whole, with margins, in a window `width` wide
    /// and at most `maxHeight` tall under `chromeHeight` of bars: never above 100%.
    static func zoomToShow(_ canvas: CGSize, width: CGFloat, maxHeight: CGFloat, chromeHeight: CGFloat,
                           margin: CGFloat = margin) -> CGFloat {
        max(0.01, min(1, (width - 2 * margin) / max(canvas.width, 1), (maxHeight - chromeHeight - 2 * margin) / max(canvas.height, 1)))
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
