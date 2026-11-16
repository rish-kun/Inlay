import AppKit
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

// Round 9: Shottr's blur bar: the strength slider, then the modes as words where there's room.
@Test @MainActor func blurModesReadAsWordsWhenTheBarHasRoom() {
    let bar = OptionsBar()
    bar.configure(tool: .blur, style: .default)
    let compact = bar.contentWidth
    bar.frame = CGRect(x: 0, y: 0, width: 1686, height: OptionsBar.height)
    #expect(bar.concealMode.showsTitles && bar.contentWidth == compact)
    bar.layoutSubtreeIfNeeded()
    #expect(bar.sizeSlider.frame.maxX < bar.concealMode.frame.minX)
    #expect(bar.concealMode.frame.maxX <= 1686 - OptionsBar.horizontalInset)
    bar.frame = CGRect(x: 0, y: 0, width: compact, height: OptionsBar.height)   // the narrowest bar: icons
    #expect(!bar.concealMode.showsTitles)
    bar.frame = CGRect(x: 0, y: 0, width: compact + bar.concealMode.width(titled: true) - bar.concealMode.width(titled: false), height: OptionsBar.height)
    #expect(bar.concealMode.showsTitles)
    bar.configure(tool: .arrow, style: .default)
    bar.configure(tool: .blur, style: .default)
    #expect(bar.concealMode.showsTitles)
}
