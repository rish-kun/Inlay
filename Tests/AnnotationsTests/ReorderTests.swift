import Annotations
import CoreGraphics
import Foundation
import Testing

/// `EditOp.reorder`: one undoable z-order move (the CLI's `doc reorder`).
private func doc(_ n: Int) -> (EditorDocument, [UUID]) {
    var d = EditorDocument(imageSize: CGSize(width: 200, height: 100))
    var ids: [UUID] = []
    for i in 0..<n {
        let a = Annotation(id: UUID(), shape: .rect(CGRect(x: 10 * i, y: 10, width: 20, height: 20)), style: .default)
        d.apply(.add(a))
        ids.append(a.id)
    }
    return (d, ids)
}

@Test func reorderMovesUndoesAndRedoes() {
    var (d, ids) = doc(4)
    d.apply(.reorder(id: ids[0], from: 0, to: 3))
    #expect(d.annotations.map(\.id) == [ids[1], ids[2], ids[3], ids[0]])
    #expect(d.nextUndo == .reorder(id: ids[0], from: 0, to: 3))
    d.apply(.reorder(id: ids[3], from: 2, to: 0))
    #expect(d.annotations.map(\.id) == [ids[3], ids[1], ids[2], ids[0]])
    d.undo()
    #expect(d.annotations.map(\.id) == [ids[1], ids[2], ids[3], ids[0]])
    d.undo()
    #expect(d.annotations.map(\.id) == ids)
    d.redo()
    d.redo()
    #expect(d.annotations.map(\.id) == [ids[3], ids[1], ids[2], ids[0]])
    #expect(!d.canRedo)
}

@Test func reorderClampsAndSurvivesRemovalAroundIt() {
    var (d, ids) = doc(3)
    // An index past the end goes to the top.
    d.apply(.reorder(id: ids[0], from: 0, to: 99))
    #expect(d.annotations.last?.id == ids[0])
    // A removal after it, undone, leaves the reorder's undo intact.
    d.apply(.remove(d.annotations[0]))
    d.undo()
    d.undo()
    #expect(d.annotations.map(\.id) == ids)
}

@Test func snapshotsStillRoundTripWithReorderedAnnotations() throws {
    var (d, ids) = doc(3)
    d.apply(.reorder(id: ids[2], from: 2, to: 0))
    let data = try JSONEncoder().encode(d.snapshot)
    let back = try JSONDecoder().decode(EditorDocument.Snapshot.self, from: data)
    #expect(EditorDocument(restoring: back).annotations.map(\.id) == [ids[2], ids[0], ids[1]])
}
