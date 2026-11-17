import AppKit

/// One drawn item of a kit control (a segment, a tab, a radio button, a menu row) for VoiceOver.
/// The control sets its role, label, state and frame; pressing it runs `press`.
final class SLItemElement: NSAccessibilityElement {
    private let pressItem: @MainActor @Sendable () -> Bool

    init(press: @escaping @MainActor @Sendable () -> Bool) {
        pressItem = press
        super.init()
    }

    // Accessibility calls come on the main thread.
    override func accessibilityPerformPress() -> Bool {
        let press = pressItem
        return MainActor.assumeIsolated { press() }
    }
}

/// The items of a control drawn as a row or list of them, made the first time VoiceOver asks (so
/// nothing is made while no assistive app is running) and brought up to date each time it asks.
@MainActor final class SLItemElements {
    private(set) var elements: [SLItemElement] = []
    /// Posts an accessibility notification; replaceable in tests.
    static var post: (Any, NSAccessibility.Notification) -> Void = { NSAccessibility.post(element: $0, notification: $1) }

    /// One element per item, `press(i)` pressing item i; `update` sets each one's role, label,
    /// state and frame.
    func children(of parent: NSView, count: Int, press: @escaping @MainActor @Sendable (Int) -> Bool,
                  update: (Int, SLItemElement) -> Void) -> [SLItemElement] {
        if elements.count != count { elements = (0..<count).map { i in SLItemElement { press(i) } } }
        for (i, e) in elements.enumerated() {
            e.setAccessibilityParent(parent)
            update(i, e)
        }
        return elements
    }

    /// A radio button (or tab) `title`, on when `selected`, at `frame` in the parent.
    static func choice(_ e: SLItemElement, title: String, selected: Bool, enabled: Bool, frame: CGRect) {
        e.setAccessibilityRole(.radioButton)
        e.setAccessibilityLabel(title)
        e.setAccessibilityValue(NSNumber(value: selected))
        e.setAccessibilityEnabled(enabled)
        e.setAccessibilityFrameInParentSpace(frame)
    }

    /// A menu row `title`: checked (value 1, "checked") or unchecked when it can be, highlighted
    /// when `selected`.
    static func menuItem(_ e: SLItemElement, title: String, checked: Bool?, selected: Bool, frame: CGRect) {
        e.setAccessibilityRole(.menuItem)
        e.setAccessibilityLabel(title)
        e.setAccessibilityValue(checked.map { NSNumber(value: $0) })
        e.setAccessibilityValueDescription(checked.map { $0 ? "checked" : "unchecked" })
        e.setAccessibilitySelected(selected)
        e.setAccessibilityFrameInParentSpace(frame)
    }

    /// Tells VoiceOver the highlight moved to item `i` of `menu` (nil: off every row), once it has
    /// asked for the items.
    func announceHighlight(_ i: Int?, in menu: NSView) {
        guard !elements.isEmpty else { return }
        for (k, e) in elements.enumerated() { e.setAccessibilitySelected(k == i) }
        Self.post(menu, .selectedChildrenChanged)
        if let i, elements.indices.contains(i) {
            Self.post(elements[i], .focusedUIElementChanged)
            Self.post(elements[i], NSAccessibility.Notification(rawValue: "AXMenuItemSelected"))
        }
    }

    /// Tells VoiceOver choice `i` of `group` (a radio button or tile) is now the one on, however
    /// it got there (a click, a key, VoiceOver's press), once it has asked for the items.
    func announceChoice(_ i: Int, in group: NSView) {
        guard elements.indices.contains(i) else { return }
        for (k, e) in elements.enumerated() { e.setAccessibilityValue(NSNumber(value: k == i)) }
        Self.post(elements[i], .valueChanged)
        Self.post(group, .selectedChildrenChanged)
    }
}
