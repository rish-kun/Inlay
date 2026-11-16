import AppKit
import SnaplineUI

/// What the options panel shows: the current tool's options, laid out on demand.
@MainActor
protocol OptionsPanelContent: NSView {
    /// Lays the controls out at most `maxWidth` wide (wrapping onto rows as needed) and returns
    /// the size they take.
    func fit(maxWidth: CGFloat) -> CGSize
}

/// Shottr's floating options panel: the current tool's options in a small rounded panel over the
/// canvas's top right corner, under the toolbar. A "‹" at its leading end folds it into a tab
/// showing the tool's icon; clicking the tab opens it again. It wraps its options onto more
/// rows in a narrow window rather than ever reaching past the canvas.
@MainActor
final class OptionsPanel: NSView {
    /// From the canvas's edges.
    nonisolated static let inset: CGFloat = 8
    nonisolated static let verticalPadding: CGFloat = 6
    nonisolated static let leadingPadding: CGFloat = 4
    nonisolated static let trailingPadding: CGFloat = 8
    nonisolated static let buttonSide: CGFloat = 22
    /// Between the "‹" and the options.
    nonisolated static let buttonGap: CGFloat = 4
    nonisolated static let cornerRadius: CGFloat = 8

    /// The "‹" that folds the panel.
    let collapseButton = SLIconButton(icon: .chevronLeft, toolTip: "Hide Options", side: buttonSide, iconSide: 14)
    /// The folded panel: the tool's icon.
    let expandButton = SLIconButton(icon: .advanced, toolTip: "Show Options", side: buttonSide)
    /// The panel was folded (true) or opened by the user.
    var onToggle: ((Bool) -> Void)?
    /// Where scrolling over the panel goes (the canvas's scroll view).
    weak var scrollTarget: NSView?

    private(set) var collapsed = false
    private(set) var content: OptionsPanelContent?
    private var contentFrame = CGRect.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = Self.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        collapseButton.onPress = { [weak self] in self?.setCollapsed(true) }
        expandButton.onPress = { [weak self] in self?.setCollapsed(false) }
        for b in [collapseButton, expandButton] { addSubview(b) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Tool Options")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows `content` (the panel's other content views are hidden), the tab showing `icon`.
    func show(_ content: OptionsPanelContent, icon: SLIcon) {
        if content.superview !== self { addSubview(content, positioned: .below, relativeTo: collapseButton) }
        for v in subviews where v is OptionsPanelContent { v.isHidden = v !== content || collapsed }
        self.content = content
        expandButton.icon = icon
    }

    /// Folds or opens the panel, as its buttons do.
    func setCollapsed(_ fold: Bool) {
        guard fold != collapsed else { return }
        collapsed = fold
        content?.isHidden = fold
        onToggle?(fold)
    }

    /// The panel's size for content `size` (or folded), its padding and "‹" included.
    nonisolated static func size(content: CGSize, collapsed: Bool) -> CGSize {
        let tab = buttonSide + 2 * verticalPadding
        if collapsed { return CGSize(width: tab, height: tab) }
        return CGSize(width: leadingPadding + buttonSide + buttonGap + content.width + trailingPadding,
                      height: max(tab, content.height + 2 * verticalPadding))
    }

    /// The widest the options may be in a canvas `width` wide.
    nonisolated static func contentRoom(canvasWidth width: CGFloat) -> CGFloat {
        width - 2 * inset - leadingPadding - buttonSide - buttonGap - trailingPadding
    }

    /// A panel of `size` pinned `inset` inside the top right corner of `canvas` (y up).
    nonisolated static func frame(size: CGSize, in canvas: CGRect) -> CGRect {
        CGRect(x: canvas.maxX - inset - size.width, y: canvas.maxY - inset - size.height, width: size.width, height: size.height)
    }

    /// Lays the panel and its options out for `canvas`, the canvas's frame in the panel's superview.
    func place(in canvas: CGRect) {
        guard canvas.width > 0, canvas.height > 0, let content else { return }
        var used = CGSize.zero
        if !collapsed {
            used = content.fit(maxWidth: max(1, Self.contentRoom(canvasWidth: canvas.width)))
            contentFrame = CGRect(x: Self.leadingPadding + Self.buttonSide + Self.buttonGap, y: Self.verticalPadding,
                                  width: used.width, height: used.height)
        }
        let f = Self.frame(size: Self.size(content: used, collapsed: collapsed), in: canvas).integral
        if f != frame { frame = f }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The buttons sit level with the first row of options.
        let firstRow = collapsed ? bounds.height / 2 : contentFrame.maxY - min(contentFrame.height, SLTheme.controlHeight + 4) / 2
        let y = (firstRow - Self.buttonSide / 2).rounded()
        collapseButton.isHidden = collapsed
        expandButton.isHidden = !collapsed
        collapseButton.frame = CGRect(x: Self.leadingPadding, y: y, width: Self.buttonSide, height: Self.buttonSide)
        expandButton.frame = CGRect(x: Self.verticalPadding, y: y, width: Self.buttonSide, height: Self.buttonSide)
        if !collapsed { content?.frame = contentFrame }
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
    }

    // MARK: Surface (the toast's and menus')

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = SLTheme.cgColor(SLTheme.toastBackground, in: self)
        layer?.borderColor = SLTheme.cgColor(SLTheme.toastBorder, in: self)
        layer?.borderWidth = 1 / (window?.backingScaleFactor ?? 2)
        layer?.shadowOpacity = dark ? 0.35 : 0.12
    }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func viewDidChangeBackingProperties() { needsDisplay = true }

    // MARK: Pointer

    /// The panel takes its own clicks: none fall through to the canvas under it.
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func scrollWheel(with event: NSEvent) { scrollTarget?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { scrollTarget?.magnify(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// Rows for a run of items: which row each lands on when laid out left to right.
enum RowFlow {
    /// Greedy left-to-right flow: the row each of `widths` lands on, `spacing` apart, in
    /// `available` points (an item wider than that gets a row to itself).
    static func greedy(_ widths: [CGFloat], spacing: CGFloat, available: CGFloat) -> [Int] {
        var rows: [Int] = [], row = 0, x: CGFloat = 0
        for w in widths {
            if x > 0, x + spacing + w > available { row += 1; x = 0 }
            x += (x > 0 ? spacing : 0) + w
            rows.append(row)
        }
        return rows
    }

    /// `greedy` with its rows evened out: as few rows as filling each greedily, but filled to the
    /// narrowest width that still allows that, so no row is left holding one stray item.
    static func balanced(_ widths: [CGFloat], spacing: CGFloat, available: CGFloat) -> [Int] {
        let first = greedy(widths, spacing: spacing, available: available)
        let lastRow = first.last ?? 0
        // `hi` always fits in `lastRow + 1` rows; search whole points down to the widest item.
        var lo = (widths.max() ?? 0).rounded(.up) - 1, hi = available
        guard lastRow > 0, lo < hi else { return first }
        while hi - lo > 1 {
            let mid = ((lo + hi) / 2).rounded(.down)
            if (greedy(widths, spacing: spacing, available: mid).last ?? 0) <= lastRow { hi = mid } else { lo = mid }
        }
        return greedy(widths, spacing: spacing, available: hi)
    }
}
