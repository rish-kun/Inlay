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
    /// (`EditorToolbar.minimumWidth`). Its height is the title bar over `minCanvasHeight`;
    /// a bottom bar raises it by its own height (`minHeight`).
    static let minSize = CGSize(width: 400, height: SLTheme.titleBarHeight + minCanvasHeight)
    /// The least canvas height kept between the title bar and any bottom bar.
    static let minCanvasHeight: CGFloat = 120
    /// Canvas padding around the image on every side.
    static let margin: CGFloat = 8
    /// The gap kept between the window and each edge of the visible frame.
    static let screenInset: CGFloat = 12

    /// - Parameters:
    ///   - imageSize: the image in points (pixels ÷ backing scale).
    ///   - chromeHeight: the bars above and below the canvas.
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

    /// The least height of a window with a `barHeight` bottom bar (0: none).
    static func minHeight(titleHeight: CGFloat, barHeight: CGFloat) -> CGFloat {
        titleHeight + barHeight + minCanvasHeight
    }

    /// A window's height split into what its document (the image, framed by any backdrop)
    /// needs and what a bottom bar added; only `bar` is given back when the bar goes.
    struct Height: Equatable {
        var base: CGFloat
        var bar: CGFloat
        var total: CGFloat { base + bar }
    }

    /// The height for a window whose height without a bar is `base`, showing an image
    /// `imageHeight` points tall on screen over a `barHeight` bottom bar (0: none), at most
    /// `maxHeight` tall.
    ///
    /// The document's part follows the image unless the user zoomed or sized the window
    /// (`userSized`): `refitDocument` (the image itself changed size, such as a backdrop going on
    /// or off) sets it to what the image needs; otherwise it only grows to that, so hiding a bar
    /// never leaves the image short of canvas. The bar's part is `barGrowth`, and the total
    /// never goes below `minHeight`.
    ///
    /// `barInBase`: the bar that showed when the user sized the window (`userSized`), whose room
    /// their height already holds. The growth is measured as if that bar were gone, so a re-fit
    /// with the same bar (⌘0, the end of a live resize) never counts it twice, and the window
    /// never ends up shorter than the user left it.
    static func fittedHeight(base: CGFloat, imageHeight: CGFloat, barHeight: CGFloat, titleHeight: CGFloat, maxHeight: CGFloat,
                             userSized: Bool, refitDocument: Bool = false, barInBase: CGFloat = 0, margin: CGFloat = margin) -> Height {
        var b = base
        if !userSized {
            let floor = minHeight(titleHeight: titleHeight, barHeight: 0)
            let document = min(max(maxHeight, floor), max(floor, (imageHeight + 2 * margin + titleHeight - 0.001).rounded(.up)))
            b = refitDocument ? document : max(base, document)
        }
        let bare = userSized ? b - barInBase : b
        let grown = max(b, bare + barGrowth(baseHeight: bare, imageHeight: imageHeight, barHeight: barHeight, titleHeight: titleHeight,
                                            maxHeight: maxHeight, userSized: userSized, margin: margin))
        let total = min(max(grown, minHeight(titleHeight: titleHeight, barHeight: barHeight)), max(b, maxHeight))
        return Height(base: b, bar: total - b)
    }

    /// The zoom that shows a `canvas`-point image whole, with margins, in a window `width` wide
    /// and at most `maxHeight` tall under `chromeHeight` of bars: never above 100%.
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
