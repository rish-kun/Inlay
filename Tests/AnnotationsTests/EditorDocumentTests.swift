import CoreGraphics
import Foundation
import Testing
@testable import Annotations

@Test func addUndoRedo() {
    var d = EditorDocument(imageSize: CGSize(width: 800, height: 600))
    let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 10, y: 10, width: 50, height: 50)), style: .default)
    d.apply(.add(a)); #expect(d.annotations == [a])
    _ = d.undo(); #expect(d.annotations.isEmpty)
    _ = d.redo(); #expect(d.annotations == [a])
}

@Test func newEditClearsRedo() {
    var d = EditorDocument(imageSize: CGSize(width: 10, height: 10))
    d.apply(.add(Annotation(id: UUID(), shape: .line(from: .zero, to: CGPoint(x: 5, y: 5)), style: .default)))
    _ = d.undo(); d.apply(.add(Annotation(id: UUID(), shape: .oval(.zero), style: .default)))
    #expect(!d.canRedo)
}

@Test func cropIsUndoableWithoutImages() {
    var d = EditorDocument(imageSize: CGSize(width: 800, height: 600))
    #expect(d.cropRect == CGRect(x: 0, y: 0, width: 800, height: 600))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 100, y: 100, width: 200, height: 100)))
    _ = d.undo(); #expect(d.cropRect.width == 800)
}

@Test func updateReplacesInPlaceKeepingZOrder() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    let a = Annotation(id: UUID(), shape: .rect(.init(x: 0, y: 0, width: 10, height: 10)), style: .default)
    let b = Annotation(id: UUID(), shape: .oval(.init(x: 0, y: 0, width: 10, height: 10)), style: .default)
    d.apply(.add(a)); d.apply(.add(b))
    var a2 = a; a2.shape = .rect(.init(x: 5, y: 5, width: 10, height: 10))
    d.apply(.update(old: a, new: a2)); #expect(d.annotations.map(\.id) == [a.id, b.id])
}

@Test func undoingRemoveRestoresZOrder() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    let a = Annotation(id: UUID(), shape: .rect(.init(x: 0, y: 0, width: 10, height: 10)), style: .default)
    let b = Annotation(id: UUID(), shape: .oval(.init(x: 0, y: 0, width: 10, height: 10)), style: .default)
    d.apply(.add(a)); d.apply(.add(b)); d.apply(.remove(a))
    _ = d.undo()
    #expect(d.annotations.map(\.id) == [a.id, b.id])
}

@Test func styleTables() {
    #expect(AnnotationStyle.default.strokeWidth == 3 && AnnotationStyle.default.fontSize == 18)
    #expect(RGBAColor.palette.count == 8)
    #expect(RGBAColor.palette[0] == RGBAColor(r: 255.0 / 255, g: 12.0 / 255, b: 1.0 / 255, a: 1))
}

@Test func topmostHitWins() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 100))
    let a = Annotation(id: UUID(), shape: .rect(.init(x: 0, y: 0, width: 50, height: 50)), style: .init(color: .palette[0], sizeStep: 2, line: .solid, fill: .opaque))
    var b = a; b.id = UUID()
    d.apply(.add(a)); d.apply(.add(b))
    #expect(d.annotation(at: CGPoint(x: 25, y: 25), tolerance: 3)?.id == b.id)
}
