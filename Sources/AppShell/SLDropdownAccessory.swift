import AppKit
import SnaplineUI

/// "Format:" + kit dropdown, for the Save As dialog's accessory area.
@MainActor
final class SLDropdownAccessory: NSView {
    private let dropdown: SLDropdown
    var onChange: ((Int) -> Void)? { didSet { dropdown.onChange = onChange } }
    var selectedIndex: Int { dropdown.selectedIndex }

    init(options: [String]) {
        dropdown = SLDropdown(options: options)
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 40))
        let label = SLLabel("Format:")
        let stack = NSStackView(views: [label, dropdown])
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: centerXAnchor), stack.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
