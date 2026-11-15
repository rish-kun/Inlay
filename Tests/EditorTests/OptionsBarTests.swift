import Testing
@testable import Editor
import Annotations

@Test @MainActor func arrowShowsArrowKinds() {
    let bar = OptionsBar()
    bar.configure(tool: .arrow, style: .default)
    #expect(!bar.arrowKind.isHidden && bar.fill.isHidden && bar.textStyle.isHidden && !bar.lineStyle.isHidden)
    bar.configure(tool: .text, style: .default)
    #expect(bar.arrowKind.isHidden && !bar.textStyle.isHidden && bar.lineStyle.isHidden)
    bar.configure(tool: .rectangle, style: .default)
    #expect(!bar.fill.isHidden && bar.fill.items.count == 4)
}

@Test @MainActor func pickingArrowKindChangesStyle() {
    let bar = OptionsBar()
    var got: AnnotationStyle?
    bar.onStyleChange = { got = $0 }
    bar.configure(tool: .arrow, style: .default)
    bar.arrowKind.press(at: 2)
    #expect(got?.arrow == .double)
    bar.configure(tool: .rectangle, style: .default)
    bar.fill.press(at: 1)
    #expect(got?.fill == .handDrawn)
}
