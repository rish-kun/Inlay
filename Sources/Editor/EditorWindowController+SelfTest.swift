import AppKit
import Annotations

/// Hooks for `make uxshots`' round-15 shots (the backdrop presets grid, the zoom pill).
extension EditorWindowController {
    /// Opens the Backdrop's presets grid under its fill well; returns the grid's window.
    public func openBackdropPresetsForSelfTest() -> NSWindow? {
        currentTool = .backdrop
        backdropBar.fillWell.performPress()
        return backdropBar.presetGrid?.window
    }

    /// ⌘+, with the zoom pill held `hold` seconds (long enough to be photographed).
    public func zoomInForSelfTest(hold: TimeInterval) {
        let linger = CanvasHUD.linger
        CanvasHUD.linger = hold
        zoomIn(nil)
        CanvasHUD.linger = linger
    }

    /// Image pixel (0, 0) on screen (nil while the window is hidden), for the UX report.
    public var imageOnScreenForSelfTest: CGPoint? { imageOriginOnScreen() }
}
