import AppKit
import Testing
import TestSupport
@testable import Editor

// The layout window's image strip takes the keyboard as a list: ← → move between images (picking
// the image in Devices mode), ⌥← ⌥→ move the image itself, Delete removes it, and VoiceOver reads
// each image by its place and size.

@MainActor private func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
}

@Test @MainActor func theLayoutTrayTakesTheKeyboard() throws {
    let tray = LayoutTray(frame: CGRect(x: 0, y: 0, width: 600, height: 84))
    let thumb = TestImages.solid(width: 12, height: 8, rgba: (90, 120, 200, 255))
    let ids = (0..<3).map { _ in UUID() }
    var items = ids.enumerated().map { i, id in
        LayoutTray.Item(id: id, thumbnail: thumb, aspect: 1.5, pixelSize: CGSize(width: 1200 + i * 100, height: 800))
    }
    tray.setItems(items)
    var selected: [UUID] = [], order: [[UUID]] = [], removed: [UUID] = []
    tray.onSelect = { id in selected.append(id); tray.selectedID = id }
    tray.onReorder = { order.append($0) }
    tray.onRemove = { id in
        removed.append(id)
        items.removeAll { $0.id == id }
        tray.setItems(items)
    }
    #expect(tray.acceptsFirstResponder && tray.canBecomeKeyView)

    // Devices mode: the arrows pick the image, as a click does; they stop at the ends.
    tray.selectable = true
    tray.selectedID = ids[0]
    #expect(tray.handleKey(key(124)) && selected == [ids[1]] && tray.keyboardItem == ids[1])
    #expect(tray.handleKey(key(124)) && tray.handleKey(key(124)) && selected == [ids[1], ids[2]])
    #expect(tray.handleKey(key(115)) && tray.keyboardItem == ids[0])   // Home

    // ⌥→ moves the image one place, keeping it under the keyboard; ⌥← past the start does nothing.
    #expect(tray.handleKey(key(124, .option)) && order == [[ids[1], ids[0], ids[2]]])
    #expect(tray.items.map(\.id) == [ids[1], ids[0], ids[2]] && tray.keyboardItem == ids[0])
    #expect(tray.handleKey(key(123, .option)) && tray.handleKey(key(123, .option)) && order.count == 2)
    #expect(tray.items.map(\.id) == ids)

    // VoiceOver: each image by its place and size, the one in use selected, with Remove and Move.
    let elements = try #require(tray.accessibilityChildren()).compactMap { $0 as? NSAccessibilityElement }
    #expect(elements.compactMap { $0.accessibilityLabel() } == ["Image 1 of 3, 1200 × 800", "Image 2 of 3, 1300 × 800", "Image 3 of 3, 1400 × 800"])
    #expect(elements.first?.isAccessibilitySelected() == true && elements.last?.isAccessibilitySelected() == false)
    #expect(elements.first?.accessibilityCustomActions()?.map(\.name) == ["Remove", "Move Left", "Move Right"])

    // Delete removes the image under the keyboard and moves on to the next.
    #expect(tray.handleKey(key(51)) && removed == [ids[0]] && tray.keyboardItem == ids[1] && selected.last == ids[1])
    #expect(tray.items.map(\.id) == [ids[1], ids[2]])
    // Other keys are left to the window.
    #expect(!tray.handleKey(key(0)))
}
