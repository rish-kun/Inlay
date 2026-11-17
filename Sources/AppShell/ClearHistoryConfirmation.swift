import AppKit
import SnaplineUI

/// Clear Capture History asks first, in a kit popover beside what was clicked (the status item,
/// or the button in Settings): what goes, then Cancel or Clear. Return clears; Esc, Cancel or a
/// click elsewhere leaves everything kept. Tab and Shift-Tab move a focus ring between the buttons
/// and Space presses the ringed one, as in a system alert; VoiceOver reads it as a dialog.
@MainActor
final class ClearHistoryConfirmation: NSView, SLPopoverKeyHandling {
    let cancel = SLButton(title: "Cancel")
    let clear = SLButton(title: "Clear", style: .primary)
    private weak var popover: SLPopover?
    private let onClear: () -> Void

    /// Shows the question in `popover` beside `anchor`; `onClear` runs only on Clear (or Return).
    @discardableResult
    static func show(in popover: SLPopover, relativeTo anchor: NSView, onClear: @escaping () -> Void) -> ClearHistoryConfirmation {
        let view = ClearHistoryConfirmation(popover: popover, onClear: onClear)
        popover.show(content: view, relativeTo: anchor, edge: .below)
        return view
    }

    private init(popover: SLPopover, onClear: @escaping () -> Void) {
        self.popover = popover
        self.onClear = onClear
        super.init(frame: .zero)
        let title = SLLabel("Clear capture history?")
        let note = SLLabel("The kept captures and their edits are deleted from this Mac. This can't be undone.", style: .small)
        note.maxWidth = 244
        let buttons = NSStackView(views: [cancel, clear])
        buttons.spacing = 8
        let stack = NSStackView(views: [title, note, buttons])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 8
        stack.setCustomSpacing(14, after: note)
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        // The text stays left-aligned; only the buttons sit at the trailing edge.
        for v in [title, note] { v.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 10).isActive = true }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        cancel.onPress = { [weak self] in self?.popover?.close() }
        clear.onPress = { [weak self] in self?.confirm() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilitySubrole(.dialog)
        setAccessibilityLabel("Clear capture history?")
    }

    /// The button Tab last moved the focus ring to (nil: none yet).
    private(set) var focused: SLButton?

    required init?(coder: NSCoder) { fatalError("not used") }

    func confirm() {
        popover?.close()
        onClear()
    }

    func popoverKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 36, 76:                                                   // Return, Enter: the default button
            confirm()
        case 48:                                                       // Tab, Shift-Tab: the other button
            let order = [cancel, clear]
            let next = focused.flatMap { order.firstIndex(of: $0) }.map { order[($0 + 1) % order.count] }
                ?? (event.modifierFlags.contains(.shift) ? clear : cancel)
            for b in order { b.showsKeyFocus = b === next }
            focused = next
        case 49:                                                       // Space: the ringed button
            guard let focused else { return false }
            focused.performPress()
        default:
            return false
        }
        return true
    }
}
