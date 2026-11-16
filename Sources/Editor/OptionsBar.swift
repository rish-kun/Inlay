import AppKit
import Annotations
import SnaplineUI

/// The current tool's options in the floating options panel: colour, size, and per-tool
/// line/fill options (SnaplineUI controls), in rows that wrap in a narrow window.
@MainActor
final class OptionsBar: NSView, OptionsPanelContent {
    var onStyleChange: ((AnnotationStyle) -> Void)?

    private(set) var style = AnnotationStyle.default
    let colorSwatch = SLSwatch(color: .red, side: 24)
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
    /// In `ConcealMode.allCases` order. Labelled, as Shottr's are, when the bar has room (`fitConcealTitles`).
    let concealMode = SLSegmentedBar(items: [.init(icon: .blur, toolTip: "Blur", title: "Blur"),
                                             .init(icon: .blurText, toolTip: "Blur Text", title: "Blur Text"),
                                             .init(icon: .pixelate, toolTip: "Pixelate", title: "Pixelate"),
                                             .init(icon: .pixelateText, toolTip: "Pixelate Text", title: "Pixelate Text"),
                                             .init(icon: .erase, toolTip: "Erase", title: "Erase"),
                                             .init(icon: .eraseText, toolTip: "Erase Text", title: "Erase Text")],
                                     mode: .selectOne)
    let rulerUnits = SLSegmentedBar(items: [.init(icon: .unitsPx, toolTip: "Pixels (P)"), .init(icon: .unitsPt, toolTip: "Points (P)")],
                                    mode: .selectOne)
    /// The ruler's units changed (true: points).
    var onRulerUnits: ((Bool) -> Void)?
    let hint = SLLabel("", style: .small)
    /// The swatch palette for the current tool (the highlighter has its own).
    private(set) var palette = RGBAColor.palette
    private let popover = SLPopover()
    /// The controls in their order on the rows. Blur's strength slider comes before its modes, as in Shottr.
    private var controls: [NSView] { [colorSwatch, sizeSlider, concealMode, arrowKind, lineStyle, fill, textStyle, spotlightShape, rulerUnits, hint] }
    /// Each shown control's frame, from the last `fit`.
    private var frames: [(NSView, CGRect)] = []
    /// The tool whose options show.
    private(set) var tool = Tool.arrow
    /// How many rows the last `fit` took.
    private(set) var rows = 1
    static let spacing: CGFloat = 12
    static let rowHeight = SLTheme.controlHeight
    static let rowSpacing: CGFloat = 6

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
            var s = style; s.conceal = ConcealMode.allCases[i]; changed(s)
        }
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
        concealMode.selectedIndex = ConcealMode.allCases.firstIndex(of: style.conceal) ?? 0
        sizeSlider.toolTip = tool == .blur ? "Strength" : tool == .magnifier ? "Zoom" : "Size"
        spotlightShape.isHidden = tool != .spotlight
        rulerUnits.isHidden = tool != .ruler
        spotlightShape.selectedIndex = style.spotlightOval ? 1 : 0
        palette = tool == .highlighter ? RGBAColor.highlighterPalette : RGBAColor.palette
        hint.text = tool == .spotlight ? "1–9: darkness" : tool == .ruler ? "1, 2: direction · arrows: move · click: imprint" : ""
        hint.isHidden = hint.text.isEmpty
        colorSwatch.isHidden = !tool.showsColor
        sizeSlider.isHidden = !tool.showsSize
    }

    /// Lays the shown controls out left to right, wrapping onto evened-out rows within `maxWidth`.
    /// Blur's modes read as words when they fit on one row with the rest, else as icons.
    func fit(maxWidth: CGFloat) -> CGSize {
        if !concealMode.isHidden {
            concealMode.showsTitles = true
            if Self.rowWidth(shown.map(width(of:))) > maxWidth { concealMode.showsTitles = false }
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
            let h = v.intrinsicContentSize.height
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

    private func togglePalette() {
        if popover.isShown { popover.close(); return }
        let colors = palette.map { NSColor(cgColor: $0.cgColor) ?? .black }
        let view = SLPaletteView(colors: colors, selected: palette.firstIndex(of: style.color))
        view.onPick = { [weak self] i in
            guard let self else { return }
            var s = style; s.color = palette[i]; changed(s)
            popover.close()
        }
        popover.show(content: view, relativeTo: colorSwatch, edge: .below)
    }
}
