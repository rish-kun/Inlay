import AppKit
import Annotations

/// Shottr's 48 pt bottom bar: colour, size, and per-tool line/fill options.
@MainActor
final class OptionsBar: NSView {
    static let height: CGFloat = 48
    var onStyleChange: ((AnnotationStyle) -> Void)?

    private(set) var style = AnnotationStyle.default
    private let colorButton = NSButton()
    private let sizeSlider = NSSlider(value: 2, minValue: 0, maxValue: 7, target: nil, action: nil)
    private let lineStyle = NSSegmentedControl()
    private let fill = NSSegmentedControl()
    private var popover: NSPopover?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let separator = NSBox()
        separator.boxType = .separator

        colorButton.isBordered = false
        colorButton.toolTip = "Colour"
        colorButton.target = self
        colorButton.action = #selector(showPalette)
        colorButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        colorButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        sizeSlider.numberOfTickMarks = 8
        sizeSlider.allowsTickMarkValuesOnly = true
        sizeSlider.toolTip = "Size"
        sizeSlider.target = self
        sizeSlider.action = #selector(sizeChanged)
        sizeSlider.widthAnchor.constraint(equalToConstant: 140).isActive = true

        configureSegments(lineStyle, symbols: [("line.diagonal", "Solid"), ("ellipsis", "Dashed")], action: #selector(lineChanged))
        configureSegments(fill, symbols: [("square", "No fill"), ("square.lefthalf.filled", "Translucent fill"), ("square.fill", "Opaque fill")],
                          action: #selector(fillChanged))

        let stack = NSStackView(views: [colorButton, sizeSlider, lineStyle, fill])
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        configure(tool: .arrow, style: style)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func configureSegments(_ c: NSSegmentedControl, symbols: [(String, String)], action: Selector) {
        c.segmentCount = symbols.count
        c.trackingMode = .selectOne
        for (i, (s, tip)) in symbols.enumerated() {
            c.setImage(NSImage(systemSymbolName: s, accessibilityDescription: tip), forSegment: i)
            c.setToolTip(tip, forSegment: i)
        }
        c.target = self
        c.action = action
    }

    func configure(tool: Tool, style: AnnotationStyle) {
        self.style = style
        colorButton.image = Self.swatchImage(style.color)
        sizeSlider.integerValue = style.sizeStep
        lineStyle.selectedSegment = style.line == .solid ? 0 : 1
        fill.selectedSegment = [FillMode.none, .translucent, .opaque].firstIndex(of: style.fill) ?? 0
        lineStyle.isHidden = !tool.showsLineStyle
        fill.isHidden = !tool.showsFill
        let usesStyle = tool != .crop
        colorButton.isHidden = !usesStyle
        sizeSlider.isHidden = !usesStyle
    }

    private func changed(_ s: AnnotationStyle) {
        style = s
        colorButton.image = Self.swatchImage(s.color)
        onStyleChange?(s)
    }

    @objc private func sizeChanged() { var s = style; s.sizeStep = sizeSlider.integerValue; changed(s) }
    @objc private func lineChanged() { var s = style; s.line = lineStyle.selectedSegment == 0 ? .solid : .dashed; changed(s) }
    @objc private func fillChanged() { var s = style; s.fill = [FillMode.none, .translucent, .opaque][fill.selectedSegment]; changed(s) }

    @objc private func showPalette() {
        let vc = NSViewController()
        let buttons = RGBAColor.palette.enumerated().map { i, c -> NSButton in
            let b = NSButton(image: Self.swatchImage(c), target: self, action: #selector(pickColor(_:)))
            b.isBordered = false
            b.tag = i
            return b
        }
        let stack = NSStackView(views: buttons)
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        vc.view = stack
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient
        p.show(relativeTo: colorButton.bounds, of: colorButton, preferredEdge: .maxY)
        popover = p
    }

    @objc private func pickColor(_ sender: NSButton) {
        var s = style
        s.color = RGBAColor.palette[sender.tag]
        changed(s)
        popover?.close()
        popover = nil
    }

    static func swatchImage(_ c: RGBAColor) -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            NSColor(cgColor: c.cgColor)?.setFill()
            let path = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1))
            path.fill()
            NSColor.separatorColor.setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
    }
}
