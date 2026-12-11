import AppKit
import Annotations
import Editor
import SnaplineUI

/// The Store Images window's options, down its right side: the size, the selected screenshot's
/// words and the words' style, the frame, the background, the brand, then Export All. Built like
/// the layout window's sidebar: small grey section labels, rows of label and control.
@MainActor
final class StoreSidebar: NSView {
    var onTemplate: ((StoreTemplate, _ final: Bool) -> Void)?
    var onWords: ((String, String) -> Void)?
    var onBrand: ((BrandKit) -> Void)?
    var keepLogo: ((URL) -> String?)?
    var onExport: (() -> Void)?

    static let width: CGFloat = 288
    static let inset: CGFloat = 20
    static let minHeight: CGFloat = 700

    private(set) var template: StoreTemplate
    private(set) var brand: BrandKit
    /// What the user set here, which the brand kit then leaves alone.
    private(set) var explicit: Set<String> = []

    let size = SLDropdown(options: StorePreset.all.map(\.title) + ["Custom"])
    let customW = SLTextField("", placeholder: "Width")
    let customH = SLTextField("", placeholder: "Height")
    let headline = SLTextField("", placeholder: "Headline")
    let subline = SLTextField("", placeholder: "Subline")
    let position = SLDropdown(options: ["Words above", "Words below"])
    let align = SLDropdown(options: ["Left", "Centre", "Right"])
    let weight = SLDropdown(options: ["Regular", "Medium", "Semibold", "Bold", "Heavy"])
    let textSize = SLSlider(range: 0.045...0.11)
    let device = SLDropdown(options: ["Auto", "No device", "Phone", "Tablet", "Laptop", "Display", "Browser"])
    let finish = SLDropdown(options: ["Light", "Dark"])
    let useBrand = SLCheckbox(title: "Use brand kit")
    let editBrand = SLButton(title: "Edit…")
    let readout = SLLabel("", style: .info)
    let export = SLButton(title: "Export All…", style: .primary)
    private var colorChips: [StoreColorChip] = []
    private var swatches: [BackdropSwatch] = []
    private let brandPopover = SLPopover()
    private var labels: [String: SLLabel] = [:]

    static let fills: [Backdrop.Fill] = Backdrop.gradientPresets + Backdrop.solidPresets + Backdrop.builtinPresets

    init(template: StoreTemplate, brand: BrandKit) {
        self.template = template
        self.brand = brand
        super.init(frame: .zero)
        for name in ["Size", "Words", "Style", "Frame", "Background", "Brand"] {
            let l = SLLabel(name, style: .small)
            l.color = SLTheme.info
            labels[name] = l
            addSubview(l)
        }
        size.onChange = { [weak self] i in self?.pickSize(i) }
        customW.onCommit = { [weak self] _ in self?.commitCustom() }
        customH.onCommit = { [weak self] _ in self?.commitCustom() }
        headline.onChange = { [weak self] _ in self?.wordsChanged() }
        subline.onChange = { [weak self] _ in self?.wordsChanged() }
        position.onChange = { [weak self] i in self?.change("position") { $0.position = i == 0 ? .top : .bottom } }
        align.onChange = { [weak self] i in self?.change("align") { $0.align = PublishText.Align.allCases[i] } }
        weight.onChange = { [weak self] i in self?.change("weight") { $0.weight = PublishText.Weight.allCases[i] } }
        textSize.onChange = { [weak self] v, final in self?.change(nil, final: final) { $0.captionScale = v } }
        device.onChange = { [weak self] i in self?.change(nil) { $0.device = StoreTemplate.Device.allCases[i] } }
        finish.onChange = { [weak self] i in self?.change(nil) { $0.darkDevice = i == 1 } }
        useBrand.onChange = { [weak self] on in self?.change(nil) { $0.brand = on } }
        editBrand.onPress = { [weak self] in self?.showBrandEditor() }
        export.onPress = { [weak self] in self?.onExport?() }
        readout.alignment = .left
        textSize.toolTip = "Headline size"
        textSize.setAccessibilityLabel("Headline size")
        swatches = Self.fills.map { fill in
            let s = BackdropSwatch(fill: fill, side: 26)
            s.onPress = { [weak self] in self?.change("background") { $0.background = Backdrop(fill: fill) } }
            return s
        }
        [size, customW, customH, headline, subline, position, align, weight, textSize, device, finish, useBrand, editBrand, readout, export]
            .forEach(addSubview)
        swatches.forEach(addSubview)
        rebuildColorChips()
        configure(template)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    // MARK: Showing

    func configure(_ t: StoreTemplate) {
        template = t
        let presetIndex = StorePreset.all.firstIndex { $0.width == t.width && $0.height == t.height }
        size.select(presetIndex ?? StorePreset.all.count, fromUser: false)
        customW.stringValue = "\(t.width)"
        customH.stringValue = "\(t.height)"
        position.select(t.position == .top ? 0 : 1, fromUser: false)
        align.select(PublishText.Align.allCases.firstIndex(of: t.align) ?? 1, fromUser: false)
        weight.select(PublishText.Weight.allCases.firstIndex(of: t.weight) ?? 3, fromUser: false)
        textSize.value = t.captionScale ?? (Double(t.height) > Double(t.width) * 1.15 ? 0.074 * Double(t.width) / Double(min(t.width, t.height)) : 0.072)
        device.select(StoreTemplate.Device.allCases.firstIndex(of: t.device) ?? 0, fromUser: false)
        finish.select(t.darkDevice ? 1 : 0, fromUser: false)
        useBrand.isOn = t.brand
        for s in swatches { s.isSelected = t.background?.fill == s.fill }
        for c in colorChips { c.isSelected = c.color == t.captionColor }
        needsLayout = true
    }

    func showWords(caption: String, subcaption: String, enabled: Bool) {
        if headline.stringValue != caption { headline.stringValue = caption }
        if subline.stringValue != subcaption { subline.stringValue = subcaption }
        headline.alphaValue = enabled ? 1 : 0.5
        subline.alphaValue = enabled ? 1 : 0.5
    }

    func setExport(enabled: Bool) { export.isEnabled = enabled }

    func closePopovers() { brandPopover.close() }

    // MARK: Changes

    private func change(_ key: String?, final: Bool = true, _ edit: (inout StoreTemplate) -> Void) {
        edit(&template)
        if let key { explicit.insert(key) }
        configure(template)
        onTemplate?(template, final)
    }

    private func wordsChanged() { onWords?(headline.stringValue, subline.stringValue) }

    private func pickSize(_ i: Int) {
        guard StorePreset.all.indices.contains(i) else { needsLayout = true; return }
        let p = StorePreset.all[i]
        change(nil) { $0.width = p.width; $0.height = p.height; $0.captionScale = nil }
    }

    private func commitCustom() {
        guard let w = Int(customW.stringValue), let h = Int(customH.stringValue), (200...8000).contains(w), (200...8000).contains(h) else {
            customW.stringValue = "\(template.width)"
            customH.stringValue = "\(template.height)"
            return
        }
        change(nil) { $0.width = w; $0.height = h }
    }

    /// The words' colour chips: Auto, white, near-black, then the brand's colours.
    private func rebuildColorChips() {
        colorChips.forEach { $0.removeFromSuperview() }
        let colors: [RGBAColor?] = [nil, RGBAColor(r: 1, g: 1, b: 1, a: 1), RGBAColor(r: 0.067, g: 0.067, b: 0.078, a: 1)] + brand.colors.prefix(4).map { $0 }
        colorChips = colors.map { c in
            let chip = StoreColorChip(color: c)
            chip.onPress = { [weak self] in self?.change("color") { $0.captionColor = c } }
            return chip
        }
        colorChips.forEach(addSubview)
        for c in colorChips { c.isSelected = c.color == template.captionColor }
        needsLayout = true
    }

    // MARK: Brand kit

    func showBrandEditor() {
        if brandPopover.isShown { brandPopover.close(); return }
        let panel = BrandEditorPanel(kit: brand)
        panel.onChange = { [weak self] kit in
            guard let self else { return }
            brand = kit
            rebuildColorChips()
            onBrand?(kit)
        }
        panel.chooseLogo = { [weak self] done in
            guard let self, let window else { return }
            let open = NSOpenPanel()
            open.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .svg, .pdf, .image]
            open.message = "Choose your logo. A PNG with a transparent background works best."
            open.beginSheetModal(for: window) { [weak self] r in
                MainActor.assumeIsolated {
                    guard r == .OK, let url = open.url else { return }
                    done(self?.keepLogo?(url))
                }
            }
        }
        brandPopover.show(content: panel, relativeTo: editBrand, edge: .below)
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let p = Self.inset, w = bounds.width - 2 * p, h = SLTheme.controlHeight
        var y: CGFloat = 52
        func label(_ name: String) {
            labels[name]?.frame = CGRect(x: p, y: y, width: w, height: 16)
            y += 22
        }
        func row(_ v: NSView, height: CGFloat = h) {
            v.frame = CGRect(x: p, y: y, width: w, height: height)
            y += height + 8
        }
        func pair(_ a: NSView, _ b: NSView) {
            let half = (w - 8) / 2
            a.frame = CGRect(x: p, y: y, width: half, height: h)
            b.frame = CGRect(x: p + half + 8, y: y, width: half, height: h)
            y += h + 8
        }
        label("Size")
        row(size)
        let custom = !StorePreset.all.indices.contains(size.selectedIndex)
        customW.isHidden = !custom
        customH.isHidden = !custom
        if custom { pair(customW, customH) }
        y += 10
        label("Words")
        row(headline)
        row(subline)
        y += 10
        label("Style")
        pair(position, align)
        pair(weight, textSize)
        let chip: CGFloat = 22
        for (i, c) in colorChips.enumerated() { c.frame = CGRect(x: p + CGFloat(i) * (chip + 8), y: y, width: chip, height: chip) }
        y += chip + 16
        label("Frame")
        pair(device, finish)
        y += 10
        label("Background")
        let side: CGFloat = 26, perRow = 8
        let gap = (w - CGFloat(perRow) * side) / CGFloat(perRow - 1)
        for (i, s) in swatches.enumerated() {
            s.frame = CGRect(x: p + CGFloat(i % perRow) * (side + gap), y: y + CGFloat(i / perRow) * (side + 6), width: side, height: side)
        }
        y += CGFloat((swatches.count + perRow - 1) / perRow) * (side + 6) + 12
        label("Brand")
        let ew = max(editBrand.intrinsicContentSize.width, 64)
        useBrand.frame = CGRect(x: p, y: y, width: w - ew - 8, height: h)
        editBrand.frame = CGRect(x: p + w - ew, y: y, width: ew, height: h)
        let bottom = bounds.height - p
        let xw = max(export.intrinsicContentSize.width, 112)
        export.frame = CGRect(x: p + w - xw, y: bottom - h, width: xw, height: h)
        // The size and count on their own line above, so a long readout never runs under the button.
        readout.frame = CGRect(x: p, y: bottom - h - 26, width: w, height: 16)
    }

    override func draw(_ dirtyRect: NSRect) {
        SLTheme.windowBackground.setFill()
        bounds.fill()
    }
}

/// A round chip for the words' colour; Auto is drawn half white, half black.
@MainActor
final class StoreColorChip: SLControl {
    let color: RGBAColor?
    var isSelected = false { didSet { needsDisplay = true } }

    init(color: RGBAColor?) {
        self.color = color
        super.init(frame: .zero)
        toolTip = color == nil ? "Automatic: white or black, whichever reads on the background" : nil
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var accessibilityKind: NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? {
        guard let c = color else { return "Automatic colour" }
        return String(format: "Colour #%02X%02X%02X", Int(c.r * 255), Int(c.g * 255), Int(c.b * 255))
    }
    override func accessibilityValue() -> Any? { NSNumber(value: isSelected) }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 3, dy: 3)
        let circle = NSBezierPath(ovalIn: r)
        if let c = color {
            NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a).setFill()
            circle.fill()
        } else {
            NSColor.white.setFill()
            circle.fill()
            NSGraphicsContext.saveGraphicsState()
            circle.addClip()
            NSColor(white: 0.07, alpha: 1).setFill()
            let half = NSBezierPath()
            half.move(to: NSPoint(x: r.maxX, y: r.minY)); half.line(to: NSPoint(x: r.maxX, y: r.maxY)); half.line(to: NSPoint(x: r.minX, y: r.maxY))
            half.close()
            half.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        SLTheme.surfaceHairline.setStroke()
        circle.lineWidth = 1
        circle.stroke()
        if isSelected {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            SLTheme.accent.setStroke()
            ring.stroke()
        } else if isHovered {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1
            SLTheme.toolbarDivider.setStroke()
            ring.stroke()
        }
    }
}

/// The brand kit, in a popover from Edit…: colours, logo and its corner, font, watermark.
@MainActor
final class BrandEditorPanel: NSView {
    var onChange: ((BrandKit) -> Void)?
    var chooseLogo: ((@escaping (String?) -> Void) -> Void)?
    private var kit: BrandKit
    private let colors = SLTextField("", placeholder: "#0B1B3F, #3A5BD9")
    private let logoButton = SLButton(title: "Choose Logo…")
    private let logoName = SLLabel("No logo", style: .info)
    private let corner = SLDropdown(options: ["Hidden", "Top left", "Top right", "Bottom left", "Bottom right"])
    private let font = SLTextField("", placeholder: "System font")
    private let watermark = SLTextField("", placeholder: "e.g. example.com")
    private let opacity = SLSlider(range: 0.1...1)
    private var labels: [SLLabel] = []
    private let width: CGFloat = 320, height: CGFloat = 238

    init(kit: BrandKit) {
        self.kit = kit
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 238))
        colors.stringValue = kit.colors.map { String(format: "#%02X%02X%02X", Int(($0.r * 255).rounded()), Int(($0.g * 255).rounded()), Int(($0.b * 255).rounded())) }
            .joined(separator: ", ")
        logoName.text = kit.logoPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "No logo"
        corner.select(BrandKit.Corner.allCases.firstIndex(of: kit.logoCorner) ?? 0, fromUser: false)
        font.stringValue = kit.font ?? ""
        watermark.stringValue = kit.watermark ?? ""
        opacity.value = kit.watermarkOpacity
        colors.onCommit = { [weak self] s in self?.edit { $0.colors = BrandEditorPanel.parse(s) } }
        font.onCommit = { [weak self] s in self?.edit { $0.font = s.trimmingCharacters(in: .whitespaces).isEmpty ? nil : s } }
        watermark.onCommit = { [weak self] s in self?.edit { $0.watermark = s.isEmpty ? nil : s } }
        opacity.onChange = { [weak self] v, final in if final { self?.edit { $0.watermarkOpacity = v } } }
        corner.onChange = { [weak self] i in self?.edit { $0.logoCorner = BrandKit.Corner.allCases[i] } }
        logoButton.onPress = { [weak self] in
            self?.chooseLogo? { [weak self] path in
                guard let self, let path else { return }
                self.logoName.text = URL(fileURLWithPath: path).lastPathComponent
                self.edit {
                    $0.logoPath = path
                    if $0.logoCorner == .none { $0.logoCorner = .topLeft }
                }
                self.corner.select(BrandKit.Corner.allCases.firstIndex(of: self.kit.logoCorner) ?? 0, fromUser: false)
            }
        }
        labels = ["Colours", "Logo", "Font", "Watermark", "Opacity"].map { t in
            let l = SLLabel(t, style: .small)
            l.color = SLTheme.info
            return l
        }
        (labels + [colors, logoButton, logoName, corner, font, watermark, opacity]).forEach(addSubview)
        layoutViews()
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { NSSize(width: width, height: height) }

    private func edit(_ change: (inout BrandKit) -> Void) {
        change(&kit)
        onChange?(kit)
    }

    static func parse(_ s: String) -> [RGBAColor] {
        s.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { part in
            var hex = part.trimmingCharacters(in: .whitespaces)
            if hex.hasPrefix("#") { hex.removeFirst() }
            guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
            return RGBAColor(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255, a: 1)
        }.prefix(5).map { $0 }
    }

    private func layoutViews() {
        let p: CGFloat = 16, lw: CGFloat = 76, h = SLTheme.controlHeight, w = width - 2 * p - lw
        var y = p
        func line(_ i: Int, _ v: NSView) {
            labels[i].frame = CGRect(x: p, y: y + 4, width: lw, height: 16)
            v.frame = CGRect(x: p + lw, y: y, width: w, height: h)
            y += h + 10
        }
        line(0, colors)
        line(1, logoButton)
        logoButton.frame.size.width = max(logoButton.intrinsicContentSize.width, 110)
        logoName.frame = CGRect(x: logoButton.frame.maxX + 8, y: logoButton.frame.minY + 4, width: width - p - logoButton.frame.maxX - 8, height: 16)
        corner.frame = CGRect(x: p + lw, y: y, width: w, height: h)
        y += h + 10
        line(2, font)
        line(3, watermark)
        line(4, opacity)
        opacity.toolTip = "Watermark opacity"
        opacity.setAccessibilityLabel("Watermark opacity")
    }
}
