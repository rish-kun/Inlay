import CoreGraphics
import Foundation
import Testing
@testable import Annotations

// The canvas rect is kept with the document, not recomputed over every annotation per drag event.

/// A busy document: 150 boxes and 50 text labels, a few reaching past the image.
private func busy() -> EditorDocument {
    var d = EditorDocument(imageSize: CGSize(width: 1600, height: 1000), scale: 2)
    for i in 0..<150 {
        d.apply(.add(Annotation(id: UUID(), shape: .rect(CGRect(x: CGFloat(i * 11 % 1700) - 50, y: CGFloat(i * 7 % 1000), width: 40, height: 30)), style: .default)))
    }
    for i in 0..<50 {
        d.apply(.add(Annotation(id: UUID(), shape: .text(origin: CGPoint(x: CGFloat(i * 30), y: CGFloat(i * 19)), string: "Label \(i)"), style: .default)))
    }
    return d
}

@Test func dragEventsReadTheCanvasCheaply() {
    let d = busy()
    var moved = d.annotations[3]
    let clock = ContinuousClock()
    // One drag event reads the live canvas once and the document's a few times (info, crop overlay).
    let t = clock.measure {
        for i in 0..<300 {
            moved.shape = .rect(CGRect(x: CGFloat(i * 3), y: 40, width: 40, height: 30))
            _ = d.canvasRect(including: moved)
            _ = d.canvasRect
            _ = d.outputSize
        }
    }
    let ms = Double(t.components.attoseconds) / 1e15 + Double(t.components.seconds) * 1000
    print("canvas-rect drag cost: \(String(format: "%.3f", ms / 300)) ms per event (200 annotations)")
}
