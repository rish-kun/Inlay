import AppKit
import Annotations
import Layouts
import SnaplineUI

/// The layout window's options, down its right side: the arrangement, its spacing and the tiles'
/// look, the background and aspect, then the picture's size and Create. Options that don't apply
/// to the arrangement chosen dim rather than go, so nothing below them moves.
@MainActor
final class LayoutSidebar: NSView {
    /// `final` is false while a slider is being dragged.
    var onChange: ((LayoutOptions, _ final: Bool) -> Void)?
    var onCreate: (() -> Void)?
    var onCancel: (() -> Void)?

    static let width: CGFloat = 272
    static let inset: CGFloat = 20
    /// The kinds in the picker, in its order. Another mode is one more entry here and in `choices`.
    static let kinds: [LayoutKind] = [.grid, .masonry, .row, .column, .stack]

    private(set) var options: LayoutOptions
    let picker: LayoutKindPicker
    let columns = SLDropdown(options: ["Auto", "1", "2", "3", "4", "5", "6", "7", "8"])
    let gap = SLSlider(range: 0...120)
    let padding = SLSlider(range: 0...200)
    let corners = SLSlider(range: 0...40)
    let shadowSlider = SLSlider(range: 0...1)
    let tilt = SLSlider(range: 0...15)
    let aspect = SLDropdown(options: Backdrop.Aspect.allCases.map(\.title))
    let create = SLButton(title: "Create", style: .primary)
    let cancel = SLButton(title: "Cancel")
    let readout = SLLabel("", style: .info)
    /// Transparent, then the gradients, then the solid colours.
    static let fills: [Backdrop.Fill?] = [nil] + (Backdrop.gradientPresets + Backdrop.solidPresets).map { Optional($0) }
    private(set) var swatches: [SLControl] = []

    private let layoutLabel = SLLabel("Layout", style: .small)
    private let backgroundLabel = SLLabel("Background", style: .small)
    private lazy var rows: [(label: SLLabel, control: NSView, value: SLLabel?)] = [
        (SLLabel("Columns", style: .small), columns, nil),
        (SLLabel("Spacing", style: .small), gap, SLLabel("", style: .info)),
        (SLLabel("Padding", style: .small), padding, SLLabel("", style: .info)),
        (SLLabel("Corners", style: .small), corners, SLLabel("", style: .info)),
        (SLLabel("Shadow", style: .small), shadowSlider, SLLabel("", style: .info)),
        (SLLabel("Tilt", style: .small), tilt, SLLabel("", style: .info)),
        (SLLabel("Aspect", style: .small), aspect, nil),
    ]

    init(options: LayoutOptions) {
        self.options = options
        picker = LayoutKindPicker(choices: Self.kinds.map { .init(title: $0.title, glyph: LayoutKindPicker.glyph(for: $0)) },
                                  selected: Self.kinds.firstIndex(of: options.kind) ?? 0)
        super.init(frame: .zero)
        for v in [layoutLabel, backgroundLabel] { v.color = SLTheme.info }
        picker.onChange = { [weak self] i in self?.change { $0.kind = Self.kinds[i] } }
        columns.onChange = { [weak self] i in self?.change { $0.columns = i == 0 ? nil : i } }
        bind(gap, \.gap)
        bind(padding, \.padding)
        bind(corners, \.cornerRadius)
        bind(tilt, \.rotation)
        shadowSlider.onChange = { [weak self] v, final in self?.change(final: final) { $0.shadow = v } }
        aspect.onChange = { [weak self] i in self?.change { $0.aspect = Backdrop.Aspect.allCases[i] } }
        create.onPress = { [weak self] in self?.onCreate?() }
        cancel.onPress = { [weak self] in self?.onCancel?() }
        swatches = Self.fills.map { fill in
            let s: SLControl = fill.map { BackdropSwatch(fill: $0, side: 28) } ?? LayoutClearSwatch()
            s.onPress = { [weak self] in self?.change { $0.background = fill.map { .fill($0) } ?? .transparent } }
            return s
        }
        readout.alignment = .left
        let views: [NSView] = [layoutLabel, picker, backgroundLabel, readout, cancel, create] + swatches
            + rows.flatMap { [$0.label, $0.control] + ($0.value.map { [$0] } ?? []) }
        views.forEach(addSubview)
        for r in rows { r.value?.color = SLTheme.label }
        configure(options)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func bind(_ slider: SLSlider, _ key: WritableKeyPath<LayoutOptions, CGFloat>) {
        slider.onChange = { [weak self] v, final in self?.change(final: final) { $0[keyPath: key] = CGFloat(v.rounded()) } }
    }

    private func change(final: Bool = true, _ edit: (inout LayoutOptions) -> Void) {
        edit(&options)
        configure(options)
        onChange?(options, final)
    }

    /// Shows `o` in the controls.
    func configure(_ o: LayoutOptions) {
        options = o
        picker.select(Self.kinds.firstIndex(of: o.kind) ?? 0, fromUser: false)
        columns.select(o.columns.map { min($0, 8) } ?? 0, fromUser: false)
        gap.value = Double(o.gap)
        padding.value = Double(o.padding)
        corners.value = Double(o.cornerRadius)
        shadowSlider.value = o.shadow
        tilt.value = Double(o.rotation)
        aspect.select(Backdrop.Aspect.allCases.firstIndex(of: o.aspect) ?? 0, fromUser: false)
        // What doesn't apply dims; it keeps its place.
        columns.isEnabled = o.kind.hasColumns
        tilt.isEnabled = o.kind == .stack
        rows[0].label.color = o.kind.hasColumns ? nil : SLTheme.info.withAlphaComponent(0.5)
        rows[5].label.color = o.kind == .stack ? nil : SLTheme.info.withAlphaComponent(0.5)
        rows[1].label.text = o.kind == .stack ? "Step" : "Spacing"
        rows[1].value?.text = "\(Int(o.gap))"
        rows[2].value?.text = "\(Int(o.padding))"
        rows[3].value?.text = "\(Int(o.cornerRadius))"
        rows[4].value?.text = "\(Int((o.shadow * 100).rounded()))%"
        rows[5].value?.text = "\(Int(o.rotation))°"
        rows[5].value?.color = o.kind == .stack ? SLTheme.label : SLTheme.info.withAlphaComponent(0.5)
        let selected: Backdrop.Fill? = if case .fill(let f) = o.background { f } else { nil }
        for (s, fill) in zip(swatches, Self.fills) {
            (s as? BackdropSwatch)?.isSelected = fill == selected
            (s as? LayoutClearSwatch)?.isSelected = fill == nil && selected == nil
        }
        needsLayout = true
    }

    func setReadout(_ text: String) { readout.text = text }

    func setCreate(enabled: Bool, busy: Bool = false) {
        create.isEnabled = enabled && !busy
        create.title = busy ? "Creating…" : "Create"
    }

    override func layout() {
        super.layout()
        let x0 = Self.inset, w = bounds.width - 2 * Self.inset
        var y: CGFloat = 52
        func put(_ v: NSView, _ h: CGFloat, x: CGFloat = x0, width: CGFloat? = nil) {
            v.frame = CGRect(x: x, y: y, width: width ?? w, height: h)
        }
        put(layoutLabel, 16)
        y += 22
        put(picker, LayoutKindPicker.height(rows: picker.rows))
        y += picker.frame.height + 18
        let labelW: CGFloat = 62, valueW: CGFloat = 36
        for r in rows {
            if r.control === aspect { continue }
            put(r.label, 16, width: labelW)
            r.label.frame.origin.y = y + 6
            if let value = r.value {
                put(r.control, 28, x: x0 + labelW, width: w - labelW - valueW)
                put(value, 16, x: x0 + w - valueW + 4, width: valueW - 4)
                value.frame.origin.y = y + 6
            } else {
                put(r.control, 26, x: x0 + labelW, width: min(110, w - labelW))
                r.control.frame.origin.y = y + 1
            }
            y += 30
        }
        y += 12
        put(backgroundLabel, 16)
        y += 22
        // Seven to a row, spread across the width.
        let side: CGFloat = 28, perRow = 7
        let step = ((w - side) / CGFloat(perRow - 1)).rounded(.down)
        for (i, s) in swatches.enumerated() {
            s.frame = CGRect(x: x0 + CGFloat(i % perRow) * step, y: y + CGFloat(i / perRow) * (side + 6), width: side, height: side)
        }
        y += CGFloat((swatches.count + perRow - 1) / perRow) * (side + 6) + 10
        let a = rows[6]
        put(a.label, 16, width: labelW)
        a.label.frame.origin.y = y + 6
        put(a.control, 26, x: x0 + labelW, width: min(150, w - labelW))
        a.control.frame.origin.y = y + 1

        // The footer: the size, then Cancel and Create, at the bottom.
        let buttons = bounds.height - Self.inset - 28
        let cw = max(create.intrinsicContentSize.width, 84), kw = cancel.intrinsicContentSize.width
        create.frame = CGRect(x: x0 + w - cw, y: buttons, width: cw, height: 28)
        cancel.frame = CGRect(x: create.frame.minX - 8 - kw, y: buttons, width: kw, height: 28)
        readout.frame = CGRect(x: x0, y: buttons - 26, width: w, height: 16)
    }

    /// The least height that shows every option and the footer.
    static let minHeight: CGFloat = 640

    override func draw(_ dirtyRect: NSRect) {
        // A hairline between the preview and the options.
        SLTheme.separator.setFill()
        let scale = window?.backingScaleFactor ?? 2
        NSRect(x: 0, y: 0, width: 1 / scale, height: bounds.height).fill()
    }
}

/// The background swatch for none: a checkerboard, as the editor shows transparency.
@MainActor
final class LayoutClearSwatch: SLControl {
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        toolTip = "Transparent"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: 28, height: 28) }
    override var accessibilityKind: NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? { "Transparent" }
    override func accessibilityValue() -> Any? { NSNumber(value: isSelected) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let grow: CGFloat = isHovered && !isSelected ? 0 : 1
        let r = bounds.insetBy(dx: 2 + grow, dy: 2 + grow)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.clip()
        ctx.setFillColor(SLTheme.cgColor(SLTheme.checkerLight, in: self))
        ctx.fill(r)
        ctx.setFillColor(SLTheme.cgColor(SLTheme.checkerDark, in: self))
        let cell: CGFloat = 6
        for row in 0..<Int(r.height / cell + 1) {
            for col in 0..<Int(r.width / cell + 1) where (row + col) % 2 == 0 {
                ctx.fill(CGRect(x: r.minX + CGFloat(col) * cell, y: r.minY + CGFloat(row) * cell, width: cell, height: cell))
            }
        }
        ctx.restoreGState()
        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.25, dy: 0.25), cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.setStrokeColor(SLTheme.cgColor(SLTheme.surfaceHairline, in: self))
        ctx.setLineWidth(0.5)
        ctx.strokePath()
        if isSelected {
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
            ctx.setLineWidth(1.5)
            ctx.setStrokeColor(SLTheme.cgColor(SLTheme.accent, in: self))
            ctx.strokePath()
        }
    }
}
