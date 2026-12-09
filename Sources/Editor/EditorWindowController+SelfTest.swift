import AppKit
import Annotations

/// Hooks for `make uxshots`' round-15 shots (the backdrop presets grid, the zoom pill).
extension EditorWindowController {
    /// Opens the Backdrop's presets grid under its fill well; returns the grid's window.
    /// `focusSteps`: with the keyboard's focus ring on the chip in use, moved that many places on (→).
    public func openBackdropPresetsForSelfTest(focusSteps: Int? = nil) -> NSWindow? {
        currentTool = .backdrop
        backdropBar.fillWell.performPress()
        if let focusSteps, let grid = backdropBar.presetGrid {
            grid.focusSelected()
            let right = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124)!
            for _ in 0..<focusSteps { _ = grid.popoverKeyDown(right) }
        }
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
