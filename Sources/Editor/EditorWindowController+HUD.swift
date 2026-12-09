import AppKit
import Annotations

/// The brief pill over the canvas (`CanvasHUD`): the zoom as it changes, the canvas's size while it extends.
extension EditorWindowController {
    /// The pill, built on first use, above the canvas and below the options panel.
    var canvasHUD: CanvasHUD {
        if let h = builtHUD { return h }
        let h = CanvasHUD()
        window?.contentView?.addSubview(h, positioned: .above, relativeTo: scrollView)
        builtHUD = h
        return h
    }

    /// Shows the zoom (after ⌘+, ⌘−, ⌘0, ⌘1 or a pinch).
    func showZoomHUD() {
        guard window?.isVisible == true else { return }
        canvasHUD.show("\(Int((scrollView.magnification * 100).rounded()))%", over: scrollView.frame)
    }

    /// While a drag (or text) reaches past the image: the size the output grows to.
    func showCanvasSizeHUD(_ canvasRect: CGRect) {
        guard window?.isVisible == true, canvasRect.integral != editorDocument.cropRect.integral else { return }
        canvasHUD.show("\(Int(canvasRect.width)) × \(Int(canvasRect.height))", over: scrollView.frame)
    }
}
