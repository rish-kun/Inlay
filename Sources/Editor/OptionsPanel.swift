import AppKit
import SnaplineUI

/// What the options panel shows: the current tool's options, laid out on demand.
@MainActor
protocol OptionsPanelContent: NSView {
    /// Lays the controls out at most `maxWidth` wide (wrapping onto rows as needed) and returns
    /// the size they take.
    func fit(maxWidth: CGFloat) -> CGSize
    /// The panel's padding above and below the controls.
    var panelPadding: CGFloat { get }
}

extension OptionsPanelContent {
    var panelPadding: CGFloat { OptionsPanel.verticalPadding }
}

/// Shottr's floating options panel: the current tool's options in a small rounded panel over the
/// canvas's top right corner, under the toolbar. A "‹" at its leading end folds it into a tab
/// showing the tool's icon; clicking the tab opens it again (⌥⌘O does either). It wraps its
/// options onto more rows in a narrow window rather than ever reaching past the canvas, and folds
/// itself over a canvas too short for it (`autoFolds`) until it's opened there.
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
    /// The folded tab's padding around its button (a 28 pt square, as tall as the options' panel).
    nonisolated static let tabPadding: CGFloat = 3
    /// The least image a canvas keeps visible under the open panel; with less, it folds.
    nonisolated static let minImageBelow: CGFloat = 60
    /// The fold key, as the tooltips show it.
    static let foldKey = "⌥⌘O"

    /// The "‹" that folds the panel.
    let collapseButton = SLIconButton(icon: .chevronLeft, toolTip: "Hide Options (\(foldKey))", side: buttonSide, iconSide: 14)
    /// The folded panel: the tool's icon.
    let expandButton = SLIconButton(icon: .advanced, toolTip: "Show Options (\(foldKey))", side: buttonSide)
    /// The user folded (true) or opened the panel.
    var onToggle: ((Bool) -> Void)?
    /// Where scrolling over the panel goes (the canvas's scroll view).
    weak var scrollTarget: NSView?

    /// Whether the panel shows as its tab: the user folded it, or it folded itself.
    var collapsed: Bool { folded || autoFolded }
    /// The user's fold: one choice for the session (the editor sets it from there).
    private(set) var folded = false
    /// The canvas is too short for the open panel (`autoFolds`), and the user hasn't opened it here.
    private(set) var autoFolded = false
    /// The user opened the panel in this editor while it had folded itself: it stays open here.
    private var keepsOpen = false
    private(set) var content: OptionsPanelContent?
    private var contentFrame = CGRect.zero
    private var padding: CGFloat { collapsed ? Self.tabPadding : content?.panelPadding ?? Self.verticalPadding }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = Self.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = false
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        collapseButton.onPress = { [weak self] in self?.toggleFromUser() }
        expandButton.onPress = { [weak self] in self?.toggleFromUser() }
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

    /// Folds the open panel or opens the folded one, as its "‹" and tab do (and ⌥⌘O).
    func toggleFromUser() { setCollapsed(!collapsed) }

    /// Folds or opens the panel as the user does: the choice goes to `onToggle` (the session's).
    /// Opening a panel that folded itself keeps it open in this editor.
    func setCollapsed(_ fold: Bool) {
        guard fold != collapsed else { return }
        if !fold, autoFolded { keepsOpen = true; autoFolded = false }
        folded = fold
        content?.isHidden = collapsed
        onToggle?(fold)
    }

    /// Takes the session's fold (another editor changed it); no `onToggle`.
    func syncFolded(_ fold: Bool) {
        guard fold != folded else { return }
        folded = fold
        content?.isHidden = collapsed
    }

    /// Whether the open panel, `panelHeight` tall, folds itself over a canvas `canvasHeight` tall
    /// showing `imageHeight` points of image: the canvas can't hold it (with its insets) above
    /// `minImageBelow` of image, or, floating over the image (`floats`: not the Backdrop's, which
    /// the image keeps clear of), the image shows shorter than three of it.
    nonisolated static func autoFolds(panelHeight: CGFloat, canvasHeight: CGFloat, imageHeight: CGFloat, floats: Bool) -> Bool {
        canvasHeight < panelHeight + 2 * inset + minImageBelow || (floats && imageHeight < 3 * panelHeight)
    }

    /// The panel's size for content `size` (or folded), its padding and "‹" included.
    nonisolated static func size(content: CGSize, collapsed: Bool, padding: CGFloat = verticalPadding) -> CGSize {
        let tab = buttonSide + 2 * tabPadding
        if collapsed { return CGSize(width: tab, height: tab) }
        return CGSize(width: leadingPadding + buttonSide + buttonGap + content.width + trailingPadding,
                      height: max(tab, content.height + 2 * padding))
    }

    /// The widest the options may be in a canvas `width` wide.
    nonisolated static func contentRoom(canvasWidth width: CGFloat) -> CGFloat {
        width - 2 * inset - leadingPadding - buttonSide - buttonGap - trailingPadding
    }

    /// A panel of `size` pinned `inset` inside the top right corner of `canvas` (y up).
    nonisolated static func frame(size: CGSize, in canvas: CGRect) -> CGRect {
        CGRect(x: canvas.maxX - inset - size.width, y: canvas.maxY - inset - size.height, width: size.width, height: size.height)
    }

    /// Lays the panel and its options out for `canvas`, the canvas's frame in the panel's
    /// superview, over `imageHeight` points of image (at most the canvas's height); it folds itself
    /// when that is too short for it.
    func place(in canvas: CGRect, imageHeight: CGFloat, floats: Bool) {
        guard canvas.width > 0, canvas.height > 0, let content else { return }
        let used = content.fit(maxWidth: max(1, Self.contentRoom(canvasWidth: canvas.width)))
        let open = Self.size(content: used, collapsed: false, padding: content.panelPadding)
        autoFolded = !keepsOpen && Self.autoFolds(panelHeight: open.height, canvasHeight: canvas.height, imageHeight: imageHeight, floats: floats)
        content.isHidden = collapsed
        contentFrame = CGRect(x: Self.leadingPadding + Self.buttonSide + Self.buttonGap, y: padding, width: used.width, height: used.height)
        let f = Self.frame(size: collapsed ? Self.size(content: used, collapsed: true) : open, in: canvas).integral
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
        expandButton.frame = CGRect(x: Self.tabPadding, y: y, width: Self.buttonSide, height: Self.buttonSide)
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
