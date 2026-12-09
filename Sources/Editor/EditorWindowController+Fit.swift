import AppKit
import Annotations
import SnaplineUI

extension EditOp {
    var isRotate: Bool { if case .rotate = self { true } else { false } }
}

/// The window follows the document's size: when an edit changes it (an annotation drawn or moved
/// past the image grows the canvas, a crop, a backdrop, undo and redo of any of them) the window
/// re-fits by the rules it opened with (`EditorWindowSizing.refit`), once the gesture has ended,
/// with a short animation (none under Reduce Motion). The image keeps its place on screen: a
/// canvas grown to the left grows the window to the left. A window the user sized by hand stays
/// theirs until View ▸ Fit or 100%; a zoom of theirs is kept.
extension EditorWindowController {
    /// How long a re-fit's frame change takes.
    static let fitDuration: TimeInterval = 0.2
    /// Whether re-fits animate (off for the UX snapshots, which capture the window at once).
    nonisolated(unsafe) public static var animatesWindowFits = true

    /// Whether the window follows the document's size now.
    var autoFits: Bool {
        guard let window, window.isVisible, !userResized, !window.styleMask.contains(.fullScreen) else { return false }
        return true
    }

    /// View ▸ Fit or 100%: the window follows the document again, at the zoom those set.
    func resumeAutoFit() {
        userResized = false
        userZoomed = false
    }

    /// Re-fits the window if the canvas's size changed since it was last fitted. `anchored`: the
    /// canvas's top-left corner stays where it is on screen (else the window stays centred where it
    /// is, as after a turn). Called after every document change; does nothing mid-gesture.
    func fitWindowToDocument(anchored: Bool = true) {
        let size = canvas.bounds.size
        guard anchored == false || size != fittedCanvasSize else { return }
        guard autoFits, let window, !isGesturing else {
            if !autoFits { fittedCanvasSize = size }
            return
        }
        fittedCanvasSize = size
        window.contentView?.layoutSubtreeIfNeeded()
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let minSize = CGSize(width: max(window.minSize.width, topBar.compactWidth), height: window.minSize.height)
        let chrome = SLTheme.titleBarHeight + (clipView?.topReserve ?? 0)
        var topLeft = window.convertPoint(toScreen: canvas.convert(CGPoint(x: 0, y: canvas.bounds.height), to: nil))
        // Where the canvas's corner goes so the image is back where it was when the change began
        // (a canvas outgrowing the window mid-drag shifts to stay in view).
        if let was = imageAnchor, let now = imageOriginOnScreen() {
            topLeft.x += was.x - now.x
            topLeft.y += was.y - now.y
        }
        let layout = EditorWindowSizing.refit(canvasSize: size, canvasTopLeft: anchored ? topLeft : nil, currentZoom: scrollView.magnification,
                                              zoom: userZoomed ? scrollView.magnification : nil, frame: window.frame, chromeHeight: chrome,
                                              visibleFrame: visible, minSize: minSize)
        let zoomChanges = abs(layout.magnification - scrollView.magnification) > 0.0005
        guard layout.frame != window.frame || zoomChanges else { return }
        if zoomChanges { setZoom(layout.magnification) }
        // The canvas's corner stays put while the frame moves, when the zoom does too.
        let anchor: CGPoint? = anchored && !zoomChanges ? topLeft : nil
        fitGeneration += 1
        let generation = fitGeneration
        let animate = Self.animatesWindowFits && window.alphaValue > 0 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        fitAnchor = anchor
        guard animate else {
            window.setFrame(layout.frame, display: true)
            finishFit(generation)
            return
        }
        fitInFlight = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Self.fitDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().setFrame(layout.frame, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.finishFit(generation) }
        })
    }

    /// Image pixel (0, 0) on screen, while the window shows.
    func imageOriginOnScreen() -> CGPoint? {
        guard let window, window.isVisible else { return nil }
        return window.convertPoint(toScreen: canvas.convert(canvas.viewPoint(fromImage: .zero), to: nil))
    }

    /// A gesture (a drag, or text being typed) is under way: the re-fit waits for its end.
    var isGesturing: Bool { hasGesture || textEditorForTests != nil }

    /// The re-fit's frame is set: the canvas settles where the window centres it.
    private func finishFit(_ generation: Int) {
        guard generation == fitGeneration else { return }
        fitInFlight = false
        window?.contentView?.layoutSubtreeIfNeeded()
        if fitAnchor != nil { pinCanvasToFitAnchor() }
        fitAnchor = nil
        clipView?.releaseHold()
        placeOptionsPanel()
    }

    /// Scrolls the canvas so its top-left corner is at `fitAnchor` on screen.
    func pinCanvasToFitAnchor() {
        guard let anchor = fitAnchor, let window, let clip = clipView else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let target = window.convertPoint(fromScreen: anchor)
        let now = canvas.convert(CGPoint(x: 0, y: canvas.bounds.height), to: nil)
        let m = max(scrollView.magnification, 0.0001)
        let origin = clip.bounds.origin
        clip.hold(at: CGPoint(x: origin.x - (target.x - now.x) / m, y: origin.y - (target.y - now.y) / m))
    }
}
