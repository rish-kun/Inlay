import AppKit
import Pin
import SnaplineUI

/// The dropdown's Pins section, while any pin is on screen: one row per pin, which opens that
/// pin's own options in the dropdown's place (opacity, click-through, lock, close: the menu its
/// right-click shows), so a click-through pin, which can't be right-clicked, is always reachable
/// from here. Then the way back for all of them, and Close All.
extension StatusMenu {
    func pinRows(_ manager: PinManager = .shared) -> [SLMenuPanel.Row] {
        let pins = manager.pins
        guard !pins.isEmpty else { return [] }
        var rows: [SLMenuPanel.Row] = [.separator]
        for pin in pins {
            rows.append(.item(title: Self.pinTitle(pin), shortcut: Self.pinDetail(pin), checked: nil) { [weak self, weak pin] in
                // The row's click closes the dropdown first; reopen with the pin's options after.
                DispatchQueue.main.async { if let pin { self?.showPinOptions(pin) } }
            })
        }
        if manager.anyClickThrough {
            rows.append(.item(title: "Make Pins Clickable", shortcut: manager.wayBack.token != nil ? PinWayBack.shortcutDisplay : nil,
                              checked: nil) { [weak manager] in manager?.makeAllClickable() })
        }
        if pins.count > 1 {
            rows.append(.item(title: "Close All Pins", shortcut: nil, checked: nil) { [weak manager] in manager?.closeAll() })
        }
        return rows
    }

    /// "Pin 2" for p2.
    static func pinTitle(_ pin: PinWindowController) -> String { "Pin \(pin.id.dropFirst())" }

    /// What sets it apart from a plain pin, in the shortcut column: "60%, click-through".
    static func pinDetail(_ pin: PinWindowController) -> String? {
        var parts: [String] = []
        if pin.opacity < 1 { parts.append("\(Int((pin.opacity * 100).rounded()))%") }
        if pin.clickThrough { parts.append("click-through") }
        if pin.locked { parts.append("locked") }
        if pin.difference { parts.append("difference") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func showPinOptions(_ pin: PinWindowController) {
        guard let button = item.button, pin.window?.isVisible == true else { return }
        let menu = SLMenuPanel(rows: pin.menuRows())
        menu.onActivate = { [weak self] in self?.popover.close() }
        popover.show(content: menu, relativeTo: button, edge: .below)
    }
}
