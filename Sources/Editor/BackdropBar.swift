import AppKit
import Annotations
import UniformTypeIdentifiers
import Imaging
import SnaplineUI

/// The Backdrop tool's options in the floating options panel (Shottr's backdrop view, with
/// CleanShot's backgrounds): the fill well (its presets, solid colours, the desktop picture or an
/// image file, in a small grid that pops up from it), gradient type, randomize and reverse; the
/// aspect (Auto, 1:1, 4:3, 16:9 …) and Balance; the device (None, Laptop, Phone · Dark…);
/// Remove; then padding, shadow, inset and the two
/// corner radii. Slider drags preview live; a release commits.
///
/// The groups flow left to right and wrap onto further rows in a narrow window (the panel grows
/// a row at a time): the fill, aspect, device and remove groups first, then, from a row of their own, the
/// five labelled sliders, each with its value, in columns (every row's sliders and values line
/// up). Only where that would take more than `maxRows` rows do the sliders collapse into a
/// dropdown that picks which one the single visible slider sets. Nothing is ever clipped.
@MainActor
final class BackdropBar: NSView, OptionsPanelContent {
    nonisolated static let rowHeight: CGFloat = 28
    nonisolated static let rowSpacing: CGFloat = 8
    /// Space between groups on a row: clearly more than any gap inside a group (a label's 6 pt and
    /// a value's 2 pt, each plus the 8 pt the slider's track stops inside its frame), so each
    /// slider reads as one unit with its label and value.
    static let groupSpacing: CGFloat = 24
    static let sliderWidth: CGFloat = 84
    /// The least a collapsed bar's one slider gives up its width to: see `fit`.
    static let minSliderWidth: CGFloat = 56
    /// Between the groups of a collapsed bar's slider row, which must share one row in the narrowest window.
    static let collapsedSpacing: CGFloat = 12
    /// Between a slider and its value's slot: the slider's track already stops 8 pt inside it.
    static let valueGap: CGFloat = 2
    /// Between a slider's label and the slider.
    static let labelGap: CGFloat = 6
    /// The most rows the bar takes with every slider showing; past that they collapse. Three: a
    /// window too narrow for the fill controls on one row collapses rather than growing a fourth.
    nonisolated static let maxRows = 3
    /// The options' height for `rows` rows (64 pt for the two of a wide window).
    nonisolated static func height(rows: Int) -> CGFloat {
        CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * rowSpacing
    }

    /// `final` is false while a slider is being dragged (preview only).
    var onChange: ((Backdrop, _ final: Bool) -> Void)?
    /// The options took a different number of rows or width: a different slider picked.
    var onHeightChange: (() -> Void)?
    var onRemove: (() -> Void)?
    /// Image File…: the editor asks for a picture and sets it as the fill.
    var onChooseImage: (() -> Void)?
    /// Unsplash…: the editor opens the Unsplash browser.
    var onChooseUnsplash: (() -> Void)?
    /// An image file dropped on the fill well or the grid.
    var onDropImage: ((URL) -> Void)?

    private(set) var backdrop = Backdrop.default
    /// The fill showing, which opens the presets grid.
    let fillWell = BackdropFillWell()
    let presets = SLPopover()
    /// The open presets grid, if any.
    private(set) weak var presetGrid: BackdropPresetGrid?
    let balance = SLCheckbox(title: "Balance")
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
    /// The device the screenshot is shown on, light then dark (None first): one menu, so the
    /// options keep their rows in the narrowest window.
    static let devices: [DeviceFrame?] = [nil] + DeviceFrame.Kind.allCases.flatMap { [DeviceFrame($0, finish: .silver), DeviceFrame($0, finish: .black)] }
    let device = SLDropdown(options: BackdropBar.devices.map { d in d.map { $0.finish == .black ? "\($0.kind.title) · Dark" : $0.kind.title } ?? "None" })
    private let deviceLabel = SLLabel("Device", style: .small)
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
    /// The width the shown controls take, from the last `fit`.
    private(set) var usedWidth: CGFloat = 0
    /// The sliders' width in the layout being built: `sliderWidth`, or less for a collapsed bar's one slider.
    private var sliderSlot = BackdropBar.sliderWidth

    override init(frame: NSRect) {
        valueWidth = [padding, shadowSlider, inset, outer, inner].enumerated().map { i, s in
            SLLabel(Self.valueText(s.range.upperBound, slider: i), style: .info).intrinsicContentSize.width
        }.max() ?? 0
        super.init(frame: frame)
        for v in valueLabels {
            v.color = SLTheme.label
            v.alignment = .left
        }
        fillWell.onPress = { [weak self] in self?.togglePresets() }
        fillWell.onDropImage = { [weak self] url in self?.onDropImage?(url) }
        balance.toolTip = "Auto-balance: pad so the screenshot sits in the middle"
        balance.onChange = { [weak self] on in
            guard let self else { return }
            var b = backdrop
            b.autoBalance = on
            commit(b)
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
        device.onChange = { [weak self] i in
            guard let self else { return }
            var b = backdrop
            b.device = Self.devices[i]
            commit(b)
        }
        device.toolTip = "Show the screenshot on a device"
        sliderPicker.onChange = { [weak self] _ in self?.refit() }
        for (s, title) in zip(sliders, Self.sliderTitles) { s.toolTip = title }

        let controls: [NSView] = [fillWell, kind, randomize, reverse, remove]
            + sliders.indices.flatMap { [sliderLabels[$0], sliders[$0], valueLabels[$0]] as [NSView] } + [sliderPicker, aspectLabel, aspect, balance, deviceLabel, device]
        controls.forEach(addSubview)
        configure(backdrop)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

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

    /// The fill, aspect, device (unless it's on the collapsed slider row) and remove controls, which flow from the first row.
    private func fillGroups(labelled: Bool, deviceLabelled: Bool, device: Bool = true) -> [Group] {
        [Group([fillWell, kind, randomize, reverse], gaps: [10, 12, 6]), aspectGroup(labelled: labelled)]
            + (device ? [deviceGroup(labelled: deviceLabelled)] : []) + [Group([remove], gap: 0)]
    }

    /// A collapsed bar's slider row: the picker, the picked slider and its value, then the device
    /// menu, which has room there in the narrowest window when the fill rows have none.
    private var collapsedGroups: [Group] {
        let picked = sliderPicker.selectedIndex
        return [Group([sliderPicker, sliders[picked], valueLabels[picked]], gaps: [8, Self.valueGap]), deviceGroup(labelled: false)]
    }

    private func aspectGroup(labelled: Bool) -> Group {
        labelled ? Group([aspectLabel, aspect, balance], gaps: [Self.labelGap, 10]) : Group([aspect, balance], gap: 10)
    }

    private func deviceGroup(labelled: Bool) -> Group {
        labelled ? Group([deviceLabel, device], gaps: [Self.labelGap]) : Group([device], gap: 0)
    }

    /// A view placed on a section's `row`, `x` from the inset.
    private typealias Item = (view: NSView, row: Int, x: CGFloat)

    /// `section` flowed onto evened-out rows.
    private func flowed(_ section: [Group], available: CGFloat, spacing: CGFloat = BackdropBar.groupSpacing) -> (items: [Item], rows: Int) {
        let rowOf = RowFlow.balanced(section.map(groupWidth), spacing: spacing, available: available)
        var items: [Item] = [], x: CGFloat = 0, row = 0
        for (group, r) in zip(section, rowOf) {
            if r != row { row = r; x = 0 }
            for (i, v) in group.views.enumerated() {
                items.append((v, r, x))
                x += width(of: v) + (i < group.gaps.count ? group.gaps[i] : spacing)
            }
        }
        return (items, (rowOf.last ?? 0) + 1)
    }

    /// The five sliders in columns (`grid`), each label right-aligned to its slider so every
    /// row's sliders and values line up.
    private func sliderGrid(available: CGFloat) -> (items: [Item], rows: Int) {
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
        return (items, (sliders.count - 1) / n + 1)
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

    /// `OptionsPanelContent`: the controls laid out within `maxWidth`, and the size they take.
    func fit(maxWidth: CGFloat) -> CGSize {
        fit(width: maxWidth)
        return CGSize(width: usedWidth, height: barHeight)
    }

    /// Lays the controls out at most `width` wide (again only for a new width, unless `force`);
    /// true when that changed the number of rows. A change `fit(maxWidth:)` didn't ask for (another
    /// slider picked) is told to `onHeightChange`.
    @discardableResult
    func fit(width: CGFloat, force: Bool = false) -> Bool {
        guard width > 0, force || width != fittedWidth else { return false }   // 0: a window not yet sized
        fittedWidth = width
        let available = width
        // Every slider shows, the aspect labelled unless the label alone would cost a row; in a
        // bar that would need too many rows, the sliders collapse.
        sliderSlot = Self.sliderWidth
        func fillSection(device: Bool) -> (items: [Item], rows: Int) {
            // Labels go where they'd cost a row: the device's first, then the aspect's.
            let options = [(true, true), (true, false), (false, false)].map { aspect, device2 in
                flowed(fillGroups(labelled: aspect, deviceLabelled: device2, device: device), available: available)
            }
            return options.dropFirst().reduce(options[0]) { $1.rows < $0.rows ? $1 : $0 }
        }
        var fill = fillSection(device: true)
        var lower = sliderGrid(available: available)
        collapsed = fill.rows + lower.rows > Self.maxRows
        if collapsed {
            fill = fillSection(device: false)
            // The one slider shares a row with the aspect; where a few points of its width are all
            // that keep the aspect off a row of its own (past `maxRows`), it gives them up.
            let row = collapsedGroups
            let room = available - (row.map(groupWidth).reduce(0, +) - Self.sliderWidth + Self.collapsedSpacing * CGFloat(row.count - 1))
            if room >= Self.minSliderWidth { sliderSlot = min(Self.sliderWidth, room.rounded(.down)) }
            lower = flowed(collapsedGroups, available: available, spacing: Self.collapsedSpacing)
        }
        let visible = Set((fill.items + lower.items).map { ObjectIdentifier($0.view) })
        for v in subviews { v.isHidden = !visible.contains(ObjectIdentifier(v)) }
        let oldRows = rows
        rows = fill.rows + lower.rows
        let height = Self.height(rows: rows)
        frames = []
        for (item, firstRow) in fill.items.map({ ($0, 0) }) + lower.items.map({ ($0, fill.rows) }) {
            // Rows run top to bottom; the bar isn't flipped.
            let midY = height - CGFloat(firstRow + item.row) * (Self.rowHeight + Self.rowSpacing) - Self.rowHeight / 2
            let w = self.width(of: item.view), h = item.view.intrinsicContentSize.height
            frames.append((item.view, CGRect(x: item.x, y: (midY - h / 2).rounded(), width: w, height: h)))
        }
        usedWidth = frames.map(\.1.maxX).max() ?? 0
        needsLayout = true
        return rows != oldRows
    }

    /// Another slider picked in the collapsed options: laid out again, and the panel told.
    private func refit() {
        fit(width: fittedWidth, force: true)
        onHeightChange?()
    }

    var barHeight: CGFloat { Self.height(rows: rows) }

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
        balance.isOn = b.autoBalance
        // On a device the screenshot sits in the middle of the screen: Balance has nothing to even out.
        balance.isEnabled = b.device == nil
        device.select(Self.devices.firstIndex(of: b.device) ?? 0, fromUser: false)
        fillWell.fill = b.fill
        presetGrid?.show(b)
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
        case .wallpaper, .image, .photo, .builtin: [RGBAColor(r: 1, g: 0.6, b: 0.55, a: 1), RGBAColor(r: 1, g: 0.42, b: 0.53, a: 1)]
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

    /// The presets grid under the fill well, or closes it.
    private func togglePresets() {
        if presets.isShown { presets.close(); return }
        let grid = BackdropPresetGrid(selected: backdrop)
        grid.onPick = { [weak self] fill in
            guard let self else { return }
            var b = backdrop
            b.fill = fill
            commit(b)
        }
        grid.onChooseImage = { [weak self] in
            self?.presets.close()
            self?.onChooseImage?()
        }
        grid.onUnsplash = { [weak self] in
            self?.presets.close()
            self?.onChooseUnsplash?()
        }
        grid.onDropImage = { [weak self] url in self?.onDropImage?(url) }
        grid.onFinish = { [weak self] finish, final in
            guard let self else { return }
            var b = backdrop
            b.backgroundFinish = finish
            final ? commit(b) : preview(b)
        }
        presets.show(content: grid, relativeTo: fillWell, edge: .below)
        presetGrid = grid
        // Opened from the keyboard (the options panel's focus is on the well): the ring goes on.
        if fillWell.showsKeyFocus { grid.focusSelected() }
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

/// Draws a backdrop fill into `r` of a view, as its chips show it: a gradient corner to corner,
/// a mesh, a colour, the desktop picture's or an image file's icon.
@MainActor
enum BackdropFillDrawing {
    static func draw(_ fill: Backdrop.Fill, in r: CGRect, radius: CGFloat, ctx: CGContext, view: NSView) {
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        switch fill {
        case .solid(let c):
            ctx.setFillColor(c.cgColor)
            ctx.fill(r)
        case .gradient(let kind, let a, let b):
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [a.cgColor, b.cgColor] as CFArray, locations: [0, 1]) {
                switch kind {
                case .vertical: ctx.drawLinearGradient(g, start: CGPoint(x: r.midX, y: r.maxY), end: CGPoint(x: r.midX, y: r.minY), options: [])
                case .diagonal: ctx.drawLinearGradient(g, start: CGPoint(x: r.minX, y: r.maxY), end: CGPoint(x: r.maxX, y: r.minY), options: [])
                case .radial:
                    let c = CGPoint(x: r.midX, y: r.midY)
                    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: hypot(r.width, r.height) / 2, options: [.drawsAfterEndLocation])
                }
            }
        case .mesh(let c):
            ctx.interpolationQuality = .high
            ctx.draw(BackdropRenderer.meshImage(c), in: r)
        case .builtin, .photo:
            if let thumb = BackgroundThumbnails.image(for: fill) {
                ctx.interpolationQuality = .high
                ctx.draw(thumb, in: BackdropRenderer.aspectFill(CGSize(width: thumb.width, height: thumb.height), in: r))
            } else {
                ctx.setFillColor(SLTheme.cgColor(SLTheme.controlFill, in: view))
                ctx.fill(r)
            }
        case .wallpaper, .image:
            ctx.setFillColor(SLTheme.cgColor(SLTheme.controlFill, in: view))
            ctx.fill(r)
            let side = min(r.width, r.height) - 6
            let icon: SLIcon = if case .wallpaper = fill { .pasteImage } else { .document }
            icon.draw(in: CGRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side), color: SLTheme.label, context: ctx)
        }
        ctx.restoreGState()
        // A hairline keeps light fills off a light panel.
        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil))
        ctx.setLineWidth(1)
        ctx.setStrokeColor(SLTheme.cgColor(SLTheme.separator, in: view))
        ctx.strokePath()
    }

    /// What VoiceOver and the tooltip call a fill.
    static func name(_ fill: Backdrop.Fill) -> String {
        if let i = Backdrop.gradientPresets.firstIndex(of: fill) { return gradientNames[i] }
        if let i = Backdrop.solidPresets.firstIndex(of: fill) { return solidNames[i] }
        switch fill {
        case .wallpaper: return "Desktop picture"
        case .image(let path): return "Image: " + (path as NSString).lastPathComponent
        case .builtin(let name): return BackgroundPicture.scene(name).title
        case .photo(let p): return p.credit?.text ?? "Photo: " + (p.name ?? "your picture")
        case .solid: return "Colour"
        case .mesh: return "Mesh gradient"
        case .gradient: return "Gradient"
        }
    }

    static let gradientNames = ["Coral", "Sonoma", "Monterey", "Big Sur", "Ventura", "Sky", "Mint", "Peach", "Lavender", "Lagoon", "Dusk", "Graphite"]
    static let solidNames = ["White", "Light Grey", "Paper", "Grey", "Dark Grey", "Black"]
}

/// A preset chip showing its fill; the one in use has an accent ring. Public for the Store Images
/// window's background row (Publish), which offers the same fills.
@MainActor
public final class BackdropSwatch: SLControl {
    public let fill: Backdrop.Fill
    let side: CGFloat
    public var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }

    public init(fill: Backdrop.Fill, side: CGFloat = 28) {
        self.fill = fill
        self.side = side
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        toolTip = BackdropFillDrawing.name(fill)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: NSSize { NSSize(width: side, height: side) }
    public override var accessibilityKind: NSAccessibility.Role? { .radioButton }
    public override func accessibilityLabel() -> String? { BackdropFillDrawing.name(fill) }
    public override func accessibilityValue() -> Any? { NSNumber(value: isSelected) }
    public override func isAccessibilitySelected() -> Bool { isSelected }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // Hovered, the chip lifts a little inside its ring's room.
        let grow: CGFloat = isHovered && !isSelected ? 0 : 1
        BackdropFillDrawing.draw(fill, in: bounds.insetBy(dx: 2 + grow, dy: 2 + grow), radius: 6, ctx: ctx, view: self)
        // The keyboard's focus: a wider halo in the focus colour, under the selection's line, so
        // a chip that is both shows both. Colours resolved in this view's appearance (a dynamic
        // colour's `.cgColor` ignores it).
        if showsKeyFocus {
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 6.5, cornerHeight: 6.5, transform: nil))
            ctx.setLineWidth(3)
            ctx.setStrokeColor(SLTheme.cgColor(SLTheme.focusRing, in: self))
            ctx.strokePath()
        }
        if isSelected {
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
            ctx.setLineWidth(1.5)
            ctx.setStrokeColor(SLTheme.cgColor(SLTheme.accent, in: self))
            ctx.strokePath()
        }
    }
}

/// The options' fill control: the fill in use in a small rounded well, and a chevron; it opens the
/// presets grid (`BackdropPresetGrid`).
@MainActor
final class BackdropFillWell: SLControl {
    var fill: Backdrop.Fill = Backdrop.default.fill {
        didSet {
            guard fill != oldValue else { return }
            toolTip = "Background: " + BackdropFillDrawing.name(fill)
            needsDisplay = true
        }
    }
    static let size = NSSize(width: 46, height: 24)

    /// An image file dropped on the well becomes the background.
    var onDropImage: ((URL) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        toolTip = "Background: " + BackdropFillDrawing.name(fill)
        registerForDraggedTypes([.fileURL])
    }

    private func droppedImage(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first { url in (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) == true }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { droppedImage(sender) == nil ? [] : .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedImage(sender) else { return false }
        onDropImage?(url)
        return true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { Self.size }
    override var accessibilityKind: NSAccessibility.Role? { .popUpButton }
    override func accessibilityLabel() -> String? { "Background" }
    override func accessibilityValue() -> Any? { BackdropFillDrawing.name(fill) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        (stateFill(idle: SLTheme.controlFill) ?? SLTheme.controlFill).setFill()
        path.fill()
        BackdropFillDrawing.draw(fill, in: CGRect(x: 3, y: 3, width: 26, height: bounds.height - 6), radius: 4, ctx: ctx, view: self)
        // The chevron: this opens a menu of fills.
        let c = CGPoint(x: bounds.maxX - 9, y: bounds.midY)
        ctx.setStrokeColor(SLTheme.cgColor(SLTheme.label, in: self))
        ctx.setLineWidth(1.4)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addLines(between: [CGPoint(x: c.x - 3, y: c.y + 1.5), CGPoint(x: c.x, y: c.y - 1.5), CGPoint(x: c.x + 3, y: c.y + 1.5)])
        ctx.strokePath()
        if showsKeyFocus { drawKeyFocusRing(path) }
    }
}

/// The backdrop's backgrounds, in a small grid under the fill well: twelve gradients (two rows of
/// six), six solid colours, six scenes drawn in code, then pictures (three equal tiles: the desktop
/// picture, Image File…, Unsplash…, the one in use ringed), and the finishes for whichever
/// background is in use, each chip showing it in that finish, its name beside the section's title
/// (the chip under the pointer or the keyboard, else the one in use), with its amount. Picking one applies it at once and keeps the grid open, so
/// backgrounds and finishes can be tried in turn. An image file dropped on it becomes the background.
/// Shown in an `SLPopover`, it takes the keyboard: the arrows move a focus ring about the grid,
/// Tab and ⇧Tab through the chips and tiles in turn, Return or Space picks; on the Amount
/// slider ← → move it (⌥ by 1, else by 5); Esc (the popover's) closes. VoiceOver reads it as a radio group of the presets, by name.
@MainActor
final class BackdropPresetGrid: NSView, SLPopoverKeyHandling {
    var onPick: ((Backdrop.Fill) -> Void)?
    var onChooseImage: (() -> Void)?
    var onUnsplash: (() -> Void)?
    /// A finish picked (nil: none), or its amount moved (`final` false while dragging).
    var onFinish: ((BackgroundFinish?, _ final: Bool) -> Void)?
    /// An image file dropped on the grid.
    var onDropImage: ((URL) -> Void)?
    static let columns = 6
    static let chip: CGFloat = 28
    static let gap: CGFloat = 4
    static let padding: CGFloat = 10
    /// Finish chips: four to a row, wider than tall, so each shows enough of its texture.
    static let finishColumns = 4

    let gradients = Backdrop.gradientPresets.map { BackdropSwatch(fill: $0, side: BackdropPresetGrid.chip) }
    let solids = Backdrop.solidPresets.map { BackdropSwatch(fill: $0, side: BackdropPresetGrid.chip) }
    let scenes = Backdrop.builtinPresets.map { BackdropSwatch(fill: $0, side: BackdropPresetGrid.chip) }
    let desktop = BackdropPictureTile(icon: .desktop, title: "Desktop", label: "Desktop picture", choice: true)
    let chooseImage = BackdropPictureTile(icon: .pasteImage, title: "Image", label: "Image File…", choice: false)
    let unsplash = BackdropPictureTile(icon: .globe, title: "Unsplash", label: "Unsplash…", choice: false)
    /// "Photo by … on Unsplash" while an Unsplash photo is the background; opens the photo's page.
    let credit = BackdropCreditLink()
    let finishes = ([nil] + BackgroundFinish.Kind.allCases).map { FinishSwatch(kind: $0) }
    let amount = SLSlider(range: 0...100)
    let amountValue = SLLabel("", style: .info)
    private let amountLabel = SLLabel("Amount", style: .small)
    private let titles = ["Gradients", "Colours", "Scenes", "Picture", "Finish"].map { SLLabel($0, style: .small) }
    /// The finish's name, right of the Finish title: the chip under the pointer or the keyboard,
    /// else the one in use.
    let finishName = SLLabel("", style: .small)
    private var hoveredFinish: FinishSwatch?
    var swatches: [BackdropSwatch] { gradients + solids + scenes }
    private(set) var backdrop: Backdrop

    init(selected: Backdrop) {
        backdrop = selected
        super.init(frame: .zero)
        for s in swatches {
            // The fill, not the swatch: a swatch holding a closure that holds it would never be freed.
            let fill = s.fill
            s.onPress = { [weak self] in
                self?.backdrop.fill = fill
                self?.select(fill)
                self?.onPick?(fill)
            }
            addSubview(s)
        }
        desktop.onPress = { [weak self] in
            let fill = Backdrop.Fill.wallpaper(blur: 0.5)
            self?.backdrop.fill = fill
            self?.select(fill)
            self?.onPick?(fill)
        }
        for f in finishes {
            let kind = f.kind
            f.onPress = { [weak self] in self?.pickFinish(kind) }
            f.onHover = { [weak self, weak f] on in
                guard let self else { return }
                if on { hoveredFinish = f } else if hoveredFinish === f { hoveredFinish = nil }
                showFinishName()
            }
            addSubview(f)
        }
        desktop.toolTip = "Use the desktop picture"
        chooseImage.toolTip = "Use an image file of your own, scaled to fill"
        chooseImage.onPress = { [weak self] in self?.onChooseImage?() }
        unsplash.toolTip = "Browse photos on Unsplash (connects to the internet)"
        unsplash.onPress = { [weak self] in self?.onUnsplash?() }
        amount.toolTip = "How strongly the finish shows"
        amount.onChange = { [weak self] v, final in
            guard let self, var f = backdrop.backgroundFinish else { return }
            f.amount = v.rounded()
            backdrop.backgroundFinish = f
            amountValue.text = "\(Int(f.amount))%"
            onFinish?(f, final)
        }
        amountValue.color = SLTheme.label
        amountValue.alignment = .right
        finishName.color = SLTheme.label
        finishName.alignment = .right
        credit.placeholder = "Or drop an image file here."
        [desktop, chooseImage, unsplash, credit, amount, amountValue, amountLabel, finishName].forEach(addSubview)
        titles.forEach(addSubview)
        registerForDraggedTypes([.fileURL])
        show(selected)
        setFrameSize(Self.size())
        layoutGrid()
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel("Background presets")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private static var gridWidth: CGFloat { CGFloat(columns) * chip + CGFloat(columns - 1) * gap }
    private static let titleHeight: CGFloat = 16
    private static var finishSize: CGSize {
        let w = ((gridWidth - CGFloat(finishColumns - 1) * gap) / CGFloat(finishColumns)).rounded(.down)
        return CGSize(width: w, height: (w * 0.68).rounded())
    }
    private static let creditHeight: CGFloat = 16
    private static let sliderHeight: CGFloat = 22
    /// The picture tiles: three to the row, as wide as two chips and their gap.
    static let tileHeight: CGFloat = 46
    private static var tileWidth: CGFloat { ((gridWidth - 2 * gap) / 3).rounded(.down) }

    static func size() -> NSSize {
        let rows = [Backdrop.gradientPresets.count, Backdrop.solidPresets.count, Backdrop.builtinPresets.count].map { ($0 + columns - 1) / columns }
        let chipRows = rows.reduce(0, +)
        let finishRows = (BackgroundFinish.Kind.allCases.count + 1 + finishColumns - 1) / finishColumns
        var height = 2 * padding + 5 * (titleHeight + 2) + CGFloat(chipRows) * chip + CGFloat(chipRows - rows.count) * gap + 4 * 8
        height += tileHeight + 4 + creditHeight + 8
        height += CGFloat(finishRows) * finishSize.height + CGFloat(finishRows - 1) * gap + 8 + sliderHeight
        return NSSize(width: gridWidth + 2 * padding, height: height)
    }

    override var intrinsicContentSize: NSSize { frame.size }

    private func layoutGrid() {
        var y = Self.padding
        func title(_ t: SLLabel) {
            t.frame = CGRect(x: Self.padding + 2, y: y, width: Self.gridWidth, height: Self.titleHeight)
            y += Self.titleHeight + 2
        }
        func section(_ t: SLLabel, _ chips: [BackdropSwatch]) {
            title(t)
            for (i, c) in chips.enumerated() {
                let row = i / Self.columns, col = i % Self.columns
                c.frame = CGRect(x: Self.padding + CGFloat(col) * (Self.chip + Self.gap), y: y + CGFloat(row) * (Self.chip + Self.gap),
                                 width: Self.chip, height: Self.chip)
            }
            let rows = (chips.count + Self.columns - 1) / Self.columns
            y += CGFloat(rows) * Self.chip + CGFloat(rows - 1) * Self.gap + 8
        }
        section(titles[0], gradients)
        section(titles[1], solids)
        section(titles[2], scenes)
        title(titles[3])
        // Three equal tiles, the last taking up any odd point so the row ends with the chips above.
        let tw = Self.tileWidth
        for (i, t) in [desktop, chooseImage, unsplash].enumerated() {
            let x = Self.padding + CGFloat(i) * (tw + Self.gap)
            t.frame = CGRect(x: x, y: y, width: i == 2 ? Self.padding + Self.gridWidth - x : tw, height: Self.tileHeight)
        }
        y += Self.tileHeight + 4
        credit.frame = CGRect(x: Self.padding + 2, y: y, width: Self.gridWidth - 2, height: Self.creditHeight)
        y += Self.creditHeight + 8
        finishName.frame = CGRect(x: Self.padding + Self.gridWidth / 2, y: y, width: Self.gridWidth / 2 - 2, height: Self.titleHeight)
        title(titles[4])
        let fs = Self.finishSize
        for (i, f) in finishes.enumerated() {
            let row = i / Self.finishColumns, col = i % Self.finishColumns
            f.frame = CGRect(x: Self.padding + CGFloat(col) * (fs.width + Self.gap), y: y + CGFloat(row) * (fs.height + Self.gap),
                             width: fs.width, height: fs.height)
        }
        let rows = (finishes.count + Self.finishColumns - 1) / Self.finishColumns
        y += CGFloat(rows) * fs.height + CGFloat(rows - 1) * Self.gap + 8
        let lw = ceil(amountLabel.intrinsicContentSize.width), vw: CGFloat = 40
        amountLabel.frame = CGRect(x: Self.padding + 2, y: y + (Self.sliderHeight - amountLabel.intrinsicContentSize.height) / 2,
                                   width: lw, height: amountLabel.intrinsicContentSize.height)
        amount.frame = CGRect(x: amountLabel.frame.maxX + 6, y: y, width: Self.gridWidth - lw - 8 - vw, height: Self.sliderHeight)
        amountValue.frame = CGRect(x: amount.frame.maxX + 2, y: y + (Self.sliderHeight - amountValue.intrinsicContentSize.height) / 2,
                                   width: vw, height: amountValue.intrinsicContentSize.height)
    }

    /// Rings `fill`'s chip, if it's a preset, or the picture tile it came from.
    func select(_ fill: Backdrop.Fill) {
        for s in swatches { s.isSelected = s.fill == fill }
        let source: BackdropPictureTile? = switch fill {
        case .wallpaper: desktop
        case .image: chooseImage
        case .photo(let p): p.credit?.source == "unsplash" ? unsplash : chooseImage
        default: nil
        }
        for t in [desktop, chooseImage, unsplash] { t.isSelected = t === source }
    }

    /// The name beside Finish: the chip under the pointer, else the keyboard's, else the one in use.
    private func showFinishName() {
        let focusedFinish = focused.flatMap { focusOrder[$0] as? FinishSwatch }
        let chip = hoveredFinish ?? focusedFinish ?? finishes.first(where: \.isSelected)
        finishName.text = chip?.title ?? ""
        finishName.color = chip?.isSelected == true ? SLTheme.label : SLTheme.info
    }

    /// Shows `b`: its fill's chip ringed, its finish's too, the finish chips showing its
    /// background, the amount, and the photo's credit.
    func show(_ b: Backdrop) {
        let backgroundChanged = b.fill != backdrop.fill || finishes.contains { $0.image == nil }
        backdrop = b
        select(b.fill)
        let current = b.backgroundFinish?.isVisible == true ? b.backgroundFinish?.kind : nil
        for f in finishes { f.isSelected = f.kind == current }
        if backgroundChanged { FinishSwatch.render(finishes, background: b.fill) }
        amount.isEnabled = current != nil
        amount.value = b.backgroundFinish?.amount ?? 0
        amountValue.text = current == nil ? "" : "\(Int((b.backgroundFinish?.amount ?? 0).rounded()))%"
        if case .photo(let p) = b.fill, let c = p.credit { credit.show(c) } else { credit.show(nil) }
        showFinishName()
    }

    private func pickFinish(_ kind: BackgroundFinish.Kind?) {
        let f = kind.map { k in BackgroundFinish(k, amount: backdrop.backgroundFinish?.kind == k ? backdrop.backgroundFinish?.amount : nil) }
        var b = backdrop
        b.backgroundFinish = f
        show(b)
        onFinish?(f, true)
    }

    // MARK: Drop

    private func droppedImage(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return urls?.first { url in (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) == true }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { droppedImage(sender) == nil ? [] : .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = droppedImage(sender) else { return false }
        onDropImage?(url)
        return true
    }

    // MARK: Keyboard

    /// What the keyboard moves through, in reading order: the chips, the three picture tiles, the
    /// finishes, the Amount slider.
    var focusOrder: [SLControl] { swatches + [desktop, chooseImage, unsplash] + finishes + [amount] }
    /// The place in `focusOrder` with the focus ring (nil: none yet).
    private(set) var focused: Int?

    /// The grid's rows, as places in `focusOrder`: two of gradients, one of colours, one of
    /// scenes, the three picture tiles, the finishes four to a row, then the Amount slider.
    static var rows: [[Int]] {
        var rows: [[Int]] = [], start = 0
        for count in [Backdrop.gradientPresets.count, Backdrop.solidPresets.count, Backdrop.builtinPresets.count] {
            for r in stride(from: 0, to: count, by: columns) { rows.append(Array(start + r ..< start + min(r + columns, count))) }
            start += count
        }
        rows.append([start, start + 1, start + 2])
        start += 3
        let finishCount = BackgroundFinish.Kind.allCases.count + 1
        for r in stride(from: 0, to: finishCount, by: finishColumns) { rows.append(Array(start + r ..< start + min(r + finishColumns, finishCount))) }
        rows.append([start + finishCount])
        return rows
    }

    enum Move { case left, right, up, down, next, previous }

    /// Where `move` takes the focus from `place` (nil: none yet, which starts at `home`).
    /// ← → step through the reading order (on past a row's end), stopping at the grid's ends;
    /// ↑ ↓ keep the column (the nearest in a shorter row), stopping at the top and bottom rows;
    /// Tab and ⇧Tab step through the reading order, round from the end to the start.
    static func place(after move: Move, from place: Int?, home: Int) -> Int {
        let rows = rows, count = rows.reduce(0) { $0 + $1.count }
        guard let place, let row = rows.firstIndex(where: { $0.contains(place) }) else { return home }
        let column = place - rows[row][0]
        switch move {
        case .left: return max(place - 1, 0)
        case .right: return min(place + 1, count - 1)
        case .previous: return (place - 1 + count) % count
        case .next: return (place + 1) % count
        case .up, .down:
            let r = move == .up ? max(row - 1, 0) : min(row + 1, rows.count - 1)
            return rows[r][min(column, rows[r].count - 1)]
        }
    }

    /// Puts the focus ring on the chip in use (or the first): the grid was opened from the keyboard.
    func focusSelected() { setFocus(home) }

    private var home: Int { focusOrder.firstIndex { ($0 as? BackdropSwatch)?.isSelected == true || $0 === desktop && desktop.isSelected } ?? 0 }

    private func setFocus(_ i: Int) {
        focused = i
        for (k, c) in focusOrder.enumerated() { c.showsKeyFocus = k == i }
        showFinishName()
        // VoiceOver follows the ring.
        NSAccessibility.post(element: focusOrder[i], notification: .focusedUIElementChanged)
    }

    func popoverKeyDown(_ event: NSEvent) -> Bool {
        // On the Amount slider (with a finish), ← and → move it: by 5, or by 1 with ⌥.
        if let focused, focusOrder[focused] === amount, amount.isEnabled, event.keyCode == 123 || event.keyCode == 124 {
            let step: Double = event.modifierFlags.contains(.option) ? 1 : 5, v = amount.value / step
            // To the next step in that direction (from 97, ← gives 95 and → 100).
            let target = event.keyCode == 123 ? ((v - 0.001).rounded(.up) - 1) * step : ((v + 0.001).rounded(.down) + 1) * step
            amount.setValueFromUser(target, final: true)
            return true
        }
        let move: Move
        switch event.keyCode {
        case 123: move = .left
        case 124: move = .right
        case 126: move = .up
        case 125: move = .down
        case 48: move = event.modifierFlags.contains(.shift) ? .previous : .next   // Tab, ⇧Tab
        case 36, 76, 49:                                                            // Return, Enter, Space
            guard let focused else { return false }
            focusOrder[focused].performPress()
            return true
        default:
            return false
        }
        setFocus(Self.place(after: move, from: focused, home: home))
        return true
    }
}

/// Small pictures of the scenes and photos for chips and the fill well: drawn or read once, kept.
@MainActor
enum BackgroundThumbnails {
    private static var images: [String: CGImage] = [:]
    /// Photos that couldn't be read: not tried again on every redraw.
    private static var missing: Set<String> = []

    static func image(for fill: Backdrop.Fill) -> CGImage? {
        switch fill {
        case .builtin(let name):
            let scene = BackgroundPicture.scene(name)
            return BackgroundPicture.scenery(scene, width: 96, height: 64)
        case .photo(let p):
            if let hit = images[p.id] { return hit }
            guard !missing.contains(p.id) else { return nil }
            guard let image = BackgroundStore.standard.load(p, maxSide: 96) else { missing.insert(p.id); return nil }
            images[p.id] = image
            return image
        default:
            return nil
        }
    }
}
