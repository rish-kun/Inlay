import AppKit
import Testing
@testable import SnaplineUI

/// Menu rows read as menu items: the title, a checkmark as value 1 ("checked"), separators left
/// out, the highlight as the selected child; pressing one chooses it.
@Test @MainActor func menuPanelRowsAreMenuItems() throws {
    var chosen: [String] = []
    let menu = SLMenuPanel(rows: [
        .item(title: "Pixelate", shortcut: nil, checked: true) { chosen.append("Pixelate") },
        .separator,
        .item(title: "Pixelate Text", shortcut: "T", checked: nil) { chosen.append("Pixelate Text") },
    ])
    menu.frame = CGRect(origin: .zero, size: menu.fittingSize)
    #expect(menu.isAccessibilityElement() && menu.accessibilityRole() == .menu)
    let items = try #require(menu.accessibilityChildren() as? [NSAccessibilityElement])
    #expect(items.map { $0.accessibilityRole() } == [.menuItem, .menuItem])
    #expect(items.map { $0.accessibilityLabel() } == ["Pixelate", "Pixelate Text"])
    #expect((items[0].accessibilityValue() as? NSNumber)?.boolValue == true && items[0].accessibilityValueDescription() == "checked")
    #expect(items[1].accessibilityValue() == nil)
    // Frames follow the rows: the second item sits below the separator, at the bottom.
    #expect(items[1].accessibilityFrameInParentSpace() == CGRect(x: 0, y: 0, width: menu.bounds.width, height: SLMenuPanel.rowHeight))
    #expect(menu.accessibilitySelectedChildren()?.isEmpty == true)
    menu.moveHighlight(1)
    #expect(menu.accessibilitySelectedChildren()?.first as? NSAccessibilityElement === items[0] && items[0].isAccessibilitySelected())
    menu.moveHighlight(1)
    #expect(!items[0].isAccessibilitySelected() && items[1].isAccessibilitySelected())
    #expect(items[1].accessibilityPerformPress() && chosen == ["Pixelate Text"])
}

/// A dropdown's open list reads as a menu: each option a menu item, the chosen one checked, the
/// highlighted one selected; pressing one picks it.
@Test @MainActor func dropdownListOptionsAreMenuItems() throws {
    let list = SLMenuList(options: ["PNG", "JPEG", "HEIC"], selected: 1, width: 120)
    var picked: Int?
    list.onPick = { picked = $0 }
    #expect(list.accessibilityRole() == .menu)
    let items = try #require(list.accessibilityChildren() as? [NSAccessibilityElement])
    #expect(items.map { $0.accessibilityLabel() } == ["PNG", "JPEG", "HEIC"] && items.allSatisfy { $0.accessibilityRole() == .menuItem })
    #expect(items.map { ($0.accessibilityValue() as? NSNumber)?.boolValue } == [false, true, false])
    #expect(list.accessibilitySelectedChildren()?.first as? NSAccessibilityElement === items[1])
    list.moveHighlight(1)
    #expect(items[2].isAccessibilitySelected() && !items[1].isAccessibilitySelected())
    #expect(items[0].accessibilityPerformPress() && picked == 0)
    // The list is flipped (row 0 at the top), so on screen the first item sits at the top too.
    let window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 120, height: 66), styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = list
    let top = window.convertToScreen(list.convert(CGRect(x: 0, y: 0, width: 120, height: 22), to: nil))
    #expect(top == CGRect(x: 200, y: 244, width: 120, height: 22))
    #expect(items[0].accessibilityFrame() == top)
    #expect(items[2].accessibilityFrame() == CGRect(x: 200, y: 200, width: 120, height: 22))
}

/// A palette reads as a radio group of named colours, the current one on; pressing one picks it.
@Test @MainActor func paletteSwatchesAreNamedRadioButtons() {
    var picked: Int?
    let palette = SLPaletteView(colors: [.red, .blue, .green], selected: 1, names: ["Red", "Blue"])
    palette.onPick = { picked = $0 }
    #expect(palette.isAccessibilityElement() && palette.accessibilityRole() == .radioGroup)
    let swatches = palette.subviews.flatMap(\.subviews).compactMap { $0 as? SLSwatch }
    #expect(swatches.map { $0.accessibilityRole() } == [.radioButton, .radioButton, .radioButton])
    #expect(swatches.map { $0.accessibilityLabel() } == ["Red", "Blue", "Colour 3"])
    #expect(swatches.map { ($0.accessibilityValue() as? NSNumber)?.boolValue } == [false, true, false])
    #expect(swatches[2].accessibilityPerformPress() && picked == 2)
    // A lone swatch (the options bar's colour button) stays a button.
    #expect(SLSwatch(color: .red).accessibilityRole() == .button)
}

/// The settings-only controls: tabs, radio buttons and tiles are pressable choices; the path field
/// is a button whose value is the path.
@Test @MainActor func settingsControlsExposeTheirChoices() throws {
    let tabs = SLTabBar(items: [(.gear, "General"), (.keyboard, "Hotkeys")])
    tabs.frame = CGRect(origin: .zero, size: tabs.intrinsicContentSize)
    var tab: Int?
    tabs.onChange = { tab = $0 }
    #expect(tabs.accessibilityRole() == .tabGroup)
    let tabItems = try #require(tabs.accessibilityTabs() as? [NSAccessibilityElement])
    #expect(tabItems.map { $0.accessibilityLabel() } == ["General", "Hotkeys"] && tabItems.allSatisfy { $0.accessibilityRole() == .radioButton })
    #expect((tabItems[0].accessibilityValue() as? NSNumber)?.boolValue == true)
    #expect(tabItems[1].accessibilityPerformPress() && tab == 1)
    #expect(((tabs.accessibilityChildren() as? [NSAccessibilityElement])?[1].accessibilityValue() as? NSNumber)?.boolValue == true)

    let radios = SLRadioGroup(options: ["Thumbnail", "Editor"], selected: 0)
    radios.frame = CGRect(origin: .zero, size: radios.intrinsicContentSize)
    var radio: Int?
    radios.onChange = { radio = $0 }
    #expect(radios.accessibilityRole() == .radioGroup)
    let radioItems = try #require(radios.accessibilityChildren() as? [NSAccessibilityElement])
    #expect(radioItems.map { $0.accessibilityLabel() } == ["Thumbnail", "Editor"])
    #expect(radioItems[1].accessibilityPerformPress() && radio == 1)
    radios.isEnabled = false
    #expect(!radioItems[0].accessibilityPerformPress() && radio == 1)

    let tiles = SLTilePicker(tiles: ["None", "Wallpaper"].map { SLTilePicker.Tile(title: $0) { _, _ in } }, selected: 1)
    tiles.frame = CGRect(origin: .zero, size: tiles.intrinsicContentSize)
    #expect(tiles.accessibilityRole() == .radioGroup)
    let tileItems = try #require(tiles.accessibilityChildren() as? [NSAccessibilityElement])
    #expect(tileItems.map { $0.accessibilityLabel() } == ["None", "Wallpaper"])
    #expect(tileItems.map { ($0.accessibilityValue() as? NSNumber)?.boolValue } == [false, true])
    #expect(tileItems[0].accessibilityPerformPress() && tiles.selectedIndex == 0)

    let path = SLPathField("~/Desktop")
    var pressed = false
    path.onPress = { pressed = true }
    #expect(path.accessibilityRole() == .button && path.accessibilityValue() as? String == "~/Desktop" && path.accessibilityLabel() == nil)
    path.toolTip = "Click to choose the screenshots folder"
    #expect(path.accessibilityLabel() == "Click to choose the screenshots folder")
    #expect(path.accessibilityPerformPress() && pressed)
}

@MainActor private func arrow(_ code: UInt16) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                     characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
}

/// Records what's posted to VoiceOver while `body` runs.
@MainActor private func posted(_ body: () -> Void) -> [(Any, NSAccessibility.Notification)] {
    var log: [(Any, NSAccessibility.Notification)] = []
    let saved = SLItemElements.post
    SLItemElements.post = { log.append(($0, $1)) }
    defer { SLItemElements.post = saved }
    body()
    return log
}

/// The palette's ring moved by keyboard: the swatch it lands on reads as chosen, and VoiceOver hears
/// of it (its value, the focus, the group's selection); a press at an end that moves nothing is quiet.
@Test @MainActor func movingThePaletteRingTellsVoiceOver() {
    let palette = SLPaletteView(colors: [.red, .blue, .green], selected: 1)
    let swatches = palette.subviews.flatMap(\.subviews).compactMap { $0 as? SLSwatch }
    let log = posted { _ = palette.popoverKeyDown(arrow(124)) }
    #expect(palette.highlighted == 2 && (swatches[2].accessibilityValue() as? NSNumber)?.boolValue == true)
    #expect(log.map(\.1) == [.valueChanged, .focusedUIElementChanged, .selectedChildrenChanged])
    #expect(log.first?.0 as? SLSwatch === swatches[2] && log.last?.0 as? SLPaletteView === palette)
    #expect(palette.accessibilitySelectedChildren()?.first as? SLSwatch === swatches[2])
    #expect(posted { _ = palette.popoverKeyDown(arrow(124)) }.isEmpty)
}

/// Settings radios and tiles move with the arrow keys, stopping at the ends, and each move tells
/// VoiceOver (once it has asked for the items) which choice is on now.
@Test @MainActor func settingsChoicesMoveByKeyboardAndTellVoiceOver() throws {
    let radios = SLRadioGroup(options: ["Thumbnail", "Editor", "None"], selected: 0)
    radios.frame = CGRect(origin: .zero, size: radios.intrinsicContentSize)
    var changes: [Int] = []
    radios.onChange = { changes.append($0) }
    let items = try #require(radios.accessibilityChildren() as? [NSAccessibilityElement])
    let log = posted { radios.keyDown(with: arrow(124)) }
    #expect(radios.selectedIndex == 1 && changes == [1])
    #expect(log.map(\.1) == [.valueChanged, .selectedChildrenChanged] && log.first?.0 as? NSAccessibilityElement === items[1])
    #expect((items[1].accessibilityValue() as? NSNumber)?.boolValue == true && (items[0].accessibilityValue() as? NSNumber)?.boolValue == false)
    radios.keyDown(with: arrow(126))
    radios.keyDown(with: arrow(123))
    #expect(radios.selectedIndex == 0 && changes == [1, 0])
    #expect(radios.focusRingMaskBounds.width == SLCheckbox.box)

    let tiles = SLTilePicker(tiles: ["None", "Wallpaper"].map { SLTilePicker.Tile(title: $0) { _, _ in } }, selected: 0)
    tiles.frame = CGRect(origin: .zero, size: tiles.intrinsicContentSize)
    let tileItems = try #require(tiles.accessibilityChildren() as? [NSAccessibilityElement])
    let tileLog = posted { tiles.keyDown(with: arrow(125)); tiles.keyDown(with: arrow(124)) }
    #expect(tiles.selectedIndex == 1 && tileLog.count == 2 && tileLog.first?.0 as? NSAccessibilityElement === tileItems[1])
    #expect(tiles.focusRingMaskBounds.size == SLTilePicker.tileSize)
}
