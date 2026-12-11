import AppKit
import Annotations
import Imaging
import SnaplineUI

/// The editor's compact top bar, laid out like Shottr's: Copy | Save | Pin · drag-out handle ·
/// the main tools and a "…" button holding the rest … colour under the cursor, image size and
/// zoom as two-line readouts. A wide window shows more tools, one by one in `entries` order, up
/// to all of them (the "…" then goes); tools past the ninth come only once every readout fits.
/// As the window narrows the colour readout gives way first, then
/// tools move into the overflow down to five, the bar tightens, Ruler goes, and only then does
/// the size readout fold into the zoom's (the size, "320×180", in place of its caption); zoom
/// always stays (see `fit`). Built from SnaplineUI controls in an `SLTitleBar`, 52 pt tall with
/// a 32 pt tool pitch like Shottr's (29 pt when tightened).
@MainActor
final class EditorToolbar {
    enum Action: Int { case copy, save, pin }

    var onAction: ((Action) -> Void)?
    var onTool: ((Tool) -> Void)?
    var onAddCapture: (() -> Void)?
    var onPasteImage: (() -> Void)?

    /// Every tool strip entry, most used first: a prefix shows in the bar, the rest in the overflow.
    /// Shottr's main tools lead; Blur stays in the bar because redacting is so common.
    nonisolated static let entries: [ToolbarEntry] = [
        .tool(.crop), .tool(.arrow), .tool(.text), .tool(.ruler), .tool(.rectangle), .tool(.highlighter), .tool(.spotlight),
        .tool(.freehand), .tool(.blur), .tool(.line), .tool(.backdrop), .tool(.counter),
        .tool(.oval), .tool(.magnifier), .tool(.effects), .addCapture, .pasteImage,
    ]
    /// How many entries the bar shows before any readout gives way: one more than Shottr's
    /// eight, so a window hugging Shottr's reference capture (843 pt) still fits every readout.
    /// Past this, tools join only in a window wide enough for them and every readout too.
    nonisolated static let maxInline = 9
    /// The tools that never leave the bar: Select, Arrow, Text and Rectangle. Ruler, fifth in
    /// Shottr's order, is the last to leave. The window's minimum width keeps room for these
    /// four, the "…" and the zoom.
    nonisolated static let minInline = 4
    nonisolated static let actionCount = 3

    /// The entries shown in the bar when `n` fit: the first `n`, except that at the core
    /// count Ruler gives way to Rectangle.
    nonisolated static func inlineEntries(_ n: Int) -> [ToolbarEntry] {
        guard n <= minInline else { return Array(entries.prefix(n)) }
        return Array(entries.prefix(minInline + 1).filter { $0 != .tool(.ruler) }.prefix(n))
    }

    /// The bar's spacing: Shottr's, or tightened for a narrow window.
    struct Metrics: Equatable {
        var pitch: CGFloat
        var afterActions: CGFloat
        var afterHandle: CGFloat
        /// The least room left between the tools and the readouts: with the selected chip's
        /// inset in its slot, at least 8 pt between a lit "…" and the readout's text.
        var minGap: CGFloat
        static let regular = Metrics(pitch: SLTheme.toolbarItemWidth, afterActions: 10, afterHandle: 12, minGap: 10)
        static let compact = Metrics(pitch: 29, afterActions: 4, afterHandle: 4, minGap: 7)

        /// Everything in the bar but the tool strip and the readouts.
        var fixedWidth: CGFloat {
            SLTitleBar.trafficLightsInset + CGFloat(EditorToolbar.actionCount) * pitch + afterActions
                + DragHandleView.size.width + afterHandle + EditorToolbar.trailingInset + minGap
        }
    }

    /// How the bar is laid out at some width.
    struct Fit: Equatable {
        var inline: Int
        /// 0: all readouts; 1: colour and contrast hidden; 2: the size under the zoom, as its caption;
        /// 3: the zoom alone.
        var readoutLevel: Int
        var metrics: Metrics
    }

    let actions = SLSegmentedBar(items: [
        .init(icon: .copy, toolTip: "Copy (Esc or ⌘C)"),
        .init(icon: .save, toolTip: "Save (⌘S)"),
        .init(icon: .pin, toolTip: "Pin to Screen (⌘P)"),
    ], mode: .momentary, look: .toolbar)
    let tools = SLSegmentedBar(items: [], mode: .selectOne, look: .toolbar)
    let dragHandle = DragHandleView()
    private let swatch = SLSwatch(color: .black, side: 22)
    let colorInfo = SLInfoItem(value: "#000000", caption: "Tab to copy")
    let sizeInfo = SLInfoItem(caption: "Image size")
    /// Contrast inside the selection box; shown only while there is one.
    let contrastInfo = SLInfoItem(caption: "WCAG contrast")
    let zoomInfo = SLInfoItem(caption: "Zoom")
    /// Hairlines before the contrast, size and zoom readouts, as in Shottr.
    private let dividers = (0..<3).map { _ in SLSeparator(.vertical) }
    private let overflow = SLPopover()
    private var tool: Tool = .crop
    private var contrastShown = false
    private var barWidth: CGFloat = 0
    private weak var titleBar: SLTitleBar?
    /// Entries shown in the bar; the "…" item follows them.
    private(set) var inlineEntries: [ToolbarEntry] = []
    var inlineCount: Int { inlineEntries.count }
    /// 0: all readouts; 1: colour and contrast hidden; 2: the size under the zoom, as its caption;
    /// 3: the zoom alone.
    private(set) var readoutLevel = 0
    private(set) var metrics = Metrics.regular
    /// The room the zoom readout is given whatever it shows: as wide as its widest text, so
    /// neither the layout nor the window's minimum width changes with the zoom.
    private let zoomSlot: CGFloat
    /// The zoom readout's width: `zoomSlot`, or the compact readout's while it shows the size.
    private var zoomWidth: NSLayoutConstraint?
    /// The image size as the compact readout shows it ("320×180"), and the room that takes.
    private var compactSize = ""
    private var compactSlot: CGFloat = 0
    /// The compact readout's room for any size up to "9999×999": the window's minimum keeps it,
    /// so a capture small enough to open at the minimum shows its size there.
    private let reservedCompactSlot: CGFloat
    /// The open overflow menu, if any.
    private(set) weak var overflowMenu: SLMenuPanel?

    /// Space on each side of a readout divider.
    private static let infoSpacing: CGFloat = 10
    private static let swatchSpacing: CGFloat = 6
    /// `SLTitleBar`'s inset after its trailing group.
    nonisolated static let trailingInset: CGFloat = 16

    init() {
        // The scroll view zooms from 10% to 1600%, and the readout's digits all have one width.
        zoomSlot = Self.slot(caption: "Zoom")
        reservedCompactSlot = Self.slot(caption: "9999×999")
        compactSlot = zoomSlot
        // Held to its slot (below), so "100%" and "1600%" take the same room.
        zoomInfo.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actions.showsDividers = true
        // Hover backings fade rather than switch, as the pointer moves along the bar.
        actions.fadesHover = true
        tools.fadesHover = true
        actions.onChange = { [weak self] i in if let a = Action(rawValue: i) { self?.onAction?(a) } }
        tools.onChange = { [weak self] i in
            guard let self else { return }
            if i < inlineCount { perform(inlineEntries[i]) } else { showOverflow() }
            select(tool)
        }
        swatch.isEnabled = false
        contrastInfo.isHidden = true
        setInline(Self.maxInline)
    }

    /// Installs the bar into `window` and returns it (for layout below it).
    func install(in window: NSWindow) -> SLTitleBar {
        let info = NSStackView(views: [swatch, colorInfo, dividers[0], contrastInfo, dividers[1], sizeInfo, dividers[2], zoomInfo])
        info.spacing = Self.infoSpacing
        info.setCustomSpacing(Self.swatchSpacing, after: swatch)
        info.detachesHiddenViews = true
        for d in dividers { d.heightAnchor.constraint(equalToConstant: 26).isActive = true }
        zoomWidth = zoomInfo.widthAnchor.constraint(equalToConstant: zoomSlot)
        zoomWidth?.isActive = true
        applyReadoutLevel()
        let bar = SLTitleBar.install(in: window, leading: [actions, dragHandle, tools], center: [], trailing: [info])
        titleBar = bar
        applyMetrics()
        return bar
    }

    private func perform(_ entry: ToolbarEntry) {
        switch entry {
        case .tool(let t): onTool?(t)
        case .addCapture: onAddCapture?()
        case .pasteImage: onPasteImage?()
        }
    }

    func select(_ tool: Tool) {
        self.tool = tool
        // A tool living in the overflow lights up the "…" button, which then shows that tool.
        let i = inlineEntries.firstIndex(of: .tool(tool)) ?? inlineCount
        tools.selectedIndex = i
        guard showsMore else { return }
        let more: SLSegmentedBar.Item = i == inlineCount
            ? .init(icon: tool.icon, toolTip: "More Tools (\(tool.title))", showsChevron: true)
            : .init(icon: .more, toolTip: "More Tools")
        if tools.items.last != more { tools.items[tools.items.count - 1] = more }
    }

    // MARK: Fitting

    /// Re-fits the bar to a window `width` points wide; called on every resize.
    func fit(width: CGFloat) {
        barWidth = width
        refit()
    }

    /// The narrowest bar that still shows the core tools, the "…" button and the compact size
    /// and zoom readout for a size up to "9999×999": the editor window's minimum width. It never
    /// changes: the readout has a fixed slot.
    var minimumWidth: CGFloat {
        Self.requiredWidth(inline: Self.minInline, metrics: .compact, readout: reservedCompactSlot).rounded(.up)
    }

    /// The narrowest bar that shows this image's size (compactly) beside the zoom: where the
    /// editor opens, at least, when the minimum is too narrow for a long size like "700×2600".
    var compactWidth: CGFloat {
        Self.requiredWidth(inline: Self.minInline, metrics: .compact, readout: compactSlot).rounded(.up)
    }

    /// A readout's width when it shows the widest zoom over `caption`.
    private static func slot(caption: String) -> CGFloat {
        SLInfoItem(value: "1600%", caption: caption).intrinsicContentSize.width
    }

    private func refit() {
        guard barWidth > 0 else { return }
        let f = Self.fit(width: barWidth, readoutWidths: readoutWidths(), maxInline: Self.maxInline, minInline: Self.minInline, total: Self.entries.count)
        if f.inline != inlineCount { setInline(f.inline) }
        if f.metrics != metrics {
            metrics = f.metrics
            applyMetrics()
        }
        readoutLevel = f.readoutLevel
        applyReadoutLevel()
    }

    private func setInline(_ n: Int) {
        overflow.close()
        inlineEntries = Self.inlineEntries(n)
        // Every entry in the bar: nothing left for a "…".
        tools.items = inlineEntries.map(\.item) + (showsMore ? [.init(icon: .more, toolTip: "More Tools")] : [])
        select(tool)
    }

    /// Whether the bar ends with the "…" button: some entry is out of the bar.
    var showsMore: Bool { inlineCount < Self.entries.count }

    private func applyMetrics() {
        actions.itemWidth = metrics.pitch
        tools.itemWidth = metrics.pitch
        titleBar?.leadingStack.setCustomSpacing(metrics.afterActions, after: actions)
        titleBar?.leadingStack.setCustomSpacing(metrics.afterHandle, after: dragHandle)
    }

    /// The readouts' widths at each level (all; size and zoom; zoom over a compact size; zoom), widest first.
    private func readoutWidths() -> [CGFloat] {
        let divider = 2 * Self.infoSpacing + 1   // a divider and the space on each side
        var color = swatch.intrinsicContentSize.width + Self.swatchSpacing + colorInfo.intrinsicContentSize.width
        if contrastShown { color += divider + contrastInfo.intrinsicContentSize.width }
        let size = sizeInfo.intrinsicContentSize.width
        return [color + divider + size + divider + zoomSlot, size + divider + zoomSlot, compactSlot, zoomSlot]
    }

    private func applyReadoutLevel() {
        swatch.isHidden = readoutLevel >= 1
        colorInfo.isHidden = readoutLevel >= 1
        contrastInfo.isHidden = readoutLevel >= 1 || !contrastShown
        sizeInfo.isHidden = readoutLevel >= 2
        // Compact: the size takes the zoom's caption line.
        zoomInfo.caption = readoutLevel == 2 ? compactSize : "Zoom"
        zoomWidth?.constant = readoutLevel == 2 ? compactSlot : zoomSlot
        // A divider only separates two visible readouts.
        var anyBefore = !colorInfo.isHidden
        for (d, item) in zip(dividers, [contrastInfo, sizeInfo, zoomInfo]) {
            d.isHidden = item.isHidden || !anyBefore
            anyBefore = anyBefore || !item.isHidden
        }
    }

    /// The bar width a layout needs: the fixed parts, `inline` tools, the "…" unless all `total`
    /// entries are inline, and `readout`.
    nonisolated static func requiredWidth(inline: Int, metrics: Metrics, readout: CGFloat, total: Int = entries.count) -> CGFloat {
        metrics.fixedWidth + CGFloat(inline + (inline < total ? 1 : 0)) * metrics.pitch + readout
    }

    /// How a bar `width` wide degrades: every one of the `total` entries shows (and no "…") when
    /// it fits; otherwise entries leave the bar one by one from the end, into the overflow, down
    /// to `maxInline`, every readout kept; then the colour readout goes, then tools move into the
    /// overflow one by one down to `minInline + 1`, then the bar tightens its pitch and spacing,
    /// then Ruler goes (down to `minInline`), and only then does the size readout fold under the
    /// zoom, and last go. The zoom readout and the `minInline` core tools always show, with the
    /// "…" whenever an entry is out of the bar (the window's minimum width keeps room for them).
    /// `readoutWidths` are per level, as from `readoutWidths()`.
    nonisolated static func fit(width: CGFloat, readoutWidths: [CGFloat], maxInline: Int, minInline: Int,
                                total: Int = entries.count) -> Fit {
        let regular = stride(from: max(total, maxInline), through: maxInline, by: -1).map { Fit(inline: $0, readoutLevel: 0, metrics: .regular) }
            + stride(from: maxInline, through: minInline + 1, by: -1).map { Fit(inline: $0, readoutLevel: 1, metrics: .regular) }
        let compact = [Fit(inline: minInline + 1, readoutLevel: 1, metrics: .compact), Fit(inline: minInline, readoutLevel: 1, metrics: .compact),
                       Fit(inline: minInline, readoutLevel: 2, metrics: .compact)]
        let narrowest = Fit(inline: minInline, readoutLevel: 3, metrics: .compact)
        return (regular + compact).first {
            requiredWidth(inline: $0.inline, metrics: $0.metrics, readout: readoutWidths[$0.readoutLevel], total: total) <= width
        } ?? narrowest
    }

    // MARK: Overflow

    private func showOverflow() {
        if overflow.isShown { overflow.close(); return }
        let rows: [SLMenuPanel.Row] = Self.entries.filter { !inlineEntries.contains($0) }.map { entry in
            .item(title: entry.title, icon: entry.icon, shortcut: entry.shortcut, checked: entry == .tool(tool) ? true : nil) { [weak self] in
                self?.perform(entry)
            }
        }
        let menu = SLMenuPanel(rows: rows)
        menu.onActivate = { [weak self] in self?.overflow.close() }
        overflow.show(content: menu, relativeTo: tools, rect: tools.rect(forItem: inlineCount), edge: .below)
        overflowMenu = menu
    }

    /// The overflow's entries, for tests and the UX report.
    var overflowCount: Int { Self.entries.count - inlineCount }

    // MARK: Readouts

    /// Shows `label` (e.g. "4.6:1") under the measure's name, or hides the readout.
    func setContrast(_ label: String?, mode: ContrastMode) {
        if let label {
            contrastInfo.value = label
            contrastInfo.caption = mode == .wcag ? "WCAG contrast" : "APCA contrast"
        }
        if contrastShown != (label != nil) {
            contrastShown = label != nil
            refit()
        }
        applyReadoutLevel()
    }

    /// Updates the readouts. A nil colour (cursor off the image) keeps the last one shown.
    func setInfo(color: RGBAColor?, hex: String?, size: CGSize, zoom: CGFloat) {
        if let color, let hex {
            swatch.color = NSColor(cgColor: color.cgColor) ?? .black
            colorInfo.value = hex
        }
        compactSize = "\(Int(size.width))×\(Int(size.height))"
        let sizeText = compactSize + "px"
        // Only the size changes the layout (the zoom has a fixed slot); re-fit when it does, not on every hover.
        let refits = sizeText != sizeInfo.value
        sizeInfo.value = sizeText
        if refits { compactSlot = Self.slot(caption: compactSize) }
        zoomInfo.value = "\(Int((zoom * 100).rounded()))%"
        if refits { refit() }
    }

    #if SNAPLINE_SELFTEST
    /// The readouts showing, for the UX report.
    var readoutSummary: String {
        ["colour+size+zoom", "size+zoom", "zoom/\(compactSize)", "zoom"][readoutLevel]
    }
    #endif
}

extension ToolbarEntry {
    var item: SLSegmentedBar.Item {
        switch self {
        case .tool(let t): .init(icon: icon, toolTip: t.toolTip)
        case .addCapture, .pasteImage: .init(icon: icon, toolTip: title)
        }
    }

    var icon: SLIcon {
        switch self {
        case .tool(let t): t.icon
        case .addCapture: .addCapture
        case .pasteImage: .pasteImage
        }
    }

    var title: String {
        switch self {
        case .tool(let t): t.title
        case .addCapture: "Add Capture"
        case .pasteImage: "Paste Image"
        }
    }

    /// The key shown beside the entry in the overflow menu.
    var shortcut: String? {
        switch self {
        case .tool(let t): t.key.map(String.init) ?? "1 or 2"
        case .addCapture: nil
        case .pasteImage: "⌘V"
        }
    }
}

extension Tool {
    var icon: SLIcon {
        switch self {
        case .crop: .select
        case .arrow: .arrow
        case .text: .text
        case .ruler: .ruler
        case .rectangle: .rectangle
        case .backdrop: .backdrop
        case .effects: .effects
        case .freehand: .freehand
        case .magnifier: .magnifier
        case .blur: .blur
        case .highlighter: .highlighter
        case .spotlight: .spotlight
        case .counter: .counter
        case .oval: .oval
        case .line: .line
        }
    }
}

/// The top bar's drag-out grip: a page between two dotted grips, as in Shottr.
@MainActor
final class DragHandleView: SLControl {
    var onDragStart: ((NSEvent) -> Void)?
    nonisolated static let size = NSSize(width: 34, height: SLTheme.toolbarChipSide)

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        toolTip = "Drag the image into another app"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Where the press went down (window coordinates); nil once its drag has begun.
    private var pressPoint: NSPoint?

    override var intrinsicContentSize: NSSize { Self.size }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        pressPoint = isPressed ? event.locationInWindow : nil
    }

    /// Past a few points the press becomes a drag of the image (once per press); the session
    /// takes the mouse from there, so the pressed look goes now.
    override func mouseDragged(with event: NSEvent) {
        guard let start = pressPoint,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > ThumbnailView.dragThreshold else { return }
        pressPoint = nil
        cancelPress()
        onDragStart?(event)
    }

    override func mouseUp(with event: NSEvent) {
        pressPoint = nil
        super.mouseUp(with: event)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func draw(_ dirtyRect: NSRect) {
        if let fill = stateFill() {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let page: CGFloat = 18
        SLIcon.document.draw(in: CGRect(x: bounds.midX - page / 2, y: bounds.midY - page / 2, width: page, height: page),
                             color: SLTheme.label, context: ctx)
        SLTheme.label.withAlphaComponent(0.55).setFill()
        for x in [3.5, 6.5, bounds.width - 6.5, bounds.width - 3.5] as [CGFloat] {
            for dy in [-4, 0, 4] as [CGFloat] {
                NSBezierPath(ovalIn: CGRect(x: x - 0.9, y: bounds.midY + dy - 0.9, width: 1.8, height: 1.8)).fill()
            }
        }
    }
}
