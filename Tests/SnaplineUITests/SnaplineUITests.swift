import AppKit
import Testing
@testable import SnaplineUI

private func hex(_ c: NSColor, _ appearance: NSAppearance.Name) -> String {
    var out = ""
    NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
        let s = c.usingColorSpace(.sRGB)!
        out = String(format: "#%02X%02X%02X", Int((s.redComponent * 255).rounded()), Int((s.greenComponent * 255).rounded()), Int((s.blueComponent * 255).rounded()))
    }
    return out
}

@Test func themeMatchesShottr() {
    #expect(hex(SLTheme.accent, .aqua) == "#FF0C01")
    #expect(hex(SLTheme.label, .aqua) == "#282828" && hex(SLTheme.label, .darkAqua) == "#D0D0D0")
    #expect(hex(SLTheme.info, .aqua) == "#747474" && hex(SLTheme.info, .darkAqua) == "#A2A2A2")
    #expect(SLTheme.controlHeight == 24 && SLTheme.segmentWidth == 30 && SLTheme.bottomBarHeight == 48)
}

@Test func everyIconHasAPathInsideItsRect() {
    let rect = CGRect(x: 0, y: 0, width: 40, height: 40)
    for icon in SLIcon.allCases {
        let box = icon.path(in: rect).boundingBoxOfPath
        #expect(!box.isEmpty, "\(icon) is empty")
        #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(box), "\(icon) leaves its rect: \(box)")
    }
}

@Test @MainActor func segmentedBarHitTestingAndSelectOne() {
    let bar = SLSegmentedBar(items: [.init(icon: .arrow, toolTip: "A"), .init(icon: .text, toolTip: "T"), .init(icon: .crop, toolTip: "V")], mode: .selectOne)
    bar.frame = CGRect(origin: .zero, size: bar.intrinsicContentSize)
    #expect(bar.intrinsicContentSize.width == 90)
    #expect(bar.index(at: CGPoint(x: 5, y: 10)) == 0 && bar.index(at: CGPoint(x: 45, y: 10)) == 1 && bar.index(at: CGPoint(x: 89, y: 10)) == 2)
    #expect(bar.index(at: CGPoint(x: 95, y: 10)) == nil)
    var reported: [Int] = []
    bar.onChange = { reported.append($0) }
    bar.press(at: 1)
    #expect(bar.selectedIndex == 1 && reported == [1])
}

@Test @MainActor func segmentedBarMomentaryAndDisabled() {
    let bar = SLSegmentedBar(items: [.init(icon: .copy, toolTip: "Copy"), .init(icon: .save, toolTip: "Save"), .init(icon: .pin, toolTip: "Pin")], mode: .momentary)
    var reported: [Int] = []
    bar.onChange = { reported.append($0) }
    bar.setEnabled(false, at: 2)
    bar.press(at: 0); bar.press(at: 2)
    #expect(reported == [0] && bar.selectedIndex == nil)
}

@Test @MainActor func stepSliderSnapsAndClamps() {
    let s = SLStepSlider(steps: 8)
    s.frame = CGRect(x: 0, y: 0, width: 150, height: 24)
    #expect(s.step(at: -50) == 0 && s.step(at: 500) == 7)
    let t3 = s.tickX(3)
    #expect(s.step(at: t3 + 2) == 3)
    var got: Int?
    s.onChange = { got = $0 }
    s.step = 5
    #expect(got == nil)            // programmatic changes don't report
    s.setStepFromUser(6)
    #expect(got == 6 && s.step == 6)
}

@Test @MainActor func checkboxToggles() {
    let c = SLCheckbox(title: "Copy")
    var got: Bool?
    c.onChange = { got = $0 }
    c.performPress()
    #expect(c.isOn && got == true)
    c.performPress()
    #expect(!c.isOn && got == false)
}

@Test @MainActor func dropdownReportsSelection() {
    let d = SLDropdown(options: ["Editor", "Thumbnail"])
    var got: Int?
    d.onChange = { got = $0 }
    d.select(1, fromUser: true)
    #expect(d.selectedIndex == 1 && got == 1 && d.title == "Thumbnail")
    d.select(0, fromUser: false)
    #expect(got == 1 && d.title == "Editor")
}

@Test @MainActor func labelSizesToText() {
    let l = SLLabel("Hello", style: .info)
    #expect(l.intrinsicContentSize.width > 10 && l.intrinsicContentSize.height > 8)
}
