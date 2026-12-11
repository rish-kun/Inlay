import AppKit
import SnaplineUI

/// Before and after in the dropdown, while captures are kept (both read the before from capture
/// history): Capture After takes the latest capture's area again and compares the two; Compare
/// Last Two Captures opens the two newest side by side.
extension StatusMenu {
    func compareRows() -> [SLMenuPanel.Row] {
        guard settings.keepCaptureHistory else { return [] }
        return [
            .item(title: "Capture After", shortcut: nil, checked: nil) { [weak self] in
                // As the other captures: the menu leaves the screen first, so it isn't in the shot.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.commands.captureAfter() }
            },
            .item(title: "Compare Last Two Captures", shortcut: nil, checked: nil) { [weak self] in self?.commands.compareLastTwo() },
        ]
    }
}
