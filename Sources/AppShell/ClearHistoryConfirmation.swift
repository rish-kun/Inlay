import AppKit
import SnaplineUI

/// Clear Capture History asks first, in a kit popover beside what was clicked (the status item,
/// or the button in Settings): what goes, then Cancel or Clear. Return clears; Esc, Cancel or a
/// click elsewhere leaves everything kept.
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
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func confirm() {
        popover?.close()
        onClear()
    }

    func popoverKeyDown(_ event: NSEvent) -> Bool {
        guard event.keyCode == 36 || event.keyCode == 76 else { return false }   // Return, Enter
        confirm()
        return true
    }
}
