import CoreGraphics
import Foundation
import Testing
@testable import Annotations

private func ann(_ s: Shape) -> Annotation { Annotation(id: UUID(), shape: s, style: .default) }

/// A 400×300 image turned clockwise is 300×400: (x, y) → (300 − y, x); counter-clockwise (x, y) → (y, 400 − x).
@Test func rotatingMovesEveryKindOfGeometry() {
    let size = CGSize(width: 400, height: 300)
    func cw(_ s: Shape) -> Shape { AnnotationEditing.rotated(ann(s), clockwise: true, imageSize: size, scale: 1).shape }
    #expect(cw(.arrow(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 110, y: 20), control: CGPoint(x: 60, y: 50)))
            == .arrow(from: CGPoint(x: 280, y: 10), to: CGPoint(x: 280, y: 110), control: CGPoint(x: 250, y: 60)))
    #expect(cw(.line(from: .zero, to: CGPoint(x: 400, y: 300))) == .line(from: CGPoint(x: 300, y: 0), to: CGPoint(x: 0, y: 400)))
    #expect(cw(.rect(CGRect(x: 10, y: 20, width: 100, height: 50))) == .rect(CGRect(x: 230, y: 10, width: 50, height: 100)))
    #expect(cw(.oval(CGRect(x: 0, y: 0, width: 40, height: 10))) == .oval(CGRect(x: 290, y: 0, width: 10, height: 40)))
    #expect(cw(.freehand([CGPoint(x: 1, y: 2), CGPoint(x: 3, y: 4)])) == .freehand([CGPoint(x: 298, y: 1), CGPoint(x: 296, y: 3)]))
    #expect(cw(.counter(center: CGPoint(x: 50, y: 60), number: 3)) == .counter(center: CGPoint(x: 240, y: 50), number: 3))
    #expect(cw(.spotlight(CGRect(x: 0, y: 0, width: 20, height: 10), oval: true)) == .spotlight(CGRect(x: 290, y: 0, width: 10, height: 20), oval: true))
    #expect(cw(.magnifier(center: CGPoint(x: 100, y: 100), radius: 30, zoom: 2)) == .magnifier(center: CGPoint(x: 200, y: 100), radius: 30, zoom: 2))
    #expect(cw(.ruler(from: CGPoint(x: 0, y: 10), to: CGPoint(x: 100, y: 10), label: "100 px"))
            == .ruler(from: CGPoint(x: 290, y: 0), to: CGPoint(x: 290, y: 100), label: "100 px"))
    let asset = UUID()
    #expect(cw(.image(asset: asset, rect: CGRect(x: 0, y: 0, width: 40, height: 20))) == .image(asset: asset, rect: CGRect(x: 280, y: 0, width: 20, height: 40)))
    // Word boxes turn with the pixels under them.
    #expect(cw(.conceal(CGRect(x: 0, y: 0, width: 40, height: 20), mode: .blurText, regions: [CGRect(x: 0, y: 0, width: 30, height: 10)]))
            == .conceal(CGRect(x: 280, y: 0, width: 20, height: 40), mode: .blurText, regions: [CGRect(x: 290, y: 0, width: 10, height: 30)]))
    let ccw = AnnotationEditing.rotated(ann(.rect(CGRect(x: 10, y: 20, width: 100, height: 50))), clockwise: false, imageSize: size, scale: 1)
    #expect(ccw.shape == .rect(CGRect(x: 20, y: 290, width: 50, height: 100)))
}

@Test func rotatedTextStaysUprightBesideWhatItLabels() {
    // Room on every side: the text keeps the side it takes (see the edge cases below).
    let size = CGSize(width: 800, height: 600)
    let a = Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 300, y: 250), string: "Hello there"), style: .default)
    let before = AnnotationGeometry.bounds(a, scale: 2)
    // A box just below the text (what it labels): the turned text stays clear of it.
    let below = CGRect(x: before.minX - 20, y: before.maxY + 8, width: before.width + 40, height: 40)
    let cw = AnnotationEditing.rotated(a, clockwise: true, imageSize: size, scale: 2)
    let ccw = AnnotationEditing.rotated(a, clockwise: false, imageSize: size, scale: 2)
    let cwBox = AnnotationGeometry.bounds(cw, scale: 2), ccwBox = AnnotationGeometry.bounds(ccw, scale: 2)
    #expect(cwBox.size == before.size && ccwBox.size == before.size)   // upright
    #expect(!cwBox.intersects(AnnotationEditing.rotated(below, clockwise: true, imageSize: size)))
    #expect(!ccwBox.intersects(AnnotationEditing.rotated(below, clockwise: false, imageSize: size)))
    // Clockwise it starts at the turned footprint's left edge, counter-clockwise it ends at its
    // right edge, centred along it; a half turn covers it.
    let cwFoot = AnnotationEditing.rotated(before, clockwise: true, imageSize: size)
    let ccwFoot = AnnotationEditing.rotated(before, clockwise: false, imageSize: size)
    #expect(abs(cwBox.minX - cwFoot.minX) < 0.001 && abs(cwBox.midY - cwFoot.midY) < 0.001)
    #expect(abs(ccwBox.maxX - ccwFoot.maxX) < 0.001 && abs(ccwBox.midY - ccwFoot.midY) < 0.001)
    let half = AnnotationEditing.rotated(cw, clockwise: true, imageSize: CGSize(width: 600, height: 800), scale: 2)
    let halfBox = AnnotationGeometry.bounds(half, scale: 2)
    #expect(abs(halfBox.minX - (800 - before.maxX)) < 0.001 && abs(halfBox.minY - (600 - before.maxY)) < 0.001)
    #expect(cw.turns == 1 && ccw.turns == 3 && half.turns == 2)
}

@Test func turningTextBackOrRoundRestoresIt() {
    let size = CGSize(width: 400, height: 300), turned = CGSize(width: 300, height: 400)
    for string in ["Hi", "A much longer label", "Two\nlines"] {
        let a = Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 120.5, y: 40), string: string), style: .default)
        let back = AnnotationEditing.rotated(AnnotationEditing.rotated(a, clockwise: true, imageSize: size, scale: 2),
                                             clockwise: false, imageSize: turned, scale: 2)
        var round = a
        for i in 0..<4 { round = AnnotationEditing.rotated(round, clockwise: true, imageSize: i % 2 == 0 ? size : turned, scale: 2) }
        for r in [back, round] {
            guard case .text(let o, _) = r.shape else { Issue.record("not text"); continue }
            #expect(abs(o.x - 120.5) < 0.0001 && abs(o.y - 40) < 0.0001 && r.turns == 0, "\(string)")
        }
    }
}

@Test func annotationsKeptBeforeTurnsDecodeUnturned() throws {
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 1, y: 2, width: 3, height: 4)), style: .default, turns: 3)
    let data = try JSONEncoder().encode(a)
    #expect(try JSONDecoder().decode(Annotation.self, from: data) == a)
    var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    object["turns"] = nil
    let old = try JSONDecoder().decode(Annotation.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(old.turns == 0 && old.shape == a.shape)
}

@Test func rotateOpTurnsTheDocumentAndUndoesExactly() {
    var d = EditorDocument(imageSize: CGSize(width: 400, height: 300), scale: 2)
    let a = ann(.rect(CGRect(x: 10, y: 20, width: 100, height: 50)))
    d.apply(.add(a))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 0, y: 0, width: 200, height: 100)))
    d.apply(.rotate(clockwise: true))
    #expect(d.imageSize == CGSize(width: 300, height: 400))
    #expect(d.cropRect == CGRect(x: 200, y: 0, width: 100, height: 200))
    #expect(d.annotations.first?.shape == .rect(CGRect(x: 230, y: 10, width: 50, height: 100)))
    #expect(d.outputSize == CGSize(width: 100, height: 200))
    // Edits after the turn, in turned coordinates, undo before it does.
    let b = ann(.oval(CGRect(x: 0, y: 0, width: 5, height: 5)))
    d.apply(.add(b))
    #expect(d.undo() == .add(b))
    #expect(d.undo() == .rotate(clockwise: true))
    #expect(d.imageSize == CGSize(width: 400, height: 300) && d.annotations == [a])
    #expect(d.cropRect == CGRect(x: 0, y: 0, width: 200, height: 100))
    _ = d.redo()
    #expect(d.imageSize == CGSize(width: 300, height: 400))
    // Four turns come back to the start.
    for _ in 0..<3 { d.apply(.rotate(clockwise: true)) }
    #expect(d.imageSize == CGSize(width: 400, height: 300) && d.annotations == [a])
    #expect(d.cropRect == CGRect(x: 0, y: 0, width: 200, height: 100))
}

// Round 10: a caption near any edge stays inside the turned image: it takes the other side of its
// footprint when its own would cross the edge, is pulled in if it still would, and turning back
// restores it exactly.
@Test func turnedCaptionsAtEveryEdgeStayInsideTheImage() {
    let size = CGSize(width: 400, height: 300), turned = CGSize(width: 300, height: 400)
    let label = "Caption"
    let text = AnnotationGeometry.textSize(label, fontSize: AnnotationStyle.default.fontSize * 2)
    let pad = AnnotationGeometry.textPadding(.plain, fontSize: AnnotationStyle.default.fontSize * 2)
    // Hugging the left, right, top and bottom edges, and a corner.
    let origins = [CGPoint(x: pad, y: 140), CGPoint(x: size.width - pad - text.width, y: 140), CGPoint(x: 150, y: pad),
                   CGPoint(x: 150, y: size.height - pad - text.height), CGPoint(x: size.width - pad - text.width, y: size.height - pad - text.height)]
    for origin in origins {
        let a = Annotation(id: UUID(), shape: .text(origin: origin, string: label), style: .default)
        for clockwise in [true, false] {
            let t = AnnotationEditing.rotated(a, clockwise: clockwise, imageSize: size, scale: 2)
            let box = AnnotationGeometry.bounds(t, scale: 2)
            #expect(CGRect(origin: .zero, size: turned).insetBy(dx: -0.001, dy: -0.001).contains(box), "\(origin) \(clockwise) \(box)")
            // Still beside its footprint: level with it, and overlapping it across.
            let foot = AnnotationEditing.rotated(CGRect(origin: origin, size: text), clockwise: clockwise, imageSize: size)
            #expect(box.minX < foot.maxX && box.maxX > foot.minX, "\(origin) \(clockwise)")
            let back = AnnotationEditing.rotated(t, clockwise: !clockwise, imageSize: turned, scale: 2)
            guard case .text(let o, _) = back.shape else { Issue.record("not text"); continue }
            #expect(abs(o.x - origin.x) < 0.0001 && abs(o.y - origin.y) < 0.0001 && back.turns == 0, "\(origin) \(clockwise)")
        }
    }
}

@Test func turnedCaptionTakesTheFootprintsOtherSideAtTheEdge() {
    let q = CGPoint(x: 280, y: 100), s = CGSize(width: 120, height: 20), image = CGSize(width: 300, height: 400)
    // Clockwise, it would start at the footprint's left edge (270) and run past 300: it ends at its right edge instead.
    #expect(AnnotationEditing.textOrigin(anchor: q, size: s, turns: 1, imageSize: image, pad: 0).x == 170)
    // Counter-clockwise near the left edge: it would end at 30 and start before 0, so it starts at 10.
    let left = CGPoint(x: 20, y: 300)
    #expect(AnnotationEditing.textOrigin(anchor: left, size: s, turns: 3, imageSize: image, pad: 0).x == 10)
    // Too wide for either side: it takes the other side and is pulled in to that edge.
    #expect(AnnotationEditing.textOrigin(anchor: CGPoint(x: 150, y: 100), size: CGSize(width: 250, height: 20), turns: 1,
                                         imageSize: image, pad: 4).x == 4)
    // Upright text stays exactly where it was placed, even past the edge.
    #expect(AnnotationEditing.textOrigin(anchor: CGPoint(x: 290, y: 100), size: s, turns: 0, imageSize: image, pad: 0) == CGPoint(x: 290, y: 90))
}

@Test func movedTurnedCaptionForgetsItsHeldAnchor() {
    let size = CGSize(width: 400, height: 300)
    let a = Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 300, y: 140), string: "A rather long caption"), style: .default)
    let t = AnnotationEditing.rotated(a, clockwise: true, imageSize: size, scale: 2)
    #expect(t.textAnchor != nil)
    let moved = AnnotationEditing.moved(t, dx: -100, dy: 0)
    let back = AnnotationEditing.rotated(moved, clockwise: false, imageSize: CGSize(width: 300, height: 400), scale: 2)
    // Turned back from where it was moved to, as if it had never been turned, not from the anchor it had before.
    var fresh = moved
    fresh.textAnchor = nil
    #expect(back.shape == AnnotationEditing.rotated(fresh, clockwise: false, imageSize: CGSize(width: 300, height: 400), scale: 2).shape)
}
