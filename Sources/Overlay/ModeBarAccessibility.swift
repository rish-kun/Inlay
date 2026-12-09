import AppKit

/// The all-in-one mode bar for VoiceOver. The bar is one bitmap on a layer, so its buttons are
/// accessibility elements of the overlay's view (`OverlayView`), made only when an assistive app
/// first asks for them: an overlay nobody queries builds nothing and announces nothing.
enum ModeBarAccessibility {
    /// The bar as it shows: its state, and each button's frame (display-local points, y up).
    struct Snapshot {
        var state: ModeBarState
        var items: [(item: ModeBarItem, frame: CGRect)]
    }

    /// What VoiceOver calls a button: its title and the key that picks it ("Area, 1").
    static func label(_ item: ModeBarItem, state: ModeBarState) -> String {
        switch item {
        case .mode(let m): "\(m.title), \(CaptureMode.allCases.firstIndex(of: m)! + 1)"
        case .timer: "Timer: \(timerValue(state.timer)), T"
        case .recall: "Previous area, R"
        }
    }

    static func timerValue(_ t: CaptureTimer) -> String { t == .off ? "off" : "\(t.rawValue) seconds" }
}

/// One of the mode bar's buttons for VoiceOver. It holds only which button it is: its label,
/// state and frame are read from the bar when asked, so it never goes stale. Accessibility calls
/// come on the main thread, the only one it is used on (as `SLItemElement`).
final class ModeBarElement: NSAccessibilityElement, @unchecked Sendable {
    let item: ModeBarItem
    nonisolated(unsafe) private weak var host: OverlayView?

    @MainActor init(item: ModeBarItem, host: OverlayView) {
        self.item = item
        self.host = host
        super.init()
    }

    /// The bar as it shows now, and where this button is on screen (nil: the bar is down).
    private func current() -> (state: ModeBarState, frame: CGRect)? {
        let item = item
        return MainActor.assumeIsolated { [host] in
            guard let host, let bar = host.modeBarItems?(), let frame = bar.items.first(where: { $0.item == item })?.frame else { return nil }
            return (bar.state, host.screenRect(frame))
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityParent() -> Any? { host }
    override func accessibilityRole() -> NSAccessibility.Role? { if case .mode = item { .radioButton } else { .button } }
    override func accessibilityLabel() -> String? { current().map { ModeBarAccessibility.label(item, state: $0.state) } }
    override func accessibilityFrame() -> NSRect { current()?.frame ?? .zero }

    override func accessibilityValue() -> Any? {
        guard let state = current()?.state else { return nil }
        switch item {
        case .mode(let m): return NSNumber(value: m == state.mode)
        case .timer: return ModeBarAccessibility.timerValue(state.timer)
        case .recall: return nil
        }
    }

    override func isAccessibilitySelected() -> Bool {
        if case .mode(let m) = item { return current()?.state.mode == m }
        return false
    }

    override func accessibilityPerformPress() -> Bool {
        let item = item
        return MainActor.assumeIsolated { [host] in
            guard let host, host.modeBarItems?() != nil, let press = host.onModeBarPress else { return false }
            press(item)
            return true
        }
    }
}
