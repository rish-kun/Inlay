import AppKit
import Annotations
import ImageIO
import Imaging
import InlayProtocol
import SnaplineUI

/// Settings → Styles: the global switch for learning per-app styles, and each app Inlay has a
/// style for (learned or pinned), with its icon, a small preview of the look and what it is, and
/// a menu to pin it as a rule, stop learning for the app, or forget it.
@MainActor
final class StylesSettingsPane: NSView {
    private let settings: Settings
    private let styles: AppStyles?
    let learn = SLCheckbox(title: "Learn styles per app")
    let learnNote = SLLabel("When your last two captures from an app were finished with the same backdrop and effects, the next one starts that way, with Undo. Pinned styles apply even with this off.",
                            style: .small)
    private let list = NSStackView()
    let empty = SLLabel("No styles yet. Finish two captures from the same app the same way and Inlay will remember it.", style: .small)
    /// The rows shown, in order (for tests).
    private(set) var rows: [AppStyleRow] = []
    private static let width: CGFloat = 520

    init(settings: Settings, styles: AppStyles?) {
        self.settings = settings
        self.styles = styles
        super.init(frame: .zero)
        learn.isOn = settings.learnAppStyles
        learn.onChange = { settings.learnAppStyles = $0 }
        layoutPane()
        reload()
        // Rows follow the store while the pane is open (a capture finished meanwhile, the command line).
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: AppStyles.didChange, object: styles)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func storeChanged() { reload() }

    private func layoutPane() {
        let noteWidth = Self.width - GeneralSettingsPane.sideInset * 2 - GeneralSettingsPane.labelColumn - 16
        for note in [learnNote, empty] {
            note.color = SLTheme.info
            note.maxWidth = noteWidth
        }
        let label = SLLabel("Per-app styles")
        label.alignment = .right
        let grid = NSGridView(views: [[label, learn], [NSGridCell.emptyContentView, learnNote]])
        grid.rowSpacing = 8
        grid.columnSpacing = 16
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = GeneralSettingsPane.labelColumn
        grid.row(at: 0).yPlacement = .center

        let separator = SLSeparator()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 0
        for v in [grid, separator, list, empty] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        let inset = GeneralSettingsPane.sideInset
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            separator.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 18),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            list.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 8),
            list.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            list.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            list.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -20),
            // The empty state sits in the text column, under the note it follows on from.
            empty.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 18),
            empty.leadingAnchor.constraint(equalTo: learnNote.leadingAnchor),
            empty.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -24),
        ])
    }

    /// Rebuilds the rows from the store: few enough (at most `AppStyles.appLimit`) that diffing isn't worth it.
    func reload() {
        rows.forEach { $0.removeFromSuperview() }
        let records = styles?.sorted ?? []
        rows = records.map { r in
            let row = AppStyleRow(record: r)
            row.onAction = { [weak self] action in self?.perform(action, on: r) }
            return row
        }
        for (i, row) in rows.enumerated() {
            row.showsDivider = i < rows.count - 1
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        empty.isHidden = !rows.isEmpty
    }

    private func perform(_ action: AppStyleRow.Action, on r: AppStyleRecord) {
        guard let styles else { return }
        switch action {
        case .pin: if let style = AppStyleRow.pinnable(r) { styles.pin(style, for: r.app) }
        case .unpin: styles.pin(nil, for: r.app)
        case .learn(let on): styles.setLearns(on, for: r.app)
        case .forget: styles.forget(r.app)
        }
    }
}

/// One app in Settings ▸ Styles: icon, name, what its style is and why, a preview, and a menu.
@MainActor
final class AppStyleRow: NSView {
    enum Action: Equatable { case pin, unpin, learn(Bool), forget }

    let record: AppStyleRecord
    var onAction: ((Action) -> Void)?
    var showsDivider = false { didSet { needsDisplay = true } }
    let name: SLLabel
    let detail: SLLabel
    let menuButton = SLIconButton(icon: .more, toolTip: "Options")

    init(record: AppStyleRecord) {
        self.record = record
        name = SLLabel(record.app.name)
        detail = SLLabel(Self.detail(record), style: .small)
        super.init(frame: .zero)
        detail.color = SLTheme.info
        let icon = NSImageView(image: Self.icon(for: record.app))
        icon.imageScaling = .scaleProportionallyUpOrDown
        let shown = record.style()?.style ?? record.finishes.last?.style
        let preview = StylePreview(style: shown)
        // Nothing to show (an app that doesn't learn, or learned "no backdrop"): no stand-in card, which would read as a style.
        preview.isHidden = shown.map(\.isPlain) ?? true
        let text = NSStackView(views: [name, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        menuButton.onPress = { [weak self] in self?.showMenu() }
        for v in [icon, text, preview, menuButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.maxWidth = 300
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 32),
            icon.heightAnchor.constraint(equalToConstant: 32),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: preview.leadingAnchor, constant: -12),
            preview.trailingAnchor.constraint(equalTo: menuButton.leadingAnchor, constant: -10),
            preview.centerYAnchor.constraint(equalTo: centerYAnchor),
            preview.widthAnchor.constraint(equalToConstant: 54),
            preview.heightAnchor.constraint(equalToConstant: 36),
            menuButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            menuButton.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(record.app.name): \(detail.text)")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard showsDivider else { return }
        SLTheme.separator.setFill()
        // From under the text, as macOS lists do; one device pixel tall.
        let hairline = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: 48, y: 0, width: bounds.width - 48, height: hairline).fill()
    }

    /// The style a Pin uses: the learned pattern, else the latest finish.
    static func pinnable(_ r: AppStyleRecord) -> AppStyle? { r.learned ?? r.finishes.last?.style }

    func menuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        func item(_ title: String, _ action: Action, enabled: Bool = true) {
            let i = NSMenuItem(title: title, action: #selector(menuChose(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = MenuAction(action)
            i.isEnabled = enabled
            items.append(i)
        }
        if record.pinned != nil {
            item("Unpin Style", .unpin)
        } else {
            item("Pin This Style", .pin, enabled: Self.pinnable(record) != nil)
        }
        item(record.learns ? "Don’t Learn for This App" : "Learn for This App", .learn(!record.learns))
        items.append(.separator())
        item("Forget \(record.app.name)", .forget)
        return items
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menuItems().forEach(menu.addItem)
        menu.popUp(positioning: nil, at: NSPoint(x: menuButton.frame.minX, y: menuButton.frame.minY - 4), in: self)
    }

    @objc private func menuChose(_ sender: NSMenuItem) {
        guard let a = (sender.representedObject as? MenuAction)?.action else { return }
        onAction?(a)
    }

    private final class MenuAction: NSObject {
        let action: Action
        init(_ action: Action) { self.action = action }
    }

    // MARK: Words

    /// "Pinned · Coral, 48 pt, Grain": why it applies, then what it is.
    static func detail(_ r: AppStyleRecord) -> String {
        let status: String
        if r.pinned != nil {
            status = "Pinned"
        } else if !r.learns {
            return "Not learning for this app"
        } else if let learned = r.learned {
            status = learned.isPlain ? "Learned: no backdrop" : "Learned"
            if learned.isPlain { return status }
        } else {
            let streak = r.finishes.isEmpty ? 0 : 1
            status = "Learning, \(streak) of \(AppStyles.confidence)"
        }
        let style = r.style()?.style ?? r.finishes.last?.style
        return style.map { "\(status) · \(summary($0))" } ?? status
    }

    /// What a style is, in a few words.
    static func summary(_ s: AppStyle) -> String {
        var parts: [String] = []
        if let b = s.backdrop {
            parts.append(fillName(b.fill))
            if let device = b.device { parts.append(device.kind.rawValue.capitalized) } else { parts.append("\(Int(b.padding)) pt") }
        } else {
            parts.append("No backdrop")
        }
        let effects = s.effects.filter(\.enabled).map(\.kind.title)
        if !effects.isEmpty { parts.append(effects.joined(separator: ", ")) }
        return parts.joined(separator: ", ")
    }

    static func fillName(_ fill: Backdrop.Fill) -> String {
        if let i = Backdrop.presets.firstIndex(of: fill), i < Commands.backdropPresets.count {
            return Commands.backdropPresets[i].split(separator: "-").map { $0.capitalized }.joined(separator: " ")
        }
        switch fill {
        case .solid: return "Colour"
        case .gradient, .mesh: return "Gradient"
        case .wallpaper: return "Desktop picture"
        default: return "Picture"
        }
    }

    static func icon(for app: SourceApp) -> NSImage {
        if let id = app.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }
}

/// A style in miniature: the backdrop's fill with the screenshot as a plain card on it (on a device,
/// a dark one), its padding in proportion; without a backdrop, the card alone.
@MainActor
final class StylePreview: NSView {
    let style: AppStyle?
    private var picture: CGImage?

    init(style: AppStyle?) {
        self.style = style
        super.init(frame: .zero)
        if let b = style?.backdrop, case .image(let path) = b.fill { picture = Self.thumbnail(URL(fileURLWithPath: path)) }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let outer = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: outer, xRadius: 5, yRadius: 5)
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        guard let b = style?.backdrop else {
            SLTheme.canvasBackground.setFill()
            outer.fill()
            NSGraphicsContext.restoreGraphicsState()
            drawCard(in: outer.insetBy(dx: 9, dy: 7), dark: false)
            edge(shape)
            return
        }
        fill(b.fill, in: outer)
        NSGraphicsContext.restoreGraphicsState()
        // The padding as the editor's default card would show it: 48 pt is about a fifth of the width.
        let inset = min(14, max(3, b.padding / 48 * 9))
        drawCard(in: outer.insetBy(dx: inset, dy: inset * 0.75), dark: b.device != nil)
        edge(shape)
    }

    private func edge(_ shape: NSBezierPath) {
        SLTheme.surfaceHairline.setStroke()
        shape.lineWidth = 1
        shape.stroke()
    }

    private func drawCard(in r: NSRect, dark: Bool) {
        let card = NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5)
        (dark ? NSColor(white: 0.12, alpha: 1) : NSColor.white).setFill()
        card.fill()
        if !dark {
            NSColor(white: 0, alpha: 0.12).setStroke()
            card.lineWidth = 0.5
            card.stroke()
        }
    }

    private func color(_ c: RGBAColor) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a) }

    private func fill(_ fill: Backdrop.Fill, in r: NSRect) {
        switch fill {
        case .solid(let c):
            color(c).setFill()
            r.fill()
        case .gradient(let kind, let a, let b):
            let g = NSGradient(starting: color(a), ending: color(b))
            if kind == .radial { g?.draw(in: r, relativeCenterPosition: .zero) } else { g?.draw(in: r, angle: kind == .vertical ? -90 : -45) }
        case .mesh(let colors) where colors.count == 4:
            // Top-left to bottom-right through the other two corners: close enough at this size.
            NSGradient(colors: [colors[0], colors[1], colors[2], colors[3]].map(color))?.draw(in: r, angle: -35)
        case .image where picture != nil:
            NSGraphicsContext.current?.cgContext.draw(picture!, in: Self.cover(CGSize(width: picture!.width, height: picture!.height), r))
        default:
            // The desktop picture, scenes and photos: a quiet stand-in rather than reading them for a thumbnail.
            NSGradient(starting: NSColor(srgbRed: 0.55, green: 0.62, blue: 0.75, alpha: 1),
                       ending: NSColor(srgbRed: 0.30, green: 0.36, blue: 0.50, alpha: 1))?.draw(in: r, angle: -60)
        }
    }

    private static func cover(_ size: CGSize, _ r: CGRect) -> CGRect {
        let s = max(r.width / size.width, r.height / size.height)
        let w = size.width * s, h = size.height * s
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    private static func thumbnail(_ url: URL) -> CGImage? {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
    }
}
