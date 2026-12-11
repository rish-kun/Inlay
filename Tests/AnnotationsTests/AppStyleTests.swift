import CoreGraphics
import Foundation
import Testing
@testable import Annotations

// Per-app styles' model: one look whatever document it came from, and applied as one undo step.

@Test func aLookIsTheSameWhicheverDocumentItsEffectsCameFrom() throws {
    let grain = ImageEffect(.grain)
    var again = grain
    again.id = UUID()   // each document gives its effects ids of their own
    let a = AppStyle(backdrop: .default, effects: [grain])
    #expect(a.sameLook(as: AppStyle(backdrop: .default, effects: [again])))
    #expect(!a.sameLook(as: AppStyle(backdrop: .default, effects: [])))
    var padded = Backdrop.default
    padded.padding = 80
    #expect(!a.sameLook(as: AppStyle(backdrop: padded, effects: [again])))
    #expect(AppStyle(backdrop: nil, effects: []).isPlain && !a.isPlain)
    // Applied elsewhere, effects get new ids but keep their look.
    #expect(a.freshEffects[0].id != grain.id && a.sameLook(as: AppStyle(backdrop: .default, effects: a.freshEffects)))
    // Codable, so new Backdrop fields ride along without changes here.
    let round = try JSONDecoder().decode(AppStyle.self, from: JSONEncoder().encode(a))
    #expect(round == a)
}

@Test func aGroupOfChangesIsOneUndoAndOneRedo() {
    var d = EditorDocument(imageSize: CGSize(width: 100, height: 80), scale: 1)
    d.apply(.spotlightDarkness(old: 5, new: 7))   // an edit before, which must survive the group's undo
    let fx = [ImageEffect(.vignette)]
    d.apply(group: [.backdrop(old: nil, new: .default), .effects(old: [], new: fx)])
    #expect(d.backdrop == .default && d.effects == fx)
    d.undo()
    #expect(d.backdrop == nil && d.effects.isEmpty && d.spotlightDarkness == 7, "one undo takes back the whole group, and only it")
    d.redo()
    #expect(d.backdrop == .default && d.effects == fx, "one redo puts it all back")
    d.undo()
    d.undo()
    #expect(d.spotlightDarkness == 5 && !d.canUndo)
    // Two groups in a row stay apart.
    d.apply(group: [.backdrop(old: nil, new: .default), .effects(old: [], new: fx)])
    var other = Backdrop.default
    other.padding = 10
    d.apply(group: [.backdrop(old: .default, new: other), .effects(old: fx, new: [])])
    d.undo()
    #expect(d.backdrop == .default && d.effects == fx)
    d.undo()
    d.redo()
    d.redo()
    #expect(d.backdrop == other && d.effects.isEmpty)
}
