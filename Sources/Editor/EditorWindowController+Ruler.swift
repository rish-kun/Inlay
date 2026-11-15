import AppKit
import Annotations
import Imaging

/// Shottr's ruler: the run of same-coloured pixels through the probe, shown live with the
/// ruler tool (or while 1 or 2 is held) and imprinted onto the image on click or Return.
extension EditorWindowController {
    var showsRuler: Bool { currentTool == .ruler || rulerTemporary }

    /// The measurement at the probe, as an annotation (not yet in the document).
    func rulerMeasurement() -> Annotation? {
        guard let p = rulerProbe, let range = RulerScanner.measure(baseImage, at: p, axis: rulerAxis) else { return nil }
        let n = range.upperBound - range.lowerBound + 1
        let label = RulerScanner.label(pixels: n, scale: scale, points: rulerInPoints)
        let lo = CGFloat(range.lowerBound), hi = CGFloat(range.upperBound + 1)
        let shape: Shape = rulerAxis == .horizontal
            ? .ruler(from: CGPoint(x: lo, y: p.y.rounded(.down) + 0.5), to: CGPoint(x: hi, y: p.y.rounded(.down) + 0.5), label: label)
            : .ruler(from: CGPoint(x: p.x.rounded(.down) + 0.5, y: lo), to: CGPoint(x: p.x.rounded(.down) + 0.5, y: hi), label: label)
        return Annotation(id: rulerID, shape: shape, style: currentStyle)
    }

    func updateRuler() {
        canvas.setRuler(showsRuler ? rulerMeasurement() : nil)
    }

    /// Adds the current measurement to the image (undoable).
    func imprintRuler() {
        guard var a = rulerMeasurement() else { return }
        a.id = UUID()
        apply(.add(a))
    }

    func nudgeRuler(keyCode: UInt16) {
        guard var p = rulerProbe ?? hoverPoint else { return }
        switch keyCode {
        case 123: p.x -= 1
        case 124: p.x += 1
        case 125: p.y += 1
        default: p.y -= 1
        }
        rulerProbe = p
        updateRuler()
    }

    func setRulerUnits(points: Bool) {
        rulerInPoints = points
        builtOptionsBar?.rulerUnits.selectedIndex = points ? 1 : 0
        updateRuler()
    }
}
