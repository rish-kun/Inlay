#if SNAPLINE_SELFTEST
import AppKit
import Annotations
import Editor

/// Round 16 (callouts) of `make uxshots`: zoom callouts on the medium mock (1686×970 px). A callout
/// dragged over a detail with the Magnifier tool (selected: its lens's handles, its detail's corner
/// dots and the options bar's Callout options), the same in glass with a cone in the dark theme,
/// and the mock's yellow button lifted off the page.
extension AppDelegate {
    static let round16Callouts = [("r16-callout", 1686, 970), ("dark-r16-callout-glass", 1686, 970), ("r16-lift", 1686, 970)]
    static let round16CalloutExports: Set<String> = ["r16-callout", "dark-r16-callout-glass", "r16-lift"]

    /// Sets up case `name` in `editor`; returns what the report notes about it.
    static func snapRound16Callouts(_ name: String, _ editor: EditorWindowController) async -> String {
        try? await Task.sleep(for: .milliseconds(100))
        var style = editor.currentStyle
        switch name {
        case "r16-callout":
            style.magnifier = MagnifierOptions(mode: .callout, lens: .rounded, connector: .lines)
            style.color = RGBAColor(r: 1, g: 1, b: 1, a: 1)
        case "dark-r16-callout-glass":
            style.magnifier = MagnifierOptions(mode: .callout, lens: .circle, connector: .cone, glass: true)
        default:
            style.magnifier = MagnifierOptions(mode: .lift)
            style.sizeStep = 2
        }
        editor.currentStyle = style
        // The yellow button's left end (x 1152…1637, y 824…922), or the whole button for the lift.
        let detail = name == "r16-lift" ? CGRect(x: 1152, y: 824, width: 485, height: 98) : CGRect(x: 1160, y: 836, width: 180, height: 74)
        editor.dragForSelfTest(tool: .magnifier, from: detail.origin, to: CGPoint(x: detail.maxX, y: detail.maxY))
        let a = editor.editorDocument.annotations.last
        editor.currentTool = .magnifier
        guard let a, case .magnifier(let c, let r, let z, let k?) = a.shape else { return " no-callout" }
        let lens = MagnifierCallout.lensRect(center: c, radius: r, callout: k)
        let source = k.sourceRect(radius: r, zoom: z)
        let canvas = editor.editorDocument.canvasRect
        return String(format: " look=%@ lens=%@ zoom=%.2f lens-on-canvas=%@ covers-detail=%@", k.look.rawValue, "\(lens.integral)", z,
                      canvas.contains(lens) ? "yes" : "NO", k.look != .lift && lens.intersects(source) ? "YES" : "no")
    }
}
#endif
