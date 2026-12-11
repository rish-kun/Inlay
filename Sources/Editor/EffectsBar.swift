import AppKit
import Annotations
import SnaplineUI

/// The Effects tool's options in the floating options panel. The first row is the stack: Add
/// Effect (a menu of the kinds), a pill for each effect in order (its dot filled while it's on,
/// hollow while it's off; the picked one lit, as the selected tool is), and Clear. The second row
/// sets the picked effect: on or off, its sliders with their values, Dither's palette and method,
/// and a button to remove it. With no effects yet the bar is one row: Add Effect and a short hint.
/// Slider drags preview live; a release (or any other control) commits one undo step.
///
/// Laid out like the Backdrop's bar: groups flow left to right and wrap onto more rows in a
/// narrow window rather than ever being clipped.
@MainActor
final class EffectsBar: NSView, OptionsPanelContent {
    nonisolated static let rowHeight: CGFloat = BackdropBar.rowHeight
    nonisolated static let rowSpacing: CGFloat = BackdropBar.rowSpacing
    static let groupSpacing: CGFloat = BackdropBar.groupSpacing
    static let sliderWidth: CGFloat = BackdropBar.sliderWidth
    static let chipSpacing: CGFloat = 6

    /// `final` is false while a slider is being dragged (preview only).
    var onChange: (([ImageEffect], _ final: Bool) -> Void)?
    /// The options took a different number of rows or width (an effect added, removed or picked).
    var onHeightChange: (() -> Void)?

    private(set) var effects: [ImageEffect] = []
    /// The effect the second row sets.
    private(set) var selectedID: UUID?

    let add = SLButton(title: "Add Effect")
    let addMenu = SLPopover()
    let clear = SLButton(title: "Clear")
    private let hint = SLLabel("Grain, dither, blur and more", style: .info)
    private(set) var chips: [EffectChip] = []
    /// On or off, titled with the picked effect's name, so the row says what it sets.
    let enabledBox = SLCheckbox(title: "", isOn: true)
    let remove = SLIconButton(icon: .close, toolTip: "Remove Effect")
    /// The most sliders any kind has (Fade has three); the bar keeps one set of controls per slot.
    nonisolated static let maxParameters = ImageEffect.Kind.allCases.map(\.parameters.count).max() ?? 0
    let sliders = (0..<EffectsBar.maxParameters).map { _ in SLSlider() }
    private let sliderLabels = (0..<EffectsBar.maxParameters).map { _ in SLLabel("", style: .small) }
    let valueLabels = (0..<EffectsBar.maxParameters).map { _ in SLLabel("", style: .info) }
    let palette = SLDropdown(options: ImageEffect.Palette.allCases.map(\.title))
    let method = SLDropdown(options: ImageEffect.DitherMethod.allCases.map(\.title))
    /// Every value's room: the widest any slider shows, so a drag never re-flows the row.
    private let valueWidth: CGFloat

    private(set) var rows = 1
    private var frames: [(NSView, CGRect)] = []
    private var fittedWidth: CGFloat = 0
    private(set) var usedWidth: CGFloat = 0

    override init(frame: NSRect) {
        valueWidth = ["100 pt", "359°", "100%", "4.5 pt"].map { SLLabel($0, style: .info).intrinsicContentSize.width }.max() ?? 0
        super.init(frame: frame)
        for v in valueLabels {
            v.color = SLTheme.label
            v.alignment = .left
        }
        hint.color = SLTheme.info
        add.toolTip = "Add an effect to the stack"
        add.onPress = { [weak self] in self?.toggleAddMenu() }
        clear.toolTip = "Remove every effect"
        clear.onPress = { [weak self] in self?.commit([]) }
        enabledBox.onChange = { [weak self] on in self?.edit(final: true) { $0.enabled = on } }
        remove.onPress = { [weak self] in self?.removeSelected() }
        palette.toolTip = "Palette"
        palette.onChange = { [weak self] i in self?.edit(final: true) { $0.palette = ImageEffect.Palette.allCases[i] } }
        method.toolTip = "Dithering: ordered (a regular pattern) or diffusion (organic)"
        method.onChange = { [weak self] i in self?.edit(final: true) { $0.method = ImageEffect.DitherMethod.allCases[i] } }
        for (i, s) in sliders.enumerated() {
            s.onChange = { [weak self] v, final in
                guard let self, let e = selected, i < e.kind.parameters.count else { return }
                let p = e.kind.parameters[i].parameter
                edit(final: final) { $0.set(p, v) }
            }
        }
        ([add, hint, clear, enabledBox, palette, method, remove] + sliderLabels + sliders + valueLabels as [NSView]).forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Effects")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var selected: ImageEffect? { effects.first { $0.id == selectedID } }

    // MARK: State

    /// Shows `effects` without reporting a change. The picked effect stays picked while it's
    /// there; otherwise the top one is (the last added shows first).
    func configure(_ effects: [ImageEffect], select id: UUID? = nil) {
        let structureChanged = effects.map(\.id) != self.effects.map(\.id) || effects.map(\.kind) != self.effects.map(\.kind)
        self.effects = effects
        if let id, effects.contains(where: { $0.id == id }) { selectedID = id }
        if !effects.contains(where: { $0.id == selectedID }) { selectedID = effects.last?.id }
        if structureChanged { rebuildChips() }
        for c in chips {
            guard let e = effects.first(where: { $0.id == c.effectID }) else { continue }
            c.isOn = e.enabled
            c.isSelected = e.id == selectedID
        }
        showSelected()
        if structureChanged || fittedWidth > 0 { refit() }
    }

    private func rebuildChips() {
        chips.forEach { $0.removeFromSuperview() }
        chips = effects.map { e in
            let c = EffectChip(title: e.kind.title, id: e.id)
            c.onPress = { [weak self] in self?.pick(e.id) }
            addSubview(c)
            return c
        }
    }

    /// The picked effect's controls: its sliders (ranged and labelled for its kind), on/off,
    /// and Dither's palette and method.
    private func showSelected() {
        guard let e = selected else { return }
        enabledBox.isOn = e.enabled
        enabledBox.title = e.kind.title
        enabledBox.toolTip = "Show \(e.kind.title)"
        let specs = e.kind.parameters
        for i in sliders.indices {
            guard i < specs.count else { continue }
            let spec = specs[i]
            sliders[i].range = spec.range
            sliders[i].value = e[spec.parameter]
            sliders[i].toolTip = spec.title
            sliderLabels[i].text = spec.title
            valueLabels[i].text = spec.text(e[spec.parameter])
        }
        palette.select(ImageEffect.Palette.allCases.firstIndex(of: e.palette) ?? 0, fromUser: false)
        method.select(ImageEffect.DitherMethod.allCases.firstIndex(of: e.method) ?? 0, fromUser: false)
        remove.toolTip = "Remove \(e.kind.title)"
    }

    private func pick(_ id: UUID) {
        guard id != selectedID else { return }
        configure(effects, select: id)
        onHeightChange?()
    }

    /// Changes the picked effect; a drag previews, anything else commits.
    private func edit(final: Bool, _ change: (inout ImageEffect) -> Void) {
        guard let i = effects.firstIndex(where: { $0.id == selectedID }) else { return }
        var list = effects
        change(&list[i])
        if final { commit(list) } else { preview(list) }
    }

    private func preview(_ list: [ImageEffect]) {
        effects = list
        showSelected()
        onChange?(list, false)
    }

    private func commit(_ list: [ImageEffect], select id: UUID? = nil) {
        configure(list, select: id)
        onChange?(list, true)
        onHeightChange?()
    }

    /// Where a new Focus keeps sharp (image pixels): the editor's selected annotation, or nil for
    /// the middle of the crop.
    var focusArea: (() -> CGRect?)?

    func add(_ kind: ImageEffect.Kind) {
        var e = ImageEffect(kind)
        if kind == .focus { e.rect = focusArea?() }
        commit(effects + [e], select: e.id)
    }

    private func removeSelected() {
        guard let i = effects.firstIndex(where: { $0.id == selectedID }) else { return }
        var list = effects
        list.remove(at: i)
        // The one below it is picked next, as a list's selection moves after a delete.
        let next = list.isEmpty ? nil : list[max(0, i - 1)].id
        commit(list, select: next)
    }

    /// The kinds, in a menu under Add Effect; each adds one with its default settings. A stack
    /// holds one of each (as the command line names them by type): a kind already in it is
    /// checked, and picking it picks that effect instead.
    private func toggleAddMenu() {
        if addMenu.isShown { addMenu.close(); return }
        let rows: [SLMenuPanel.Row] = ImageEffect.Kind.allCases.map { kind in
            let existing = effects.first { $0.kind == kind }
            return .item(title: kind.title, icon: nil, shortcut: nil, checked: existing != nil, action: { [weak self] in
                self?.addMenu.close()
                if let existing { self?.pick(existing.id) } else { self?.add(kind) }
            })
        }
        let menu = SLMenuPanel(rows: rows)
        addMenu.show(content: menu, relativeTo: add, edge: .below)
    }

    // MARK: Layout

    /// A view's room in the bar: sliders and values have fixed widths, the rest their own.
    private func width(of v: NSView) -> CGFloat {
        if v is SLSlider { return Self.sliderWidth }
        if valueLabels.contains(where: { $0 === v }) { return valueWidth }
        return ceil(v.intrinsicContentSize.width)
    }

    /// A run of views side by side, `gaps[i]` after view `i`.
    private struct Group {
        var views: [NSView]
        var gaps: [CGFloat]
    }

    private func groupWidth(_ g: Group) -> CGFloat { g.views.reduce(0) { $0 + width(of: $1) } + g.gaps.reduce(0, +) }

    /// The stack row's groups: Add Effect, the chips (each its own group, so a long stack wraps
    /// between pills), Clear.
    private var stackGroups: [Group] {
        if effects.isEmpty { return [Group(views: [add, hint], gaps: [12])] }
        return [Group(views: [add], gaps: [])] + chips.map { Group(views: [$0], gaps: []) } + [Group(views: [clear], gaps: [])]
    }

    /// The picked effect's groups: on/off, each slider (label, slider, value), Dither's menus, remove.
    private var effectGroups: [Group] {
        guard let e = selected else { return [] }
        var groups = [Group(views: [enabledBox], gaps: [])]
        for i in e.kind.parameters.indices where i < sliders.count {
            groups.append(Group(views: [sliderLabels[i], sliders[i], valueLabels[i]], gaps: [BackdropBar.labelGap, BackdropBar.valueGap]))
        }
        if e.kind == .dither { groups.append(Group(views: [palette, method], gaps: [8])) }
        groups.append(Group(views: [remove], gaps: []))
        return groups
    }

    private typealias Item = (view: NSView, row: Int, x: CGFloat)

    /// `section` flowed onto evened-out rows; chips sit closer together than other groups.
    private func flowed(_ section: [Group], available: CGFloat) -> (items: [Item], rows: Int) {
        guard !section.isEmpty else { return ([], 0) }
        func gap(after i: Int) -> CGFloat {
            i + 1 < section.count && (section[i].views.first is EffectChip) && (section[i + 1].views.first is EffectChip)
                ? Self.chipSpacing : Self.groupSpacing / 2
        }
        // Rows from the widths, with the narrower chip spacing folded into each chip's width.
        let widths = section.indices.map { groupWidth(section[$0]) + (gap(after: $0) - Self.groupSpacing / 2) }
        let rowOf = RowFlow.balanced(widths, spacing: Self.groupSpacing / 2, available: available)
        var items: [Item] = [], x: CGFloat = 0, row = 0
        for (i, (group, r)) in zip(section, rowOf).enumerated() {
            if r != row { row = r; x = 0 }
            for (j, v) in group.views.enumerated() {
                items.append((v, r, x))
                x += width(of: v) + (j < group.gaps.count ? group.gaps[j] : gap(after: i))
            }
        }
        return (items, (rowOf.last ?? 0) + 1)
    }

    func fit(maxWidth: CGFloat) -> CGSize {
        fit(width: maxWidth, force: true)
        return CGSize(width: usedWidth, height: barHeight)
    }

    @discardableResult
    func fit(width: CGFloat, force: Bool = false) -> Bool {
        guard width > 0, force || width != fittedWidth else { return false }
        fittedWidth = width
        let top = flowed(stackGroups, available: width)
        let bottom = flowed(effectGroups, available: width)
        let visible = Set((top.items + bottom.items).map { ObjectIdentifier($0.view) })
        for v in subviews { v.isHidden = !visible.contains(ObjectIdentifier(v)) }
        let oldRows = rows
        rows = top.rows + bottom.rows
        let height = barHeight
        frames = []
        for (item, firstRow) in top.items.map({ ($0, 0) }) + bottom.items.map({ ($0, top.rows) }) {
            let midY = height - CGFloat(firstRow + item.row) * (Self.rowHeight + Self.rowSpacing) - Self.rowHeight / 2
            let w = self.width(of: item.view), h = item.view.intrinsicContentSize.height
            frames.append((item.view, CGRect(x: item.x, y: (midY - h / 2).rounded(), width: w, height: h)))
        }
        usedWidth = frames.map(\.1.maxX).max() ?? 0
        needsLayout = true
        return rows != oldRows
    }

    private func refit() {
        guard fittedWidth > 0 else { return }
        fit(width: fittedWidth, force: true)
    }

    var barHeight: CGFloat { BackdropBar.height(rows: rows) }

    override func layout() {
        super.layout()
        for (v, f) in frames { v.frame = f }
    }

    #if SNAPLINE_SELFTEST
    /// Whether any shown control reaches past the options' bounds, for the UX report.
    var clipsControls: Bool {
        subviews.contains { !$0.isHidden && !bounds.insetBy(dx: -0.5, dy: -0.5).contains($0.frame) }
    }
    #endif
}

/// One effect in the stack: a small pill, as the app's toast is, with a dot for its state (filled
/// while on, a hollow ring while off, so the state never rests on colour alone) and its name. The
/// picked one is filled as the selected tool is; the others are only outlined, so it stands out.
@MainActor
final class EffectChip: SLControl {
    let effectID: UUID
    let title: String
    var isOn = true { didSet { if isOn != oldValue { needsDisplay = true } } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }

    private static let height: CGFloat = 24
    private static let dot: CGFloat = 7
    private var attrs: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 12, weight: isSelected ? .medium : .regular),
         .foregroundColor: isOn ? SLTheme.label : SLTheme.info]
    }

    init(title: String, id: UUID) {
        self.title = title
        effectID = id
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize {
        // Measured at the selected weight, so picking a chip never changes its width.
        let w = (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width
        return NSSize(width: ceil(w) + 10 + Self.dot + 6 + 11, height: Self.height)
    }

    override var accessibilityKind: NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? { "\(title), \(isOn ? "on" : "off")" }
    override func accessibilityValue() -> Any? { isSelected ? 1 : 0 }

    override func draw(_ dirtyRect: NSRect) {
        let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: bounds.height / 2 - 0.5, yRadius: bounds.height / 2 - 0.5)
        if let fill = isSelected ? SLTheme.toolSelected : stateFill() {
            fill.setFill()
            pill.fill()
        }
        if !isSelected {
            SLTheme.surfaceHairline.setStroke()
            pill.lineWidth = 1
            pill.stroke()
        }
        drawKeyFocusRing(pill)
        let dot = CGRect(x: 10, y: bounds.midY - Self.dot / 2, width: Self.dot, height: Self.dot)
        if isOn {
            SLTheme.accent.setFill()
            NSBezierPath(ovalIn: dot).fill()
        } else {
            let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            SLTheme.info.setStroke()
            ring.stroke()
        }
        let s = (title as NSString).size(withAttributes: attrs)
        (title as NSString).draw(at: NSPoint(x: dot.maxX + 6, y: ((bounds.height - s.height) / 2).rounded()), withAttributes: attrs)
    }
}
