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

// Round 9: Shottr's blur options: the strength slider, then the modes as words where there's room
// (round 10: on one row in the floating panel, else icons, then a second row).
@Test @MainActor func blurModesReadAsWordsWhenThePanelHasRoom() {
    let bar = OptionsBar()
    bar.configure(tool: .blur, style: .default)
    let wide = bar.fit(maxWidth: 1600)
    bar.frame = CGRect(origin: .zero, size: wide)
    bar.layout()
    #expect(bar.concealMode.showsTitles && bar.rows == 1 && !bar.clipsControls)
    #expect(bar.sizeSlider.frame.maxX < bar.concealMode.frame.minX && abs(bar.sizeSlider.frame.midY - bar.concealMode.frame.midY) < 1)
    // Just too narrow for the words on one row: icons, still one row.
    let icons = wide.width - bar.concealMode.width(titled: true) + bar.concealMode.width(titled: false)
    let narrower = bar.fit(maxWidth: wide.width - 1)
    #expect(!bar.concealMode.showsTitles && bar.rows == 1 && narrower.width == icons)
    #expect(bar.fit(maxWidth: wide.width).width == wide.width && bar.concealMode.showsTitles)
    // Narrower than the icons: a second row, the slider above the modes (round 17: with Redact
    // after the modes on their row).
    let two = bar.fit(maxWidth: icons - 1)
    bar.frame = CGRect(origin: .zero, size: two)
    bar.layout()
    #expect(bar.rows == 2 && two.width <= icons - 1 && !bar.clipsControls)
    #expect(bar.sizeSlider.frame.minY > bar.concealMode.frame.maxY)
    #expect(abs(bar.redact.frame.midY - bar.concealMode.frame.midY) < 1 && bar.redact.frame.minX > bar.concealMode.frame.maxX)
    #expect(two.height == 2 * OptionsBar.rowHeight + OptionsBar.rowSpacing)
}
