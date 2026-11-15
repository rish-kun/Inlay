import AppKit
import Annotations
import Imaging
import SnaplineUI

/// The editor's compact top bar, laid out like Shottr's: Copy | Save | Pin · drag-out handle ·
/// the main tools and a "…" button holding the rest … colour under the cursor, image size and
/// zoom as two-line readouts. As the window narrows the readouts give way first, then more
/// tools move into the overflow (see `fit`). Built from SnaplineUI controls in an `SLTitleBar`.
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
        .tool(.freehand), .tool(.line), .tool(.blur), .tool(.backdrop), .tool(.counter),
        .tool(.oval), .tool(.magnifier), .addCapture, .pasteImage,
    ]
    /// How many entries the bar shows when there is room (as many as Shottr's bar, plus Blur);
    /// the rest always live in the overflow.
    nonisolated static let maxInline = 10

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
    /// Entries shown in the bar; the "…" item follows them.
    private(set) var inlineCount = 0
    /// 0: all readouts; each step hides one more (zoom, then size, then colour and contrast).
    private(set) var readoutLevel = 0

    private static let spacingAfterActions: CGFloat = 10
    private static let spacingAfterHandle: CGFloat = 12
    /// Space on each side of a readout divider.
    private static let infoSpacing: CGFloat = 10
    private static let swatchSpacing: CGFloat = 6
    private static let trailingInset: CGFloat = 16
    /// The least room left between the tools and the readouts.
    private static let minGap: CGFloat = 14

    init() {
        actions.showsDividers = true
        actions.onChange = { [weak self] i in if let a = Action(rawValue: i) { self?.onAction?(a) } }
        tools.onChange = { [weak self] i in
            guard let self else { return }
            if i < inlineCount { perform(Self.entries[i]) } else { showOverflow() }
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
        applyReadoutLevel()
        let bar = SLTitleBar.install(in: window, leading: [actions, dragHandle, tools], center: [], trailing: [info])
        bar.leadingStack.setCustomSpacing(Self.spacingAfterActions, after: actions)
        bar.leadingStack.setCustomSpacing(Self.spacingAfterHandle, after: dragHandle)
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
        let i = Self.entries.firstIndex(of: .tool(tool)) ?? 0
        // A tool living in the overflow lights up the "…" button.
        tools.selectedIndex = min(i, inlineCount)
    }

    // MARK: Fitting

    /// Re-fits the bar to a window `width` points wide; called on every resize.
    func fit(width: CGFloat) {
        barWidth = width
        refit()
    }

    private func refit() {
        guard barWidth > 0 else { return }
        let fixed = SLTitleBar.trafficLightsInset + actions.intrinsicContentSize.width + Self.spacingAfterActions
            + DragHandleView.size.width + Self.spacingAfterHandle + Self.trailingInset + Self.minGap
        let f = Self.fit(available: barWidth - fixed, itemWidth: SLTheme.toolbarItemWidth,
                         readoutWidths: readoutWidths(), maxInline: Self.maxInline)
        if f.inline != inlineCount { setInline(f.inline) }
        readoutLevel = f.readoutLevel
        applyReadoutLevel()
    }

    private func setInline(_ n: Int) {
        overflow.close()
        inlineCount = n
        tools.items = Self.entries.prefix(n).map(\.item) + [.init(icon: .more, toolTip: "More Tools")]
        select(tool)
    }

    /// The readouts' widths at each level, widest first, ending with 0 (all hidden).
    private func readoutWidths() -> [CGFloat] {
        let divided = 2 * Self.infoSpacing + 1   // a readout after a divider
        var color = swatch.intrinsicContentSize.width + Self.swatchSpacing + colorInfo.intrinsicContentSize.width
        if contrastShown { color += divided + contrastInfo.intrinsicContentSize.width }
        let size = divided + sizeInfo.intrinsicContentSize.width
        let zoom = divided + zoomInfo.intrinsicContentSize.width
        return [color + size + zoom, color + size, color, 0]
    }

    private func applyReadoutLevel() {
        zoomInfo.isHidden = readoutLevel >= 1
        sizeInfo.isHidden = readoutLevel >= 2
        swatch.isHidden = readoutLevel >= 3
        colorInfo.isHidden = readoutLevel >= 3
        contrastInfo.isHidden = readoutLevel >= 3 || !contrastShown
        for (d, item) in zip(dividers, [contrastInfo, sizeInfo, zoomInfo]) { d.isHidden = item.isHidden }
    }

    /// How a bar with `available` points for its tools and readouts degrades: every inline tool
    /// stays while some readouts fit (they drop one level at a time); with no readouts left, tools
    /// move into the overflow. The "…" item always shows.
    nonisolated static func fit(available: CGFloat, itemWidth: CGFloat, readoutWidths: [CGFloat], maxInline: Int)
        -> (inline: Int, readoutLevel: Int) {
        let full = CGFloat(maxInline + 1) * itemWidth
        if let level = readoutWidths.firstIndex(where: { full + $0 <= available }) { return (maxInline, level) }
        let n = Int((available / itemWidth).rounded(.down)) - 1
        return (min(maxInline, max(0, n)), max(0, readoutWidths.count - 1))
    }

    // MARK: Overflow

    private func showOverflow() {
        if overflow.isShown { overflow.close(); return }
        let rows: [SLMenuPanel.Row] = Self.entries.dropFirst(inlineCount).map { entry in
            .item(title: entry.title, shortcut: entry.shortcut, checked: entry == .tool(tool) ? true : nil) { [weak self] in
                self?.perform(entry)
            }
        }
        let menu = SLMenuPanel(rows: rows)
        menu.onActivate = { [weak self] in self?.overflow.close() }
        overflow.show(content: menu, relativeTo: tools, rect: tools.rect(forItem: inlineCount), edge: .below)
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
        let sizeText = "\(Int(size.width))×\(Int(size.height))px", zoomText = "\(Int((zoom * 100).rounded()))%"
        // Only these change width enough to matter; re-fit when they do, not on every hover.
        let refits = sizeText != sizeInfo.value || zoomText.count != zoomInfo.value.count
        sizeInfo.value = sizeText
        zoomInfo.value = zoomText
        if refits { refit() }
    }
}

extension ToolbarEntry {
    var item: SLSegmentedBar.Item {
        switch self {
        case .tool(let t): .init(icon: t.icon, toolTip: t.toolTip)
        case .addCapture: .init(icon: .addCapture, toolTip: title, momentary: true)
        case .pasteImage: .init(icon: .pasteImage, toolTip: title, momentary: true)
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
    static let size = NSSize(width: 34, height: 28)

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        toolTip = "Drag the image into another app"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { Self.size }
    override func mouseDragged(with event: NSEvent) { onDragStart?(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func draw(_ dirtyRect: NSRect) {
        if let fill = stateFill() {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6.5, yRadius: 6.5).fill()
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
