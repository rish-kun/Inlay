import AppKit
import Imaging
import Layouts
import SnaplineUI

/// The Compare window's options, down its right side, as New Layout's: the mode as tiles, then
/// the options; ones that don't apply to the mode dim rather than go, so nothing below moves.
/// The size and what changed, then Copy, Save and Edit, at the bottom.
@MainActor
final class CompareSidebar: NSView {
    var onChange: (((inout CompareOptions) -> Void) -> Void)?
    var onSwap: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    var onSaveGIF: (() -> Void)?
    var onEdit: (() -> Void)?

    static let width: CGFloat = LayoutSidebar.width
    static let inset: CGFloat = LayoutSidebar.inset
    static let minHeight: CGFloat = 600
    static let modes = CompareMode.allCases
    static let alignments: [DiffAlignment] = [.topLeft, .center, .scale]

    private(set) var options: CompareOptions
    let picker: LayoutKindPicker
    let labels = SLCheckbox(title: "Before and After", isOn: true)
    let align = SLDropdown(options: ["Top Left", "Centre", "Scale to Match"])
    let threshold = SLSlider(range: 0...128)
    let opacity = SLSlider(range: 0...1)
    let swapButton = SLButton(title: "Swap Before and After")
    let gifButton = SLButton(title: "Save Sweep GIF…")
    let copyButton = SLButton(title: "Copy")
    let saveButton = SLButton(title: "Save…")
    let editButton = SLButton(title: "Edit", style: .primary)
    let sizeReadout = SLLabel("", style: .info)
    let changesReadout = SLLabel("", style: .info)

    private let modeLabel = SLLabel("Mode", style: .small)
    private lazy var rows: [(label: SLLabel, control: NSView, value: SLLabel?)] = [
        (SLLabel("Labels", style: .small), labels, nil),
        (SLLabel("Align", style: .small), align, nil),
        (SLLabel("Threshold", style: .small), threshold, SLLabel("", style: .info)),
        (SLLabel("Opacity", style: .small), opacity, SLLabel("", style: .info)),
    ]

    init(options: CompareOptions) {
        self.options = options
        picker = LayoutKindPicker(choices: Self.modes.map { .init(title: $0.title, glyph: Self.glyph(for: $0)) },
                                  selected: Self.modes.firstIndex(of: options.mode) ?? 0, name: "Mode")
        super.init(frame: .zero)
        modeLabel.color = SLTheme.info
        picker.onChange = { [weak self] i in self?.onChange? { $0.mode = Self.modes[i] } }
        labels.onChange = { [weak self] on in self?.onChange? { $0.labels = on } }
        align.onChange = { [weak self] i in self?.onChange? { $0.diff.alignment = Self.alignments[i] } }
        threshold.onChange = { [weak self] v, _ in self?.onChange? { $0.diff.threshold = Int(v.rounded()) } }
        opacity.onChange = { [weak self] v, _ in self?.onChange? { $0.opacity = (v * 100).rounded() / 100 } }
        threshold.setAccessibilityLabel("Threshold")
        opacity.setAccessibilityLabel("Opacity")
        swapButton.onPress = { [weak self] in self?.onSwap?() }
        gifButton.onPress = { [weak self] in self?.onSaveGIF?() }
        copyButton.onPress = { [weak self] in self?.onCopy?() }
        saveButton.onPress = { [weak self] in self?.onSave?() }
        editButton.onPress = { [weak self] in self?.onEdit?() }
        editButton.toolTip = "Open the picture in the editor, for a backdrop and annotations (Return)"
        gifButton.toolTip = "The divider sweeping across and back, as a looping GIF"
        threshold.toolTip = "How much a pixel must change to count. Raise it to ignore antialiasing and colour noise."
        for v in [sizeReadout, changesReadout] { v.alignment = .left }
        let views: [NSView] = [modeLabel, picker, swapButton, gifButton, copyButton, saveButton, editButton, sizeReadout, changesReadout]
            + rows.flatMap { [$0.label, $0.control] + ($0.value.map { [$0] } ?? []) }
        views.forEach(addSubview)
        for r in rows { r.value?.color = SLTheme.label }
        configure(options)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Shows `o` in the controls.
    func configure(_ o: CompareOptions) {
        options = o
        picker.select(Self.modes.firstIndex(of: o.mode) ?? 0, fromUser: false)
        labels.isOn = o.labels
        align.select(Self.alignments.firstIndex(of: o.diff.alignment) ?? 0, fromUser: false)
        threshold.value = Double(o.diff.threshold)
        opacity.value = o.opacity
        rows[2].value?.text = "\(o.diff.threshold)"
        rows[3].value?.text = "\(Int((o.opacity * 100).rounded()))%"
        // What doesn't apply dims; it keeps its place.
        let applies = [o.mode != .difference, true, o.mode == .difference, o.mode == .onion]
        for (r, on) in zip(rows, applies) {
            r.label.color = on ? nil : SLTheme.info.withAlphaComponent(0.5)
            r.value?.color = on ? SLTheme.label : SLTheme.info.withAlphaComponent(0.5)
            (r.control as? SLControl)?.isEnabled = on
        }
        gifButton.isEnabled = o.mode == .slider
        needsLayout = true
    }

    func setReadout(_ size: String, _ changes: String) {
        sizeReadout.text = size
        changesReadout.text = changes
        changesReadout.setAccessibilityLabel(changes)
    }

    /// While a full-size picture is being made, the actions wait.
    func setBusy(_ busy: Bool) {
        for b in [copyButton, saveButton, editButton] { b.isEnabled = !busy }
        gifButton.isEnabled = !busy && options.mode == .slider
    }

    override func layout() {
        super.layout()
        let x0 = Self.inset, w = bounds.width - 2 * Self.inset
        var y: CGFloat = 52
        func put(_ v: NSView, _ h: CGFloat, x: CGFloat = x0, width: CGFloat? = nil) {
            v.frame = CGRect(x: x, y: y, width: width ?? w, height: h)
        }
        put(modeLabel, 16)
        y += 22
        put(picker, LayoutKindPicker.height(rows: picker.rows))
        y += picker.frame.height + 18
        let labelW: CGFloat = 70, valueW: CGFloat = 36
        for r in rows {
            put(r.label, 16, width: labelW)
            r.label.frame.origin.y = y + 6
            if let value = r.value {
                put(r.control, 28, x: x0 + labelW, width: w - labelW - valueW)
                put(value, 16, x: x0 + w - valueW + 4, width: valueW - 4)
                value.frame.origin.y = y + 6
            } else if r.control === align {
                put(r.control, 26, x: x0 + labelW, width: min(150, w - labelW))
                r.control.frame.origin.y = y + 1
            } else {
                put(r.control, 22, x: x0 + labelW, width: w - labelW)
                r.control.frame.origin.y = y + 3
            }
            y += 30
        }
        y += 12
        for b in [swapButton, gifButton] {
            let bw = max(b.intrinsicContentSize.width, 84)
            put(b, 28, width: bw)
            y += 36
        }

        // The footer: the size and what changed, then Copy, Save and Edit, at the bottom.
        let buttons = bounds.height - Self.inset - 28
        let ew = max(editButton.intrinsicContentSize.width, 84)
        editButton.frame = CGRect(x: x0 + w - ew, y: buttons, width: ew, height: 28)
        let sw = saveButton.intrinsicContentSize.width, cw = copyButton.intrinsicContentSize.width
        saveButton.frame = CGRect(x: editButton.frame.minX - 8 - sw, y: buttons, width: sw, height: 28)
        copyButton.frame = CGRect(x: saveButton.frame.minX - 8 - cw, y: buttons, width: cw, height: 28)
        changesReadout.frame = CGRect(x: x0, y: buttons - 26, width: w, height: 16)
        sizeReadout.frame = CGRect(x: x0, y: buttons - 46, width: w, height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        // A hairline between the preview and the options.
        SLTheme.separator.setFill()
        let scale = window?.backingScaleFactor ?? 2
        NSRect(x: 0, y: 0, width: 1 / scale, height: bounds.height).fill()
    }

    // MARK: Glyphs

    /// The mode tiles' pictures, in a 34×24 box (y-up), in the layout tiles' drawing style:
    /// boxes for images, a line for the divider, a dashed ring for a change.
    static func glyph(for mode: CompareMode) -> @MainActor (CGContext, CGRect, CGColor) -> Void {
        { ctx, b, ink in
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, alpha: CGFloat = 0.85) {
                let r = CGRect(x: b.minX + x, y: b.maxY - y - h, width: w, height: h)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 2, cornerHeight: 2, transform: nil))
                ctx.setFillColor(ink.copy(alpha: alpha) ?? ink)
                ctx.fillPath()
            }
            switch mode {
            case .side:
                box(1, 5, 15, 14); box(18, 5, 15, 14, alpha: 0.45)
            case .stacked:
                box(9, 0, 16, 11); box(9, 13, 16, 11, alpha: 0.45)
            case .slider:
                box(5, 2, 12, 20); box(17, 2, 12, 20, alpha: 0.45)
                ctx.setFillColor(ink)
                ctx.fill(CGRect(x: b.minX + 16.25, y: b.minY, width: 1.5, height: 24))
                ctx.fillEllipse(in: CGRect(x: b.minX + 13.5, y: b.midY - 3.5, width: 7, height: 7))
            case .difference:
                box(5, 2, 24, 20, alpha: 0.3)
                let ring = CGRect(x: b.minX + 14, y: b.maxY - 15 - 8, width: 12, height: 8)
                ctx.setFillColor(ink.copy(alpha: 0.85) ?? ink)
                ctx.fill(ring.insetBy(dx: 2.5, dy: 2.5))
                ctx.addPath(CGPath(roundedRect: ring, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
                ctx.setStrokeColor(ink)
                ctx.setLineWidth(1.25)
                ctx.strokePath()
            case .onion:
                box(4, 2, 18, 15, alpha: 0.85); box(12, 7, 18, 15, alpha: 0.4)
            }
        }
    }
}
