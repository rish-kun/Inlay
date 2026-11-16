import AppKit
import Annotations
import SnaplineUI

/// The Backdrop tool's bottom panel (Shottr's backdrop view): fill presets, gradient type,
/// randomize, reverse and remove, then padding, shadow, inset and the two corner radii, and
/// the aspect. Slider drags preview live; a release commits.
///
/// The groups flow left to right and wrap onto further rows in a narrow window (the bar grows
/// a row at a time): the fill controls first, then, from a row of their own, the five labelled
/// sliders, each with its value, in columns (every row's sliders and values line up), and the
/// aspect. Only where that would take more than `maxRows` rows do the sliders collapse into a
/// dropdown that picks which one the single visible slider sets. Nothing is ever clipped.
@MainActor
final class BackdropBar: NSView {
    nonisolated static let rowHeight: CGFloat = 28
    nonisolated static let rowSpacing: CGFloat = 8
    nonisolated static let verticalInset: CGFloat = 14
    static let horizontalInset: CGFloat = 14
    /// Space between groups on a row: clearly more than any gap inside a group (a label's 6 pt and
    /// a value's 2 pt, each plus the 8 pt the slider's track stops inside its frame), so each
    /// slider reads as one unit with its label and value.
    static let groupSpacing: CGFloat = 24
    static let sliderWidth: CGFloat = 84
    /// The least a collapsed bar's one slider gives up its width to: see `fit`.
    static let minSliderWidth: CGFloat = 64
    /// Between a slider and its value's slot: the slider's track already stops 8 pt inside it.
    static let valueGap: CGFloat = 2
    /// Between a slider's label and the slider.
    static let labelGap: CGFloat = 6
    /// The most rows the bar takes with every slider showing; past that they collapse. Three: a
    /// window too narrow for the fill controls on one row collapses rather than growing a fourth.
    nonisolated static let maxRows = 3
    /// The bar's height for `rows` rows (92 pt for the two of a wide window).
    nonisolated static func height(rows: Int) -> CGFloat {
        CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * rowSpacing + 2 * verticalInset
    }

    /// `final` is false while a slider is being dragged (preview only).
    var onChange: ((Backdrop, _ final: Bool) -> Void)?
    /// The bar took a different number of rows: for a new width or a different slider picked.
    var onHeightChange: (() -> Void)?
    var onRemove: (() -> Void)?

    private(set) var backdrop = Backdrop.default
    let swatches: [BackdropSwatch] = Backdrop.presets.map { BackdropSwatch(fill: $0) }
    static let kinds = ["Vertical", "Diagonal", "Radial", "Mesh"]
    let kind = SLDropdown(options: BackdropBar.kinds)
    let randomize = SLIconButton(icon: .randomize, toolTip: "Random colours")
    let reverse = SLIconButton(icon: .reverse, toolTip: "Swap colours")
    let remove = SLButton(title: "Remove Backdrop")
    let padding = SLSlider(range: 0...200)
    let shadowSlider = SLSlider(range: 0...1)
    let inset = SLSlider(range: 0...60)
    let outer = SLSlider(range: 0...40)
    let inner = SLSlider(range: 0...40)
    let aspect = SLDropdown(options: Backdrop.Aspect.allCases.map(\.title))
    static let sliderTitles = ["Padding", "Shadow", "Inset", "Corners", "Image corners"]
    private var sliders: [SLSlider] { [padding, shadowSlider, inset, outer, inner] }
    private let sliderLabels = BackdropBar.sliderTitles.map { SLLabel($0, style: .small) }
    /// Each slider's value beside it, live while it's dragged, left-aligned in its slot so it sits
    /// right after the slider whatever its width.
    let valueLabels = BackdropBar.sliderTitles.map { _ in SLLabel("", style: .info) }
    /// Every value's room: the widest any slider can show ("100%"; the digits are monospaced, so
    /// each slider's widest is its top value). One width for all, so neither a drag nor picking a
    /// different slider in the collapsed bar re-flows it, and the values line up as a column.
    let valueWidth: CGFloat
    private let aspectLabel = SLLabel("Aspect", style: .small)
    /// In a narrow bar: which slider shows.
    let sliderPicker = SLDropdown(options: BackdropBar.sliderTitles)

    /// The sliders are collapsed into `sliderPicker` and one slider.
    private(set) var collapsed = false
    private(set) var rows = 2
    /// Each view's frame within the bar, from the last `fit`.
    private var frames: [(NSView, CGRect)] = []
    private var fittedWidth: CGFloat = 0
    /// The sliders' width in the layout being built: `sliderWidth`, or less for a collapsed bar's one slider.
    private var sliderSlot = BackdropBar.sliderWidth
    private var heightConstraint: NSLayoutConstraint?
    private let separator = SLSeparator()

    override init(frame: NSRect) {
        valueWidth = [padding, shadowSlider, inset, outer, inner].enumerated().map { i, s in
            SLLabel(Self.valueText(s.range.upperBound, slider: i), style: .info).intrinsicContentSize.width
        }.max() ?? 0
        super.init(frame: frame)
        for v in valueLabels {
            v.color = SLTheme.label
            v.alignment = .left
        }
        for (i, s) in swatches.enumerated() {
            s.onPress = { [weak self] in
                guard let self else { return }
                var b = backdrop
                b.fill = Backdrop.presets[i]
                commit(b)
            }
        }
        kind.onChange = { [weak self] i in self?.setKind(i) }
        randomize.onPress = { [weak self] in self?.randomizeColors() }
        reverse.onPress = { [weak self] in self?.reverseColors() }
        remove.onPress = { [weak self] in self?.onRemove?() }
        bind(padding, \.padding)
        bind(inset, \.inset)
        bind(outer, \.outerRadius)
        bind(inner, \.innerRadius)
        shadowSlider.onChange = { [weak self] v, final in
            guard let self else { return }
            var b = backdrop
            b.shadow = v
            final ? commit(b) : preview(b)
        }
        aspect.onChange = { [weak self] i in
            guard let self else { return }
            var b = backdrop
            b.aspect = Backdrop.Aspect.allCases[i]
            commit(b)
        }
        aspect.toolTip = "Aspect ratio"
        sliderPicker.onChange = { [weak self] _ in self?.refit() }
        for (s, title) in zip(sliders, Self.sliderTitles) { s.toolTip = title }

        let controls: [NSView] = swatches + [kind, randomize, reverse, remove]
            + sliders.indices.flatMap { [sliderLabels[$0], sliders[$0], valueLabels[$0]] as [NSView] } + [sliderPicker, aspectLabel, aspect]
        controls.forEach(addSubview)
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
        let height = heightAnchor.constraint(equalToConstant: Self.height(rows: rows))
        heightConstraint = height
        NSLayoutConstraint.activate([
            height,
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
        ])
        configure(backdrop)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        SLTheme.barBackground.setFill()
        bounds.fill()
    }

    // MARK: Layout

    /// A run of views laid out side by side, `gaps[i]` before view `i + 1`.
    @MainActor private struct Group {
        var views: [NSView]
        var gaps: [CGFloat]
        init(_ views: [NSView], gap: CGFloat) { self.views = views; gaps = Array(repeating: gap, count: max(views.count - 1, 0)) }
        init(_ views: [NSView], gaps: [CGFloat]) { self.views = views; self.gaps = gaps }
    }

    /// A view's room in the bar: sliders and values have fixed widths, the rest their own.
    private func width(of v: NSView) -> CGFloat {
        if v is SLSlider { return sliderSlot }
        if valueLabels.contains(where: { $0 === v }) { return valueWidth }
        return ceil(v.intrinsicContentSize.width)
    }

    private func groupWidth(_ g: Group) -> CGFloat { g.views.reduce(0) { $0 + width(of: $1) } + g.gaps.reduce(0, +) }

    /// How a slider's value reads: Shadow as a percentage, the rest in points.
    nonisolated static func valueText(_ v: Double, slider i: Int) -> String {
        i == 1 ? "\(Int((v * 100).rounded()))%" : "\(Int(v.rounded()))"
    }

    /// The fill controls, which flow from the first row.
    private var fillGroups: [Group] {
        [Group(swatches, gap: 6), Group([kind, randomize, reverse], gaps: [12, 6]), Group([remove], gap: 0)]
    }

    /// A collapsed bar's slider row: the picker, the picked slider and its value, then the aspect.
    private var collapsedGroups: [Group] {
        let picked = sliderPicker.selectedIndex
        return [Group([sliderPicker, sliders[picked], valueLabels[picked]], gaps: [8, Self.valueGap]), Group([aspect], gap: 0)]
    }

    private func aspectGroup(labelled: Bool) -> Group { labelled ? Group([aspectLabel, aspect], gap: Self.labelGap) : Group([aspect], gap: 0) }

    /// A view placed on a section's `row`, `x` from the inset.
    private typealias Item = (view: NSView, row: Int, x: CGFloat)

    /// `section` flowed onto evened-out rows.
    private func flowed(_ section: [Group], available: CGFloat) -> (items: [Item], rows: Int) {
        let rowOf = Self.balancedFlow(section.map(groupWidth), spacing: Self.groupSpacing, available: available)
        var items: [Item] = [], x: CGFloat = 0, row = 0
        for (group, r) in zip(section, rowOf) {
            if r != row { row = r; x = 0 }
            for (i, v) in group.views.enumerated() {
                items.append((v, r, x))
                x += width(of: v) + (i < group.gaps.count ? group.gaps[i] : Self.groupSpacing)
            }
        }
        return (items, (rowOf.last ?? 0) + 1)
    }

    /// The five sliders in columns (`grid`), each label right-aligned to its slider so every
    /// row's sliders and values line up, then the aspect: after the last row's sliders if it fits
    /// there, else on a row of its own.
    private func sliderGrid(labelsAspect: Bool, available: CGFloat) -> (items: [Item], rows: Int) {
        let labelWidths = sliderLabels.map { width(of: $0) }
        let cell = Self.labelGap + sliderSlot + Self.valueGap + valueWidth
        let columns = Self.grid(labelWidths: labelWidths, cell: cell, spacing: Self.groupSpacing, available: available)
        let n = columns.count
        var columnX: [CGFloat] = [], x: CGFloat = 0
        for w in columns { columnX.append(x); x += w + cell + Self.groupSpacing }
        var items: [Item] = []
        for i in sliders.indices {
            let row = i / n, c = i % n, sliderX = columnX[c] + columns[c] + Self.labelGap
            items.append((sliderLabels[i], row, sliderX - Self.labelGap - labelWidths[i]))
            items.append((sliders[i], row, sliderX))
            items.append((valueLabels[i], row, sliderX + sliderSlot + Self.valueGap))
        }
        var rows = (sliders.count - 1) / n + 1
        let last = (sliders.count - 1) % n
        let aspect = aspectGroup(labelled: labelsAspect)
        var aspectX = columnX[last] + columns[last] + cell + Self.groupSpacing
        if aspectX + groupWidth(aspect) > available { rows += 1; aspectX = 0 }
        for (i, v) in aspect.views.enumerated() {
            items.append((v, rows - 1, aspectX))
            aspectX += width(of: v) + (i < aspect.gaps.count ? aspect.gaps[i] : 0)
        }
        return (items, rows)
    }

    /// The sliders' columns: the fewest rows whose columns fit `available`, filled evenly (five in
    /// two rows go three and two), as the width of each column's labels (its widest). Each column
    /// is that plus `cell`, the slider and its value; `spacing` apart. One column if none fits.
    nonisolated static func grid(labelWidths: [CGFloat], cell: CGFloat, spacing: CGFloat, available: CGFloat) -> [CGFloat] {
        let n = labelWidths.count
        var columns: [CGFloat] = []
        for rows in 1...max(n, 1) {
            let c = (n + rows - 1) / rows
            columns = (0..<c).map { j in stride(from: j, to: n, by: c).map { labelWidths[$0] }.max() ?? 0 }
            let total = columns.reduce(0, +) + CGFloat(c) * cell + CGFloat(c - 1) * spacing
            if total <= available { break }
        }
        return columns
    }

    /// Greedy left-to-right flow: the row each of `widths` lands on, `spacing` apart, in
    /// `available` points (an item wider than that gets a row to itself).
    nonisolated static func flow(_ widths: [CGFloat], spacing: CGFloat, available: CGFloat) -> [Int] {
        var rows: [Int] = [], row = 0, x: CGFloat = 0
        for w in widths {
            if x > 0, x + spacing + w > available { row += 1; x = 0 }
            x += (x > 0 ? spacing : 0) + w
            rows.append(row)
        }
        return rows
    }

    /// `flow` with its rows evened out: as few rows as filling each greedily, but filled to the
    /// narrowest width that still allows that, so no row is left holding one stray group.
    nonisolated static func balancedFlow(_ widths: [CGFloat], spacing: CGFloat, available: CGFloat) -> [Int] {
        let greedy = flow(widths, spacing: spacing, available: available)
        let lastRow = greedy.last ?? 0
        // `hi` always fits in `lastRow + 1` rows; search whole points down to the widest item.
        var lo = (widths.max() ?? 0).rounded(.up) - 1, hi = available
        guard lastRow > 0, lo < hi else { return greedy }
        while hi - lo > 1 {
            let mid = ((lo + hi) / 2).rounded(.down)
            if (flow(widths, spacing: spacing, available: mid).last ?? 0) <= lastRow { hi = mid } else { lo = mid }
        }
        return flow(widths, spacing: spacing, available: hi)
    }

    /// Lays the controls out for a bar `width` wide (again only for a new width, unless
    /// `force`); true when that changed the bar's height, which `onHeightChange` also hears.
    @discardableResult
    func fit(width: CGFloat, force: Bool = false) -> Bool {
        guard width > 0, force || width != fittedWidth else { return false }   // 0: a window not yet sized
        fittedWidth = width
        let available = width - 2 * Self.horizontalInset
        func laid(_ s: [[Group]]) -> (sections: [[Group]], rows: [[Int]], count: Int) {
            let rows = s.map { Self.balancedFlow($0.map(groupWidth), spacing: Self.groupSpacing, available: available) }
            return (s, rows, rows.reduce(0) { $0 + ($1.last ?? 0) + 1 })
        }
        // Every slider shows, the aspect labelled unless the label alone would cost a row; in a
        // bar that would need too many rows, the sliders collapse.
        sliderSlot = Self.sliderWidth
        let fill = flowed(fillGroups, available: available)
        let labelled = sliderGrid(labelsAspect: true, available: available)
        let unlabelled = sliderGrid(labelsAspect: false, available: available)
        var lower = unlabelled.rows < labelled.rows ? unlabelled : labelled
        collapsed = fill.rows + lower.rows > Self.maxRows
        if collapsed {
            // The one slider shares a row with the aspect; where a few points of its width are all
            // that keep the aspect off a row of its own (past `maxRows`), it gives them up.
            let row = collapsedGroups
            let room = available - (row.map(groupWidth).reduce(0, +) - Self.sliderWidth + Self.groupSpacing * CGFloat(row.count - 1))
            if room >= Self.minSliderWidth { sliderSlot = min(Self.sliderWidth, room.rounded(.down)) }
            lower = flowed(collapsedGroups, available: available)
        }
        let visible = Set((fill.items + lower.items).map { ObjectIdentifier($0.view) })
        for v in subviews where v !== separator { v.isHidden = !visible.contains(ObjectIdentifier(v)) }
        let oldRows = rows
        rows = fill.rows + lower.rows
        let height = Self.height(rows: rows)
        frames = []
        for (item, firstRow) in fill.items.map({ ($0, 0) }) + lower.items.map({ ($0, fill.rows) }) {
            // Rows run top to bottom; the bar isn't flipped.
            let midY = height - Self.verticalInset - CGFloat(firstRow + item.row) * (Self.rowHeight + Self.rowSpacing) - Self.rowHeight / 2
            let w = self.width(of: item.view), h = item.view.intrinsicContentSize.height
            frames.append((item.view, CGRect(x: Self.horizontalInset + item.x, y: (midY - h / 2).rounded(), width: w, height: h)))
        }
        heightConstraint?.constant = height
        needsLayout = true
        guard rows != oldRows else { return false }
        onHeightChange?()
        return true
    }

    private func refit() { fit(width: fittedWidth, force: true) }

    var barHeight: CGFloat { Self.height(rows: rows) }

    override func layout() {
        super.layout()
        for (v, f) in frames { v.frame = f }
    }

    #if SNAPLINE_SELFTEST
    /// Whether any shown control reaches past the bar's edges, for the UX report.
    var clipsControls: Bool {
        subviews.contains { $0 !== separator && !$0.isHidden && !bounds.insetBy(dx: -0.5, dy: -0.5).contains($0.frame) }
    }
    #endif

    /// Shows `b` in the controls without reporting a change.
    func configure(_ b: Backdrop) {
        backdrop = b
        padding.value = b.padding
        shadowSlider.value = b.shadow
        inset.value = b.inset
        outer.value = b.outerRadius
        inner.value = b.innerRadius
        showValues()
        aspect.select(Backdrop.Aspect.allCases.firstIndex(of: b.aspect) ?? 0, fromUser: false)
        for (i, s) in swatches.enumerated() { s.isSelected = Backdrop.presets[i] == b.fill }
        switch b.fill {
        case .gradient(let k, _, _):
            kind.select(Backdrop.GradientKind.allCases.firstIndex(of: k) ?? 1, fromUser: false)
            kind.isEnabled = true
        case .mesh:
            kind.select(3, fromUser: false)
            kind.isEnabled = true
        default:
            kind.isEnabled = false
        }
        reverse.isEnabled = kind.isEnabled
    }

    private func bind(_ slider: SLSlider, _ key: WritableKeyPath<Backdrop, CGFloat>) {
        slider.onChange = { [weak self] v, final in
            guard let self else { return }
            var b = backdrop
            b[keyPath: key] = CGFloat(v.rounded())
            final ? commit(b) : preview(b)
        }
    }

    private func preview(_ b: Backdrop) {
        backdrop = b
        showValues()
        onChange?(b, false)
    }

    private func showValues() {
        let values = [Double(backdrop.padding), backdrop.shadow, Double(backdrop.inset), Double(backdrop.outerRadius), Double(backdrop.innerRadius)]
        for (i, v) in values.enumerated() { valueLabels[i].text = Self.valueText(v, slider: i) }
    }

    private func commit(_ b: Backdrop) {
        configure(b)
        onChange?(b, true)
    }

    /// The fill's two (or four, for mesh) colours.
    private var colors: [RGBAColor] {
        switch backdrop.fill {
        case .gradient(_, let a, let b): [a, b]
        case .mesh(let c): c
        case .solid(let c): [c, c]
        case .wallpaper: [RGBAColor(r: 1, g: 0.6, b: 0.55, a: 1), RGBAColor(r: 1, g: 0.42, b: 0.53, a: 1)]
        }
    }

    private func setKind(_ i: Int) {
        var b = backdrop
        let c = colors
        if i == 3 {
            b.fill = .mesh(c.count >= 4 ? c : [c[0], c[1], c[1], c[0]])
        } else {
            b.fill = .gradient(Backdrop.GradientKind.allCases[i], c[0], c[c.count == 4 ? 3 : 1])
        }
        commit(b)
    }

    /// Two hues 40–90° apart, saturated and bright; keeps the gradient type.
    private func randomizeColors() {
        let h = Double.random(in: 0..<1), gap = Double.random(in: 40...90) / 360
        func color(_ hue: Double) -> RGBAColor {
            let c = NSColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: .random(in: 0.55...0.8), brightness: .random(in: 0.85...1), alpha: 1)
                .usingColorSpace(.sRGB)!
            return RGBAColor(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: 1)
        }
        var b = backdrop
        switch b.fill {
        case .mesh: b.fill = .mesh([color(h), color(h + gap), color(h + 2 * gap), color(h + 3 * gap)])
        case .gradient(let k, _, _): b.fill = .gradient(k, color(h), color(h + gap))
        default: b.fill = .gradient(.diagonal, color(h), color(h + gap))
        }
        commit(b)
    }

    private func reverseColors() {
        var b = backdrop
        switch b.fill {
        case .gradient(let k, let x, let y): b.fill = .gradient(k, y, x)
        case .mesh(let c) where c.count == 4: b.fill = .mesh([c[3], c[2], c[1], c[0]])
        default: return
        }
        commit(b)
    }
}

/// A 24 pt preset chip showing its fill.
@MainActor
final class BackdropSwatch: SLControl {
    let fill: Backdrop.Fill
    var isSelected = false { didSet { needsDisplay = true } }

    init(fill: Backdrop.Fill) {
        self.fill = fill
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        switch fill {
        case .wallpaper: toolTip = "Desktop picture"
        case .solid: toolTip = "Solid colour"
        default: toolTip = "Gradient"
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 24) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = bounds.insetBy(dx: 2, dy: 2)
        let path = CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        switch fill {
        case .solid(let c):
            ctx.setFillColor(c.cgColor)
            ctx.fill(r)
        case .gradient(_, let a, let b):
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [a.cgColor, b.cgColor] as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: r.minX, y: r.maxY), end: CGPoint(x: r.maxX, y: r.minY), options: [])
            }
        case .mesh(let c):
            ctx.draw(BackdropRenderer.meshImage(c), in: r)
        case .wallpaper:
            ctx.setFillColor(SLTheme.cgColor(SLTheme.controlFill, in: self))
            ctx.fill(r)
            SLIcon.pasteImage.draw(in: r.insetBy(dx: 2, dy: 2), color: SLTheme.label, context: ctx)
        }
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setLineWidth(1)
        ctx.setStrokeColor(SLTheme.cgColor(SLTheme.separator, in: self))
        ctx.strokePath()
        if isSelected {
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 6.5, cornerHeight: 6.5, transform: nil))
            ctx.setLineWidth(1.5)
            ctx.setStrokeColor(SLTheme.controlAccent.cgColor)
            ctx.strokePath()
        }
    }
}
