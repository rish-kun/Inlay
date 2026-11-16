import CoreGraphics
import Foundation
import Testing
import TestSupport
import Imaging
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

@Test func resizeExportsScaledImage() {
    let base = TestImages.topRowRed(width: 100, height: 80)
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80))
    d.apply(.resize(old: 1, new: 0.5))
    #expect(d.outputSize == CGSize(width: 50, height: 40))
    let out = Exporter.render(base: base, document: d, scale: 1)!
    #expect(out.width == 50 && out.height == 40)
    #expect(PixelReader.color(out, at: .zero)?.g ?? 255 < 200)          // the red top row survives, upright
    #expect(PixelReader.color(out, at: CGPoint(x: 10, y: 30))?.g == 255)
    d.undo()
    #expect(d.outputScale == 1 && d.outputSize == CGSize(width: 100, height: 80))
}

@Test func rasterizeKeepsCropAndClearsUndo() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80), scale: 2)
    d.apply(.add(Annotation(id: UUID(), shape: .line(from: .zero, to: CGPoint(x: 9, y: 9)), style: .default)))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 10, y: 10, width: 50, height: 40)))
    d.apply(.resize(old: 1, new: 2))
    let r = d.rasterized()
    #expect(r.annotations.isEmpty && !r.canUndo && !r.canRedo)
    #expect(r.cropRect == CGRect(x: 10, y: 10, width: 50, height: 40) && r.outputScale == 2 && r.scale == 2)
}

@Test func outputSizeIsCapped() {
    var d = EditorDocument(imageSize: CGSize(width: 6000, height: 4000))
    #expect(d.allowsOutputScale(4) == false)   // 384 MP
    #expect(d.allowsOutputScale(2))            // 96 MP
    d.apply(.resize(old: 1, new: 2))
    #expect(d.outputSize == CGSize(width: 12000, height: 8000))
}

@Test func snapshotRoundTripsEverythingButTheHistory() throws {
    var d = EditorDocument(imageSize: CGSize(width: 400, height: 300), scale: 2)
    d.apply(.add(Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 5, y: 6), string: "Hi"), style: .default)))
    d.apply(.crop(old: d.cropRect, new: CGRect(x: 10, y: 10, width: 100, height: 80)))
    d.apply(.spotlightDarkness(old: 5, new: 7))
    d.apply(.resize(old: 1, new: 0.5))
    d.apply(.backdrop(old: nil, new: .default))
    let data = try JSONEncoder().encode(d.snapshot)
    let back = EditorDocument(restoring: try JSONDecoder().decode(EditorDocument.Snapshot.self, from: data))
    #expect(back.snapshot == d.snapshot && !back.canUndo && back.outputSize == d.outputSize)
}
