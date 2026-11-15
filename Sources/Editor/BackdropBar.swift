import AppKit
import Annotations
import SnaplineUI

/// The Backdrop tool's bottom panel (Shottr's backdrop view). Top row: fill presets,
/// gradient type, randomize, reverse, remove. Bottom row: padding, shadow, inset and the two
/// corner radii, plus the aspect. Slider drags preview live; a release commits.
@MainActor
final class BackdropBar: NSView {
    static let height: CGFloat = 92
    /// `final` is false while a slider is being dragged (preview only).
    var onChange: ((Backdrop, _ final: Bool) -> Void)?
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

    override init(frame: NSRect) {
        super.init(frame: frame)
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

        let presetRow = NSStackView(views: swatches)
        presetRow.spacing = 6
        let top = NSStackView(views: [presetRow, kind, randomize, reverse, remove])
        top.spacing = 12
        top.setCustomSpacing(18, after: presetRow)
        func labelled(_ title: String, _ control: NSView) -> NSView {
            let l = SLLabel(title, style: .small)
            let s = NSStackView(views: [l, control])
            s.spacing = 6
            return s
        }
        for s in [padding, shadowSlider, inset, outer, inner] { s.widthAnchor.constraint(equalToConstant: 96).isActive = true }
        let bottom = NSStackView(views: [labelled("Padding", padding), labelled("Shadow", shadowSlider), labelled("Inset", inset),
                                         labelled("Corners", outer), labelled("Image corners", inner), labelled("Aspect", aspect)])
        bottom.spacing = 18
        let column = NSStackView(views: [top, bottom])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        let separator = SLSeparator()
        for v in [separator, column] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            column.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        configure(backdrop)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        SLTheme.barBackground.setFill()
        bounds.fill()
    }

    /// Shows `b` in the controls without reporting a change.
    func configure(_ b: Backdrop) {
        backdrop = b
        padding.value = b.padding
        shadowSlider.value = b.shadow
        inset.value = b.inset
        outer.value = b.outerRadius
        inner.value = b.innerRadius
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
        onChange?(b, false)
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
