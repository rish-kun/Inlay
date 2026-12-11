import AppKit
import Annotations
import SnaplineUI

/// The current tool's options in the floating options panel: colour, size, and per-tool
/// line/fill options (SnaplineUI controls), in rows that wrap in a narrow window. Compact, as
/// Shottr's are: 22 pt rows in a 28 pt panel, small titles, a short slider for Blur.
@MainActor
final class OptionsBar: NSView, OptionsPanelContent {
    var onStyleChange: ((AnnotationStyle) -> Void)?

    /// The options' size changed outside `fit` (Blur's "…" now names a pixelate mode).
    var onResize: (() -> Void)?

    private(set) var style = AnnotationStyle.default
    let colorSwatch = SLSwatch(color: .red, side: 20)
    let sizeSlider = SLStepSlider(steps: 8)
    let lineStyle = SLSegmentedBar(items: [.init(icon: .lineSolid, toolTip: "Solid"), .init(icon: .lineDashed, toolTip: "Dashed")], mode: .selectOne)
    let arrowKind = SLSegmentedBar(items: [.init(icon: .arrow, toolTip: "Straight arrow"), .init(icon: .arrowCurved, toolTip: "Curved arrow"),
                                           .init(icon: .arrowDouble, toolTip: "Double arrow"), .init(icon: .arrowHand, toolTip: "Hand-drawn arrow")],
                                   mode: .selectOne)
    let fill = SLSegmentedBar(items: [.init(icon: .fillNone, toolTip: "Transparent"), .init(icon: .fillHandDrawn, toolTip: "Hand-drawn"),
                                      .init(icon: .fillTranslucent, toolTip: "Translucent"), .init(icon: .fillOpaque, toolTip: "Opaque")],
                              mode: .selectOne)
    let textStyle = SLSegmentedBar(items: [.init(icon: .textPlain, toolTip: "Plain text"), .init(icon: .textBackground, toolTip: "Text on a background"),
                                           .init(icon: .textOutline, toolTip: "Outlined text")], mode: .selectOne)
    let spotlightShape = SLSegmentedBar(items: [.init(icon: .shapeRect, toolTip: "Rectangle"), .init(icon: .shapeOval, toolTip: "Oval")],
                                        mode: .selectOne)
    /// Shottr's four modes (`concealModes`), labelled when the panel has room, then a "…" segment
    /// for the two pixelate modes (`moreConcealModes`): a menu under it picks one, which the segment
    /// then names. Pixelate is ours, not Shottr's, so it stays one click away instead of widening
    /// the panel by two segments; a visible "…" is found and works from VoiceOver, where an
    /// ⌥-click toggle would be neither.
    let concealMode = SLSegmentedBar(items: OptionsBar.concealItems(.blur), mode: .selectOne)
    static let concealModes: [ConcealMode] = [.blur, .blurText, .erase, .eraseText]
    static let moreConcealModes: [ConcealMode] = [.pixelate, .pixelateText]
    let rulerUnits = SLSegmentedBar(items: [.init(icon: .unitsPx, toolTip: "Pixels (P) · 1, 2: direction · arrows: move · click: imprint"),
                                            .init(icon: .unitsPt, toolTip: "Points (P) · 1, 2: direction · arrows: move · click: imprint")],
                                    mode: .selectOne)
    /// The magnifier's kind, named when the panel has room: a callout beside its detail, a lift
    /// raising it in place, or Shottr's in-place loupe.
    let magnifierMode = SLSegmentedBar(items: [.init(icon: .connectorLines, toolTip: "Callout: drag over a detail to show it enlarged beside it", title: "Callout"),
                                               .init(icon: .lensRounded, toolTip: "Lift: drag over a card to raise it off the page", title: "Lift"),
                                               .init(icon: .magnifier, toolTip: "Loupe: drag out from a point to magnify it in place", title: "Loupe")],
                                       mode: .selectOne)
    let lensShape = SLSegmentedBar(items: [.init(icon: .lensCircle, toolTip: "Round lens"), .init(icon: .lensRounded, toolTip: "Rounded rectangle lens")],
                                   mode: .selectOne)
    let lensConnector = SLSegmentedBar(items: [.init(icon: .connectorNone, toolTip: "No connector"), .init(icon: .connectorLines, toolTip: "Connector lines"),
                                               .init(icon: .connectorCone, toolTip: "Connector cone")], mode: .selectOne)
    let lensFinish = SLSegmentedBar(items: [.init(icon: .finishRing, toolTip: "Ring in the colour"), .init(icon: .finishGlass, toolTip: "Glass loupe")],
                                    mode: .selectOne)
    /// Blur's Redact: finds emails, keys, card numbers and the like and hides them all (Image ▸
    /// Redact Sensitive Info). A word, not an icon alone: it acts on the whole image at once.
    let redact = SLSegmentedBar(items: [.init(icon: .redact, toolTip: "Redact sensitive info (⇧⌘B)", title: "Redact")], mode: .momentary)
    var onRedact: (() -> Void)?
    /// The ruler's units changed (true: points).
    var onRulerUnits: ((Bool) -> Void)?
    /// The swatch palette for the current tool (the highlighter has its own).
    private(set) var palette = RGBAColor.palette
    private let popover = SLPopover()
    /// The "…" segment's pixelate menu.
    let concealMenu = SLPopover()
    /// The controls in their order on the rows. Blur's strength slider comes before its modes, as in Shottr.
    private var controls: [NSView] {
        [colorSwatch, sizeSlider, concealMode, magnifierMode, lensShape, lensConnector, lensFinish, arrowKind, lineStyle, fill, textStyle,
         spotlightShape, rulerUnits, redact]
    }
    /// Each shown control's frame, from the last `fit`.
    private var frames: [(NSView, CGRect)] = []
    /// The tool whose options show.
    private(set) var tool = Tool.arrow
    /// How many rows the last `fit` took.
    private(set) var rows = 1
    static let spacing: CGFloat = 8
    static let rowHeight: CGFloat = 22
    static let rowSpacing: CGFloat = 4
    nonisolated static let padding: CGFloat = 3
    /// Blur's strength slider (Shottr's is short), and the size slider's for the drawing tools.
    nonisolated static let blurSliderWidth: CGFloat = 56
    nonisolated static let sizeSliderWidth: CGFloat = 80
    var panelPadding: CGFloat { Self.padding }

    /// The mode segments for `mode`: the "…" names a pixelate mode while it's the one in use.
    static func concealItems(_ mode: ConcealMode) -> [SLSegmentedBar.Item] {
        let more: SLSegmentedBar.Item = switch mode {
        case .pixelate: .init(icon: .pixelate, toolTip: "Pixelate · more modes", showsChevron: true, title: "Pixelate")
        case .pixelateText: .init(icon: .pixelateText, toolTip: "Pixelate Text · more modes", showsChevron: true, title: "Pixelate Text")
        default: .init(icon: .more, toolTip: "More: Pixelate, Pixelate Text", title: "…")
        }
        return [.init(icon: .blur, toolTip: "Blur", title: "Blur"), .init(icon: .blurText, toolTip: "Blur Text", title: "Blur Text"),
                .init(icon: .erase, toolTip: "Erase", title: "Erase"), .init(icon: .eraseText, toolTip: "Erase Text", title: "Erase Text"), more]
    }

    /// `mode`'s segment.
    static func concealIndex(_ mode: ConcealMode) -> Int { concealModes.firstIndex(of: mode) ?? concealModes.count }

    override init(frame: NSRect) {
        super.init(frame: frame)
        colorSwatch.toolTip = "Colour"
        colorSwatch.onPress = { [weak self] in self?.togglePalette() }
        sizeSlider.toolTip = "Size"
        sizeSlider.onChange = { [weak self] step in
            guard let self else { return }
            var s = style; s.sizeStep = step; changed(s)
        }
        lineStyle.onChange = { [weak self] i in
            guard let self else { return }
            var s = style; s.line = i == 0 ? .solid : .dashed; changed(s)
        }
        fill.onChange = { [weak self] i in
            guard let self else { return }
            var s = style; s.fill = FillMode.allCases[i]; changed(s)
        }
        arrowKind.onChange = { [weak self] i in
            guard let self else { return }
            var s = style; s.arrow = ArrowKind.allCases[i]; changed(s)
        }
        concealMode.onChange = { [weak self] i in
            guard let self else { return }
            guard i < Self.concealModes.count else { showConcealMenu(); return }
            setConceal(Self.concealModes[i])
        }
        concealMode.titleFont = .systemFont(ofSize: 11)
        concealMode.titlePadding = 6
        redact.titleFont = .systemFont(ofSize: 11)
        redact.titlePadding = 6
        redact.showsTitles = true
        redact.barHeight = Self.rowHeight
        redact.onChange = { [weak self] _ in self?.onRedact?() }
        for bar in [lineStyle, arrowKind, fill, textStyle, spotlightShape, concealMode, rulerUnits, magnifierMode, lensShape, lensConnector, lensFinish] {
            bar.barHeight = Self.rowHeight
        }
        magnifierMode.titleFont = .systemFont(ofSize: 11)
        magnifierMode.titlePadding = 8
        magnifierMode.onChange = { [weak self] i in self?.changeMagnifier { $0.mode = MagnifierOptions.Mode.allCases[i] } }
        lensShape.onChange = { [weak self] i in self?.changeMagnifier { $0.lens = MagnifierCallout.Lens.allCases[i] } }
        lensConnector.onChange = { [weak self] i in self?.changeMagnifier { $0.connector = MagnifierCallout.Connector.allCases[i] } }
        lensFinish.onChange = { [weak self] i in self?.changeMagnifier { $0.glass = i == 1 } }
        spotlightShape.items = [.init(icon: .shapeRect, toolTip: "Rectangle · 1–9: darkness"), .init(icon: .shapeOval, toolTip: "Oval · 1–9: darkness")]
        rulerUnits.onChange = { [weak self] i in self?.onRulerUnits?(i == 1) }
        spotlightShape.onChange = { [weak self] i in
            guard let self else { return }
            var s = style; s.spotlightOval = i == 1; changed(s)
        }
        textStyle.onChange = { [weak self] i in
            guard let self else { return }
            var s = style; s.text = TextStyle.allCases[i]; changed(s)
        }

        controls.forEach(addSubview)
        configure(tool: .arrow, style: style)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(tool: Tool, style: AnnotationStyle) {
        self.tool = tool
        self.style = style
        colorSwatch.color = NSColor(cgColor: style.color.cgColor) ?? .red
        sizeSlider.step = style.sizeStep
        lineStyle.selectedIndex = style.line == .solid ? 0 : 1
        fill.selectedIndex = FillMode.allCases.firstIndex(of: style.fill) ?? 0
        arrowKind.selectedIndex = ArrowKind.allCases.firstIndex(of: style.arrow) ?? 0
        textStyle.selectedIndex = TextStyle.allCases.firstIndex(of: style.text) ?? 0
        lineStyle.isHidden = !tool.showsLineStyle
        fill.isHidden = !tool.showsFill
        arrowKind.isHidden = tool != .arrow
        textStyle.isHidden = tool != .text
        concealMode.isHidden = tool != .blur
        redact.isHidden = tool != .blur
        showConceal(style.conceal)
        sizeSlider.preferredWidth = tool == .blur ? Self.blurSliderWidth : Self.sizeSliderWidth
        sizeSlider.showsTicks = tool != .blur
        sizeSlider.toolTip = tool == .blur ? "Strength" : tool == .magnifier ? "Zoom" : "Size"
        showMagnifier(style.magnifier, tool: tool)
        spotlightShape.isHidden = tool != .spotlight
        rulerUnits.isHidden = tool != .ruler
        spotlightShape.selectedIndex = style.spotlightOval ? 1 : 0
        palette = tool == .highlighter ? RGBAColor.highlighterPalette : RGBAColor.palette
        // A lift has no ring or connector, so nothing to colour.
        colorSwatch.isHidden = !tool.showsColor || (tool == .magnifier && style.magnifier.mode == .lift)
        sizeSlider.isHidden = !tool.showsSize
    }

    /// Lays the shown controls out left to right, wrapping onto evened-out rows within `maxWidth`.
    /// Blur's modes and the magnifier's kinds read as words when they fit on one row with the
    /// rest, else as icons.
    func fit(maxWidth: CGFloat) -> CGSize {
        for bar in [concealMode, magnifierMode] where !bar.isHidden {
            bar.showsTitles = true
            if Self.rowWidth(shown.map(width(of:))) > maxWidth { bar.showsTitles = false }
        }
        let views = shown, widths = views.map(width(of:))
        let rowOf = RowFlow.balanced(widths, spacing: Self.spacing, available: maxWidth)
        rows = (rowOf.last ?? 0) + 1
        let height = CGFloat(rows) * Self.rowHeight + CGFloat(rows - 1) * Self.rowSpacing
        var x: CGFloat = 0, row = 0, used: CGFloat = 0
        frames = []
        for (i, v) in views.enumerated() {
            if rowOf[i] != row { row = rowOf[i]; x = 0 }
            // Rows run top to bottom; the view isn't flipped.
            let midY = height - CGFloat(row) * (Self.rowHeight + Self.rowSpacing) - Self.rowHeight / 2
            let h = min(v.intrinsicContentSize.height, Self.rowHeight)
            frames.append((v, CGRect(x: x, y: (midY - h / 2).rounded(), width: widths[i], height: h)))
            x += widths[i] + Self.spacing
            used = max(used, x - Self.spacing)
        }
        needsLayout = true
        return CGSize(width: used, height: height)
    }

    private var shown: [NSView] { controls.filter { !$0.isHidden } }
    private func width(of v: NSView) -> CGFloat { ceil(v.intrinsicContentSize.width) }
    private static func rowWidth(_ widths: [CGFloat]) -> CGFloat { widths.reduce(0, +) + spacing * CGFloat(max(widths.count - 1, 0)) }

    override func layout() {
        super.layout()
        for (v, f) in frames { v.frame = f }
    }

    /// Whether a shown control reaches past the options' bounds (the UX report and tests).
    var clipsControls: Bool { shown.contains { !bounds.insetBy(dx: -0.5, dy: -0.5).contains($0.frame) } }

    private func changed(_ s: AnnotationStyle) {
        style = s
        colorSwatch.color = NSColor(cgColor: s.color.cgColor) ?? .red
        onStyleChange?(s)
    }

    /// The magnifier's options: its kind always, a callout's lens only for callouts.
    private func showMagnifier(_ o: MagnifierOptions, tool: Tool) {
        let isMagnifier = tool == .magnifier, callout = isMagnifier && o.mode == .callout
        magnifierMode.isHidden = !isMagnifier
        magnifierMode.selectedIndex = MagnifierOptions.Mode.allCases.firstIndex(of: o.mode) ?? 0
        for bar in [lensShape, lensConnector, lensFinish] { bar.isHidden = !callout }
        lensShape.selectedIndex = MagnifierCallout.Lens.allCases.firstIndex(of: o.lens) ?? 0
        lensConnector.selectedIndex = MagnifierCallout.Connector.allCases.firstIndex(of: o.connector) ?? 0
        lensFinish.selectedIndex = o.glass ? 1 : 0
    }

    /// A magnifier option changed; a new kind shows or hides the lens's options, so the panel refits.
    private func changeMagnifier(_ change: (inout MagnifierOptions) -> Void) {
        var s = style
        change(&s.magnifier)
        let resized = s.magnifier.mode != style.magnifier.mode
        changed(s)
        if resized {
            configure(tool: tool, style: s)
            onResize?()
        }
    }

    /// The mode segments for `mode`, its segment selected.
    private func showConceal(_ mode: ConcealMode) {
        let items = Self.concealItems(mode)
        if concealMode.items != items { concealMode.items = items }
        concealMode.selectedIndex = Self.concealIndex(mode)
    }

    private func setConceal(_ mode: ConcealMode) {
        let resized = concealMode.items != Self.concealItems(mode)
        showConceal(mode)
        var s = style; s.conceal = mode; changed(s)
        if resized { onResize?() }
    }

    /// The "…" segment's menu: the pixelate modes. The selection stays on the mode in use until one is picked.
    private func showConcealMenu() {
        showConceal(style.conceal)
        if concealMenu.isShown { concealMenu.close(); return }
        let rows: [SLMenuPanel.Row] = Self.moreConcealModes.map { mode in
            .item(title: mode == .pixelate ? "Pixelate" : "Pixelate Text", icon: mode == .pixelate ? .pixelate : .pixelateText, shortcut: nil,
                  checked: mode == style.conceal ? true : nil) { [weak self] in self?.setConceal(mode) }
        }
        let menu = SLMenuPanel(rows: rows)
        menu.onActivate = { [weak self] in self?.concealMenu.close() }
        concealMenu.show(content: menu, relativeTo: concealMode, rect: concealMode.rect(forItem: Self.concealModes.count), edge: .below)
    }

    /// What VoiceOver calls the palettes' colours, in order.
    static let paletteNames = ["Red", "Teal", "Blue", "Navy", "Cream", "Purple", "Yellow", "Pink"]
    static let highlighterNames = ["Yellow", "Lemon", "Lime", "Mint", "Aqua", "Sky", "Lavender", "Pink"]

    private func togglePalette() {
        if popover.isShown { popover.close(); return }
        let colors = palette.map { NSColor(cgColor: $0.cgColor) ?? .black }
        let view = SLPaletteView(colors: colors, selected: palette.firstIndex(of: style.color),
                                 names: palette == RGBAColor.highlighterPalette ? Self.highlighterNames : Self.paletteNames)
        view.onPick = { [weak self] i in
            guard let self else { return }
            var s = style; s.color = palette[i]; changed(s)
            popover.close()
        }
        popover.show(content: view, relativeTo: colorSwatch, edge: .below)
    }
}
