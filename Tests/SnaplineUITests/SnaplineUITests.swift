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

// Round 15 (theme, revision 1): neutral greys with a barely perceptible warmth, the system accent
// for selection, the icon's green as a brand touch, and errors split from Shottr's red.
@Test func themePalette() {
    #expect(hex(SLTheme.label, .aqua) == "#282828" && hex(SLTheme.label, .darkAqua) == "#E6E6E6")
    #expect(hex(SLTheme.info, .aqua) == "#6B6B6B" && hex(SLTheme.info, .darkAqua) == "#AAAAAA")
    #expect(hex(SLTheme.windowBackground, .aqua) == "#F6F5F3" && hex(SLTheme.windowBackground, .darkAqua) == "#2A2A29")
    #expect(hex(SLTheme.barBackground, .aqua) == "#EDECEA" && hex(SLTheme.barBackground, .darkAqua) == "#333332")
    #expect(hex(SLTheme.surfaceRaised, .aqua) == "#FCFCFA" && hex(SLTheme.surfaceRaised, .darkAqua) == "#2F2F2E")
    #expect(hex(SLTheme.toastBackground, .darkAqua) == hex(SLTheme.surfaceRaised, .darkAqua))
    #expect(hex(SLTheme.toolSelected, .darkAqua) == "#4C4C4B")
    #expect(hex(SLTheme.brand, .aqua) == "#3B6B42" && hex(SLTheme.brand, .darkAqua) == "#4E8A58")
    #expect(hex(SLTheme.statusError, .aqua) == "#B93827" && hex(SLTheme.statusError, .darkAqua) == "#F27A6A")
    #expect(SLTheme.controlHeight == 24 && SLTheme.segmentWidth == 30)
}

/// Warm, never paper: a surface's red and blue channels differ by a few levels at most.
@Test func surfacesStayNeutral() {
    let surfaces = [SLTheme.windowBackground, SLTheme.barBackground, SLTheme.surfaceRaised, SLTheme.fieldBackground,
                    SLTheme.canvasBackground, SLTheme.thumbnailBackground]
    for c in surfaces {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                let s = c.usingColorSpace(.sRGB)!
                #expect(abs(s.redComponent - s.blueComponent) * 255 <= 3.5, "\(hex(c, appearance)) in \(appearance.rawValue)")
            }
        }
    }
}

/// Selection follows the user's system accent; errors no longer share a colour with it.
@Test func selectionUsesTheSystemAccentAndErrorsTheirOwnRed() {
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        #expect(hex(SLTheme.accent, appearance) == hex(.controlAccentColor, appearance))
        #expect(hex(SLTheme.accentOnImage, appearance) == hex(.controlAccentColor, appearance))
        #expect(hex(SLTheme.statusError, appearance) != hex(SLTheme.accent, appearance))
        #expect(hex(SLTheme.statusError, appearance) != "#FF0C01")
    }
}

/// Status marks read at 3:1 on the toast; error text and green brand ink at 4.5:1 on every chrome surface.
@Test func statusAndBrandColoursHaveContrast() {
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
        for mark in [SLTheme.statusSuccess, SLTheme.statusWarning, SLTheme.statusError, SLTheme.brand] {
            #expect(contrast(mark, over: SLTheme.surfaceRaised, appearance) >= 3, "\(hex(mark, appearance)) \(appearance.rawValue)")
        }
        for bg in [SLTheme.windowBackground, SLTheme.barBackground, SLTheme.surfaceRaised] {
            #expect(contrast(SLTheme.statusError, over: bg, appearance) >= 4.5, "error text, \(appearance.rawValue)")
            #expect(contrast(SLTheme.brandInk, over: bg, appearance) >= 4.5, "brand ink, \(appearance.rawValue)")
            #expect(contrast(SLTheme.info, over: bg, appearance) >= 4.5, "info, \(appearance.rawValue)")
            #expect(contrast(SLTheme.label, over: bg, appearance) >= 7, "label, \(appearance.rawValue)")
        }
    }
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
    bar.press(at: 0)
    bar.isEnabled = false
    bar.press(at: 2)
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

@Test @MainActor func buttonPressReports() {
    let b = SLButton(title: "Open System Settings", style: .primary)
    var pressed = 0
    b.onPress = { pressed += 1 }
    b.performPress()
    b.isEnabled = false
    b.performPress()
    #expect(pressed == 1 && b.intrinsicContentSize.width > 100)
}

@Test @MainActor func menuPanelHitTestingSkipsSeparators() {
    var fired: [String] = []
    let menu = SLMenuPanel(rows: [
        .item(title: "Fullscreen", shortcut: "⇧⌘1", checked: nil) { fired.append("full") },
        .separator,
        .item(title: "Quit", shortcut: "⌘Q", checked: nil) { fired.append("quit") },
    ])
    menu.frame = CGRect(origin: .zero, size: menu.fittingSize)
    let h = menu.bounds.height
    #expect(menu.rowIndex(at: CGPoint(x: 20, y: h - 5)) == 0)          // top row (y-up)
    #expect(menu.rowIndex(at: CGPoint(x: 20, y: h - SLMenuPanel.rowHeight - 3)) == nil)   // separator
    #expect(menu.rowIndex(at: CGPoint(x: 20, y: 4)) == 2)
    menu.activate(row: 2)
    menu.activate(row: 1)
    #expect(fired == ["quit"])
}

@Test @MainActor func multilineLabelWraps() {
    let l = SLLabel("one two three four five six seven eight nine ten eleven twelve", style: .body)
    l.maxWidth = 80
    #expect(l.intrinsicContentSize.width <= 80 && l.intrinsicContentSize.height > 20)
}

@Test @MainActor func toolbarLookUsesWiderFlatSegments() {
    let bar = SLSegmentedBar(items: [.init(icon: .select, toolTip: "V"), .init(icon: .arrow, toolTip: "A")], mode: .selectOne, look: .toolbar)
    bar.frame = CGRect(origin: .zero, size: bar.intrinsicContentSize)
    #expect(bar.intrinsicContentSize.width == 2 * SLTheme.toolbarItemWidth)
    #expect(bar.index(at: CGPoint(x: SLTheme.toolbarItemWidth + 2, y: 10)) == 1)
}

@Test @MainActor func radioGroupSelectsByClickPosition() {
    let r = SLRadioGroup(options: ["Thumbnail", "Editor"])
    r.frame = CGRect(origin: .zero, size: r.intrinsicContentSize)
    var got: [Int] = []
    r.onChange = { got.append($0) }
    #expect(r.index(at: CGPoint(x: 4, y: 10)) == 0 && r.index(at: CGPoint(x: r.bounds.width - 4, y: 10)) == 1)
    r.select(1, fromUser: true)
    r.select(1, fromUser: true)          // no change, no report
    r.select(0, fromUser: false)
    #expect(got == [1] && r.selectedIndex == 0)
}

@Test @MainActor func tilePickerReportsChoice() {
    let t = SLTilePicker(tiles: [.init(title: "A") { _, _ in }, .init(title: "B") { _, _ in }])
    t.frame = CGRect(origin: .zero, size: t.intrinsicContentSize)
    #expect(t.index(at: CGPoint(x: 10, y: 40)) == 0 && t.index(at: CGPoint(x: t.bounds.width - 10, y: 40)) == 1)
    var got: Int?
    t.onChange = { got = $0 }
    t.select(1, fromUser: true)
    #expect(got == 1 && t.selectedIndex == 1)
}

@Test @MainActor func infoItemSizesToWiderLine() {
    let i = SLInfoItem(value: "100%", caption: "Zoom")
    let narrow = i.intrinsicContentSize.width
    i.value = "3840×2160px"
    #expect(i.intrinsicContentSize.width > narrow && i.intrinsicContentSize.height == 30)
}

@Test @MainActor func menuPanelKeyboardMovesTheHighlightAndChooses() {
    var fired: [String] = []
    let menu = SLMenuPanel(rows: [
        .item(title: "Oval", icon: .oval, shortcut: "O", checked: nil) { fired.append("oval") },
        .separator,
        .item(title: "Counter", icon: .counter, shortcut: "C", checked: true) { fired.append("counter") },
        .item(title: "Paste Image", icon: .pasteImage, shortcut: "⌘V", checked: nil) { fired.append("paste") },
    ])
    func key(_ code: UInt16) -> Bool {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                 characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        return menu.popoverKeyDown(e)
    }
    #expect(menu.highlightedRow == nil)
    // Return and Space with nothing highlighted choose nothing, and stop at the menu all the same;
    // so do ← and →.
    #expect(key(36) && key(76) && key(49) && key(123) && key(124) && fired.isEmpty && menu.highlightedRow == nil)
    #expect(key(125) && menu.highlightedRow == 0)      // ↓ starts at the top
    #expect(key(125) && menu.highlightedRow == 2)      // skips the separator
    #expect(key(125) && key(125) && menu.highlightedRow == 3)   // stops at the end
    #expect(key(126) && menu.highlightedRow == 2)
    #expect(!key(0))                                   // other keys pass through
    #expect(key(36) && fired == ["counter"])
    let up = SLMenuPanel(rows: [.item(title: "A", shortcut: nil, checked: nil) {}, .item(title: "B", shortcut: nil, checked: nil) {}])
    up.moveHighlight(-1)                               // ↑ starts at the bottom
    #expect(up.highlightedRow == 1)
    // An icon column pushes the titles right, so the menu grows to fit them.
    let long = "Recognize the Text in the Whole Image"
    let plain = SLMenuPanel(rows: [.item(title: long, shortcut: nil, checked: nil) {}]).fittingSize.width
    let iconed = SLMenuPanel(rows: [.item(title: long, icon: .text, shortcut: nil, checked: nil) {}]).fittingSize.width
    #expect(iconed == plain + SLMenuPanel.iconSide + 8)
}

@Test @MainActor func popoverClosesAndDropsItsMonitorsWithItsParentWindow() {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let anchor = NSView(frame: CGRect(x: 10, y: 10, width: 30, height: 30))
    window.contentView!.addSubview(anchor)
    let popover = SLPopover()
    var closed = 0
    popover.onClose = { closed += 1 }
    popover.show(content: SLMenuPanel(rows: [.item(title: "A", shortcut: nil, checked: nil) {}]), relativeTo: anchor)
    #expect(popover.isShown && popover.installedHooks == 4)
    window.close()                                     // ⌘W with the popover open
    #expect(!popover.isShown && popover.installedHooks == 0 && closed == 1)
    #expect(window.childWindows?.isEmpty ?? true)
}

@Test @MainActor func popoverTakesKeysOnlyWhileItsWindowIsKeyAndClosesWhenItResigns() {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let anchor = NSView(frame: CGRect(x: 10, y: 10, width: 30, height: 30))
    window.contentView!.addSubview(anchor)
    let popover = SLPopover()
    let menu = SLMenuPanel(rows: [.item(title: "A", shortcut: nil, checked: nil) {}, .item(title: "B", shortcut: nil, checked: nil) {}])
    popover.show(content: menu, relativeTo: anchor)
    func key(_ code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }
    // The window isn't key (another app or window is): ↓ and Esc go on to whoever has the keyboard.
    #expect(!window.isKeyWindow)
    #expect(popover.keyDown(key(125)) != nil && menu.highlightedRow == nil)
    #expect(popover.keyDown(key(53)) != nil && popover.isShown)
    // The window going to the background closes the popover and drops its hooks.
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    #expect(!popover.isShown && popover.installedHooks == 0)
    window.close()
}

/// A window that can't become key, like the menu-bar item's `NSStatusBarWindow`.
private final class KeylessWindow: NSWindow {
    override var canBecomeKey: Bool { false }
}

@Test @MainActor func aMenuBarPopoverTakesKeysWhileSnaplineIsActiveAndClosesWhenItIsNot() {
    _ = NSApplication.shared
    let bar = KeylessWindow(contentRect: CGRect(x: 0, y: 0, width: 30, height: 22), styleMask: [.borderless], backing: .buffered, defer: true)
    bar.isReleasedWhenClosed = false
    let button = NSView(frame: bar.contentView!.bounds)
    bar.contentView!.addSubview(button)
    // An editor with its own popover, key at the time.
    let editor = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
    editor.isReleasedWhenClosed = false
    let editorAnchor = NSView(frame: CGRect(x: 10, y: 10, width: 30, height: 30))
    editor.contentView!.addSubview(editorAnchor)
    func key(_ code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }
    var active = true
    let popover = SLPopover()
    popover.isAppActive = { active }
    let menu = SLMenuPanel(rows: [.item(title: "A", shortcut: nil, checked: nil) {}, .item(title: "B", shortcut: nil, checked: nil) {}])
    popover.show(content: menu, relativeTo: button)
    #expect(popover.isShown && popover.installedHooks == 4)
    // Snapline active (an editor is key): ↓ and Esc are the menu's, so Esc never reaches the editor's Copy.
    #expect(popover.keyDown(key(125)) == nil && menu.highlightedRow == 0)
    // The editor's own popover still leaves keys alone while its window isn't key.
    let editorPopover = SLPopover()
    editorPopover.isAppActive = { active }
    let editorMenu = SLMenuPanel(rows: [.item(title: "C", shortcut: nil, checked: nil) {}])
    editorPopover.show(content: editorMenu, relativeTo: editorAnchor)
    #expect(!editor.isKeyWindow && editorPopover.keyDown(key(125)) != nil && editorMenu.highlightedRow == nil)
    editorPopover.close()
    // Another app active: keys pass on.
    active = false
    #expect(popover.keyDown(key(125)) != nil && menu.highlightedRow == 0)
    active = true
    #expect(popover.keyDown(key(53)) == nil && !popover.isShown && popover.installedHooks == 0)
    // Shown again, Snapline stopping being active closes it.
    popover.show(content: menu, relativeTo: button)
    NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
    #expect(!popover.isShown && popover.installedHooks == 0)
    bar.close()
    editor.close()
}

@Test @MainActor func aMenuBarPopoverOpenedWhileAnotherAppIsActiveTakesTheKeyboardItself() {
    _ = NSApplication.shared
    let bar = KeylessWindow(contentRect: CGRect(x: 0, y: 0, width: 30, height: 22), styleMask: [.borderless], backing: .buffered, defer: true)
    bar.isReleasedWhenClosed = false
    let button = NSView(frame: bar.contentView!.bounds)
    bar.contentView!.addSubview(button)
    func key(_ code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }
    var fired: [String] = []
    let popover = SLPopover()
    popover.isAppActive = { false }                    // another app is frontmost, and stays so
    let menu = SLMenuPanel(rows: [.item(title: "A", shortcut: nil, checked: nil) { fired.append("a") },
                                  .item(title: "B", shortcut: nil, checked: nil) { fired.append("b") }])
    menu.onActivate = { popover.close() }
    popover.show(content: menu, relativeTo: button)
    // Its own panel takes the keyboard, as a menu does, without activating Snapline; that panel
    // resigning key is one more way for it to close.
    let panel = popover.window!
    #expect(panel.canBecomeKey && panel.isKeyWindow && popover.installedHooks == 5)
    #expect(popover.keyDown(key(125)) == nil && popover.keyDown(key(125)) == nil && menu.highlightedRow == 1)
    #expect(popover.keyDown(key(36)) == nil && fired == ["b"] && !popover.isShown && popover.installedHooks == 0)
    // Opened again: Esc closes it; and a click in the other app (its panel resigning key) does too.
    popover.show(content: menu, relativeTo: button)
    #expect(popover.keyDown(key(53)) == nil && !popover.isShown)
    popover.show(content: menu, relativeTo: button)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: popover.window!)
    #expect(!popover.isShown && popover.installedHooks == 0 && fired == ["b"])
    bar.close()
}

@Test @MainActor func dropdownListTakesArrowsReturnAndEscThroughItsPopover() {
    _ = NSApplication.shared
    // A parent that can't be key, with Snapline active, so the popover takes keys without a key window.
    let window = KeylessWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let d = SLDropdown(options: ["PNG", "JPEG", "HEIC"], selected: 1)
    d.frame = CGRect(x: 10, y: 10, width: 120, height: 26)
    window.contentView!.addSubview(d)
    d.popover.isAppActive = { true }
    var got: [Int] = []
    d.onChange = { got.append($0) }
    func key(_ code: UInt16) -> NSEvent? {
        d.popover.keyDown(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                           characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
    }
    d.performPress()
    #expect(d.popover.isShown)
    // Return before any arrow key picks the checked row it opened on: the list closes, nothing
    // changes, and the key stops there instead of reaching the window underneath.
    #expect(key(36) == nil && !d.popover.isShown && got.isEmpty && d.selectedIndex == 1)
    d.performPress()
    #expect(key(0) == nil && d.popover.isShown)        // other keys without ⌘ stop at the list too
    let cmdQ = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12)!
    #expect(d.popover.keyDown(cmdQ) === cmdQ)          // ⌘ shortcuts go on to the menu bar
    #expect(key(123) == nil && key(124) == nil && d.popover.isShown)   // ← → stop at the list
    #expect(key(126) == nil && key(126) == nil && key(126) == nil)   // starts on the checked row, stops at the top
    #expect(key(125) == nil && key(125) == nil && key(125) == nil)   // and at the bottom
    #expect(key(36) == nil && !d.popover.isShown && got == [2] && d.title == "HEIC")
    // Space picks too; Esc closes without changing anything.
    d.performPress()
    #expect(key(126) == nil && key(49) == nil && !d.popover.isShown && got == [2, 1])   // opens on HEIC, one up
    d.performPress()
    #expect(key(125) == nil && key(53) == nil && !d.popover.isShown && got == [2, 1] && d.selectedIndex == 1)
    window.close()
}

@Test @MainActor func dropdownListOpensOnTheCheckedRowAndKeepsTheChoiceOnceThePointerLeaves() {
    func key(_ code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }
    let list = SLMenuList(options: ["Vertical", "Diagonal", "Radial"], selected: 2, width: 120)
    #expect(list.highlighted == 2)
    var picked: [Int] = []
    list.onPick = { picked.append($0) }
    // The pointer leaving clears the highlight; Space then keeps the checked row, still taking the key.
    list.mouseExited(with: NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                  context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!)
    #expect(list.highlighted == nil)
    #expect(list.popoverKeyDown(key(49)) && picked == [2])
    // ↓ from no highlight lands on the checked row too.
    #expect(list.popoverKeyDown(key(125)) && list.highlighted == 2)
    // A list with nothing in it still keeps the keys from the window, and picks nothing.
    let empty = SLMenuList(options: [], selected: 0, width: 120)
    empty.onPick = { picked.append($0) }
    #expect(empty.highlighted == nil && empty.popoverKeyDown(key(36)) && empty.popoverKeyDown(key(125)) && picked == [2])
}

@Test @MainActor func typingALetterAtAnOpenListHighlightsTheNextMatchAndGoesNoFurther() {
    _ = NSApplication.shared
    let window = KeylessWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let d = SLDropdown(options: ["Vertical", "Diagonal", "Radial", "Mesh", "Dots"], selected: 1)
    d.frame = CGRect(x: 10, y: 10, width: 120, height: 26)
    window.contentView!.addSubview(d)
    d.popover.isAppActive = { true }
    var got: [Int] = []
    d.onChange = { got.append($0) }
    func type(_ c: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent? {
        d.popover.keyDown(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                           characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!)
    }
    d.performPress()
    let list = d.popover.window!.contentView!.subviews.first as! SLMenuList
    #expect(list.highlighted == 1)
    #expect(type("d", code: 2) == nil && list.highlighted == 4)    // the next "D" after Diagonal: Dots
    #expect(type("D", code: 2) == nil && list.highlighted == 1)    // and round again, either case
    #expect(type("r", code: 15) == nil && list.highlighted == 2)
    #expect(type("x", code: 7) == nil && list.highlighted == 2)    // no match: nothing moves, the key still stops here
    #expect(type("-", code: 27) == nil && type("\t", code: 48) == nil && d.popover.isShown)   // nor does any other plain key reach the window
    #expect(type(" ", code: 49) == nil && got == [2] && !d.popover.isShown)
    window.close()
}

@Test @MainActor func sliderReportsFinalOnMouseUp() {
    let s = SLSlider(value: 10, range: 0...100)
    s.frame = NSRect(x: 0, y: 0, width: 116, height: 24)
    var events: [(Double, Bool)] = []
    s.onChange = { events.append(($0, $1)) }
    s.setValueFromUser(40, final: false)
    s.setValueFromUser(60, final: false)
    s.setValueFromUser(60, final: true)
    #expect(events.map(\.1) == [false, false, true])
    #expect(events.last?.0 == 60)
    #expect(abs(s.value(at: 8) - 0) < 0.001 && abs(s.value(at: 108) - 100) < 0.001 && abs(s.value(at: 58) - 50) < 0.001)
    s.setValueFromUser(500, final: true)
    #expect(s.value == 100)
}

private func typed(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
}

@Test @MainActor func aRowsShortcutTypedAtAnOpenMenuChoosesItAndOtherLettersTypeSelect() {
    var fired: [String] = []
    let menu = SLMenuPanel(rows: [
        .item(title: "Ruler", icon: .ruler, shortcut: "1 or 2", checked: nil) { fired.append("ruler") },
        .item(title: "Spotlight", icon: .spotlight, shortcut: "S", checked: nil) { fired.append("spotlight") },
        .separator,
        .item(title: "Settings…", shortcut: "⌘,", checked: nil) { fired.append("settings") },
        .item(title: "Open File…", shortcut: "⇧⌘O", checked: nil) { fired.append("open") },
        .item(title: "Oval", shortcut: "O", checked: nil) { fired.append("oval") },
        .item(title: "Launch at Login", shortcut: nil, checked: false) { fired.append("login") },
    ])
    var activations = 0
    menu.onActivate = { activations += 1 }
    #expect(menu.popoverKeyDown(typed("s", 1)) && fired == ["spotlight"])           // lower case, as typed
    #expect(menu.popoverKeyDown(typed("2", 19)) && fired.last == "ruler")           // either of "1 or 2"
    #expect(menu.popoverKeyDown(typed("o", 31)) && fired.last == "oval")            // "O", not "⇧⌘O"
    #expect(menu.popoverKeyDown(typed("O", 31, [.command, .shift])) && fired.last == "open")
    #expect(menu.popoverKeyDown(typed(",", 43, .command)) && fired.last == "settings")
    #expect(activations == 5 && menu.highlightedRow == nil)
    // A letter no shortcut uses highlights the next row starting with it, wrapping round; nothing runs.
    #expect(menu.popoverKeyDown(typed("l", 37)) && menu.highlightedRow == 6 && fired.count == 5)
    #expect(menu.popoverKeyDown(typed("r", 15)) && menu.highlightedRow == 0)
    // An unknown ⌘ chord goes on to the menu bar; a key with no character too.
    #expect(!menu.popoverKeyDown(typed("q", 12, .command)) && !menu.popoverKeyDown(typed("", 0)))
}

@Test @MainActor func aPalettePopoverTakesArrowsReturnDigitsAndEsc() {
    _ = NSApplication.shared
    let window = KeylessWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let anchor = NSView(frame: CGRect(x: 10, y: 10, width: 30, height: 30))
    window.contentView!.addSubview(anchor)
    let popover = SLPopover()
    popover.isAppActive = { true }
    var picked: [Int] = []
    let palette = SLPaletteView(colors: [.red, .green, .blue], selected: 1)
    palette.onPick = { picked.append($0); popover.close() }
    popover.show(content: palette, relativeTo: anchor, edge: .above)
    #expect(palette.highlighted == 1)
    #expect(popover.keyDown(typed("", 124)) == nil && popover.keyDown(typed("", 124)) == nil && palette.highlighted == 2)   // stops at the end
    #expect(popover.keyDown(typed("", 123)) == nil && palette.highlighted == 1)
    #expect(popover.keyDown(typed("", 36)) == nil && picked == [1] && !popover.isShown)
    popover.show(content: SLPaletteView(colors: [.red, .green, .blue], selected: nil), relativeTo: anchor)
    (popover.window?.contentView?.subviews.first as? SLPaletteView)?.onPick = { picked.append($0); popover.close() }
    #expect(popover.keyDown(typed("9", 25)) == nil && popover.isShown)      // no ninth colour: nothing, and no further
    #expect(popover.keyDown(typed("3", 20)) == nil && picked == [1, 2] && !popover.isShown)
    // Esc closes without picking; the swatch's next press shows it again as before.
    popover.show(content: palette, relativeTo: anchor)
    #expect(popover.keyDown(typed("", 53)) == nil && !popover.isShown && picked == [1, 2])
    popover.show(content: palette, relativeTo: anchor)
    #expect(popover.isShown && popover.keyDown(typed("", 49)) == nil && picked == [1, 2, 1])
    window.close()
}

@Test @MainActor func aPopoversPanelTakesItsParentWindowsAppearance() {
    _ = NSApplication.shared
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: name)
        let anchor = NSView(frame: CGRect(x: 10, y: 10, width: 30, height: 30))
        window.contentView!.addSubview(anchor)
        let popover = SLPopover()
        let menu = SLMenuPanel(rows: [.item(title: "A", shortcut: nil, checked: nil) {}])
        popover.show(content: menu, relativeTo: anchor)
        #expect(popover.window?.appearance?.name == name)
        #expect(menu.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == name)
        popover.close()
        window.close()
    }
}

// Round 9: letters by what they type, the US position only when there's no Latin character.
@Test func lettersFollowTheLayout() {
    #expect(SLKeys.letter(characters: "z", keyCode: 13) == "z")      // AZERTY's Z, at US W
    #expect(SLKeys.letter(characters: "W", keyCode: 6) == "w")       // Shift held
    #expect(SLKeys.letter(characters: ",", keyCode: 46) == nil)      // AZERTY's comma, at US M
    #expect(SLKeys.letter(characters: "1", keyCode: 18) == nil)
    #expect(SLKeys.letter(characters: "д", keyCode: 37) == "l")      // Russian: by position
    #expect(SLKeys.letter(characters: nil, keyCode: 6) == "z" && SLKeys.letter(characters: "", keyCode: 0) == "a")
    #expect(SLKeys.letter(characters: "\u{F702}", keyCode: 123) == nil)   // ←
}

@Test @MainActor func segmentedBarTitlesSizeEachSegment() {
    let bar = SLSegmentedBar(items: [.init(icon: .blur, toolTip: "Blur", title: "Blur"), .init(icon: .erase, toolTip: "Erase Text", title: "Erase Text")],
                             mode: .selectOne)
    #expect(bar.intrinsicContentSize.width == 60 && bar.width(titled: false) == 60)
    bar.showsTitles = true
    let w = bar.width(titled: true)
    #expect(bar.intrinsicContentSize.width == w && w > 60)
    bar.frame = CGRect(origin: .zero, size: bar.intrinsicContentSize)
    let first = bar.rect(forItem: 0), second = bar.rect(forItem: 1)
    #expect(first.minX == 0 && second.minX == first.maxX && second.maxX == w && second.width > first.width)
    #expect(bar.index(at: CGPoint(x: first.maxX - 1, y: 10)) == 0 && bar.index(at: CGPoint(x: first.maxX + 1, y: 10)) == 1)
    #expect(bar.index(at: CGPoint(x: w + 1, y: 10)) == nil)
    // Without a title on every item, icons stay.
    let mixed = SLSegmentedBar(items: [.init(icon: .blur, toolTip: "Blur", title: "Blur"), .init(icon: .erase, toolTip: "Erase")], mode: .selectOne)
    mixed.showsTitles = true
    #expect(mixed.intrinsicContentSize.width == 60)
}

/// WCAG contrast ratio of `fg` composited over `bg`, both as they look in `appearance`.
private func contrast(_ fg: NSColor, over bg: NSColor, _ appearance: NSAppearance.Name) -> Double {
    var ratio = 0.0
    NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
        let f = fg.usingColorSpace(.sRGB)!, b = bg.usingColorSpace(.sRGB)!
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func lum(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b) }
        let a = Double(f.alphaComponent)
        func mix(_ x: CGFloat, _ y: CGFloat) -> Double { Double(x) * a + Double(y) * (1 - a) }
        let lf = lum(mix(f.redComponent, b.redComponent), mix(f.greenComponent, b.greenComponent), mix(f.blueComponent, b.blueComponent))
        let lb = lum(Double(b.redComponent), Double(b.greenComponent), Double(b.blueComponent))
        ratio = (max(lf, lb) + 0.05) / (min(lf, lb) + 0.05)
    }
    return ratio
}

@Test func sliderTracksStandOutOnEveryPanel() {
    // Round 11: the empty track was white, invisible on the light options panel.
    for bg in [SLTheme.toastBackground, SLTheme.popoverBackground, SLTheme.barBackground, SLTheme.windowBackground] {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            #expect(contrast(SLTheme.sliderTrack, over: bg, appearance) >= 1.3, "\(appearance.rawValue)")
            #expect(contrast(SLTheme.controlPressed, over: bg, appearance) >= 1.3, "step slider, \(appearance.rawValue)")
        }
    }
}

/// The bar drawn into a bitmap: the alpha of the pixel at `p` (view points, y up) at 1x.
@MainActor private func alpha(of bar: SLSegmentedBar, at p: CGPoint) -> CGFloat {
    let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!
    bar.cacheDisplay(in: bar.bounds, to: rep)
    let k = CGFloat(rep.pixelsWide) / bar.bounds.width
    return rep.colorAt(x: Int(p.x * k), y: Int((bar.bounds.height - p.y) * k))?.alphaComponent ?? 0
}

// Round 12: a disabled grouped bar dims its selected segment's accent chip, not only the content.
@Test @MainActor func disabledGroupedBarDimsItsAccentChip() {
    let bar = SLSegmentedBar(items: [.init(icon: .blur, toolTip: "Blur"), .init(icon: .erase, toolTip: "Erase")], mode: .selectOne)
    bar.frame = CGRect(origin: .zero, size: bar.intrinsicContentSize)
    let corner = CGPoint(x: 4, y: bar.bounds.midY)               // in the chip, clear of the icon
    let enabled = alpha(of: bar, at: corner)
    bar.isEnabled = false
    let disabled = alpha(of: bar, at: corner)
    #expect(enabled > 0.9 && disabled < 0.6 && disabled > 0.1, "\(enabled) \(disabled)")
}

// Round 12: compact titles (the options panel's) and height; VoiceOver sees one element per segment.
@Test @MainActor func segmentedBarCompactMetricsAndAccessibility() {
    let bar = SLSegmentedBar(items: [.init(icon: .blur, toolTip: "Blur", title: "Blur"), .init(icon: .erase, toolTip: "Erase", title: "Erase")],
                             mode: .selectOne)
    bar.showsTitles = true
    let regular = bar.intrinsicContentSize.width
    bar.titleFont = .systemFont(ofSize: 11)
    bar.titlePadding = 6
    bar.barHeight = 22
    #expect(bar.intrinsicContentSize.width < regular - 15 && bar.intrinsicContentSize.height == 22)
    bar.frame = CGRect(origin: .zero, size: bar.intrinsicContentSize)
    var picked: Int?
    bar.onChange = { picked = $0 }
    let kids = bar.accessibilityChildren() as? [NSAccessibilityElement] ?? []
    #expect(kids.count == 2 && kids[1].accessibilityLabel() == "Erase" && (kids[0].accessibilityValue() as? NSNumber)?.boolValue == true)
    #expect(kids[1].accessibilityPerformPress() && picked == 1 && bar.selectedIndex == 1)
    bar.isEnabled = false
    #expect(!kids[0].accessibilityPerformPress() && picked == 1)
}

@Test @MainActor func dropdownAndCheckboxReadInVoiceOver() {
    let d = SLDropdown(options: ["Padding", "Shadow"], selected: 1)
    #expect(d.isAccessibilityElement() && d.accessibilityRole() == .popUpButton && d.accessibilityValue() as? String == "Shadow")
    let c = SLCheckbox(title: "Keep history", isOn: false)
    var on: Bool?
    c.onChange = { on = $0 }
    #expect(c.accessibilityRole() == .checkBox && c.accessibilityLabel() == "Keep history" && c.accessibilityValue() as? Int == 0)
    #expect(c.accessibilityPerformPress() && on == true && c.accessibilityValue() as? Int == 1)
    c.isEnabled = false
    #expect(!c.accessibilityPerformPress() && !c.isAccessibilityEnabled())
}
