import AppKit
import SnaplineUI

/// The Guide window's steps, one card each: number, thumbnail, caption, Annotate and Remove.
/// A card dragged by its number or picture lifts and the others make room as it passes; let go,
/// it lands. Rows keep their identity across reloads (keyed by step), so a caption being typed
/// survives a step being added elsewhere.
@MainActor
final class GuideStepList: NSView {
    var onMove: ((UUID, Int) -> Void)?
    var onCaption: ((UUID, String) -> Void)?
    var onEdit: ((UUID) -> Void)?
    var onRemove: ((UUID) -> Void)?
    var thumbnail: ((UUID) async -> CGImage?)?

    static let rowHeight: CGFloat = 116
    static let gap: CGFloat = 10
    static let inset: CGFloat = 24

    private(set) var rows: [GuideStepRow] = []
    private var drag: (row: GuideStepRow, grab: CGFloat, target: Int)?

    override var isFlipped: Bool { true }

    /// Shows `steps` in order (a new guide's steps start with new rows).
    func show(_ steps: [GuideStep], guide: String?) {
        var byID: [UUID: GuideStepRow] = [:]
        for r in rows { byID[r.step.id] = r }
        var next: [GuideStepRow] = []
        for (i, s) in steps.enumerated() {
            let row = byID.removeValue(forKey: s.id) ?? makeRow(s)
            row.update(s, number: i + 1)
            next.append(row)
        }
        for r in byID.values { r.removeFromSuperview() }
        rows = next
        relayout()
    }

    private func makeRow(_ s: GuideStep) -> GuideStepRow {
        let row = GuideStepRow(step: s)
        row.onCaption = { [weak self] id, text in self?.onCaption?(id, text) }
        row.onEdit = { [weak self] id in self?.onEdit?(id) }
        row.onRemove = { [weak self] id in self?.onRemove?(id) }
        row.onMoveBy = { [weak self, weak row] delta in
            guard let self, let row, let i = rows.firstIndex(where: { $0 === row }) else { return }
            let to = i + delta
            guard rows.indices.contains(to) else { return }
            onMove?(row.step.id, to)
        }
        row.onDrag = { [weak self, weak row] phase, y in
            guard let self, let row else { return }
            dragRow(row, phase: phase, y: y)
        }
        addSubview(row)
        let id = s.id
        Task { [weak self, weak row] in
            let image = await self?.thumbnail?(id)
            row?.thumbnail = image
        }
        return row
    }

    func reloadThumbnail(_ id: UUID) {
        guard let row = rows.first(where: { $0.step.id == id }) else { return }
        Task { [weak self, weak row] in row?.thumbnail = await self?.thumbnail?(id) }
    }

    func slot(_ i: Int) -> CGRect {
        CGRect(x: Self.inset, y: 16 + CGFloat(i) * (Self.rowHeight + Self.gap), width: max(bounds.width - 2 * Self.inset, 200), height: Self.rowHeight)
    }

    func relayout(animated: Bool = false) {
        let h = rows.isEmpty ? 0 : slot(rows.count - 1).maxY + 24
        let visible = enclosingScrollView?.contentSize.height ?? 0
        setFrameSize(NSSize(width: frame.width, height: max(h, visible)))
        // While dragging, the others shift round the lifted card's target slot.
        var order = rows
        if let d = drag, let i = order.firstIndex(where: { $0 === d.row }) {
            order.remove(at: i)
            order.insert(d.row, at: d.target)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? 0.18 : 0
            ctx.allowsImplicitAnimation = animated
            for (i, r) in order.enumerated() where r !== drag?.row {
                if animated { r.animator().frame = slot(i) } else { r.frame = slot(i) }
            }
        }
        if let d = drag { d.row.frame.size.width = slot(0).width }
        for r in rows where r !== drag?.row { r.frame.size.width = slot(0).width }
    }

    private func dragRow(_ row: GuideStepRow, phase: GuideStepRow.DragPhase, y: CGFloat) {
        let p = convert(NSPoint(x: 0, y: y), from: nil).y
        switch phase {
        case .began:
            guard let i = rows.firstIndex(where: { $0 === row }) else { return }
            drag = (row, p - row.frame.minY, i)
            row.lifted = true
            // Above its neighbours while it moves.
            addSubview(row, positioned: .above, relativeTo: nil)
        case .moved:
            guard var d = drag else { return }
            let top = min(max(p - d.grab, slot(0).minY - 8), slot(rows.count - 1).minY + 8)
            row.frame.origin.y = top
            let target = min(max(Int(((top - slot(0).minY) / (Self.rowHeight + Self.gap)).rounded()), 0), rows.count - 1)
            if target != d.target {
                d.target = target
                drag = d
                relayout(animated: true)
            }
            row.autoscroll(with: NSApp.currentEvent ?? NSEvent())
        case .ended:
            guard let d = drag else { return }
            drag = nil
            row.lifted = false
            let from = rows.firstIndex(where: { $0 === row }) ?? d.target
            if from != d.target {
                rows.remove(at: from)
                rows.insert(row, at: d.target)
                onMove?(row.step.id, d.target)
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                row.animator().frame = slot(d.target)
            }
        }
    }
}

/// One step's card.
@MainActor
final class GuideStepRow: NSView, NSTextFieldDelegate {
    enum DragPhase { case began, moved, ended }

    private(set) var step: GuideStep
    private(set) var number = 1
    var onCaption: ((UUID, String) -> Void)?
    var onEdit: ((UUID) -> Void)?
    var onRemove: ((UUID) -> Void)?
    var onMoveBy: ((Int) -> Void)?
    var onDrag: ((DragPhase, CGFloat) -> Void)?
    var thumbnail: CGImage? { didSet { needsDisplay = true } }
    var lifted = false { didSet { needsDisplay = true; updateShadow() } }

    let caption = NSTextField()
    private let edit = SLButton(title: "Annotate")
    private let remove = SLIconButton(icon: .close, toolTip: "Remove step")
    private var pressAt: NSPoint?
    private var dragging = false

    static let thumbRect = CGRect(x: 52, y: 12, width: 148, height: 92)

    init(step: GuideStep) {
        self.step = step
        super.init(frame: .zero)
        wantsLayer = true
        caption.isBordered = false
        caption.drawsBackground = false
        caption.focusRingType = .none
        caption.font = .systemFont(ofSize: 13)
        caption.textColor = SLTheme.label
        caption.placeholderString = "Add a caption"
        caption.cell?.wraps = true
        caption.cell?.isScrollable = false
        caption.cell?.usesSingleLineMode = false
        caption.maximumNumberOfLines = 4
        caption.lineBreakMode = .byWordWrapping
        caption.delegate = self
        edit.toolTip = "Open this step in the editor to mark it up"
        edit.onPress = { [weak self] in
            guard let self else { return }
            onEdit?(self.step.id)
        }
        remove.onPress = { [weak self] in
            guard let self else { return }
            onRemove?(self.step.id)
        }
        [caption, edit, remove].forEach(addSubview)
        updateHover()
    }

    // Annotate and Remove show on the card under the pointer: a list of four cards reads calmly
    // instead of as four rows of buttons. They stay in the accessibility tree either way.
    private var hovered = false { didSet { if hovered != oldValue { updateHover() } } }

    private func updateHover() {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = hovered ? 0.12 : 0.08
            edit.animator().alphaValue = hovered ? 1 : 0
            remove.animator().alphaValue = hovered ? 1 : 0
        }
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    func update(_ s: GuideStep, number n: Int) {
        let pictureChanged = s.width != step.width || s.height != step.height || s.edited != step.edited
        step = s
        number = n
        if caption.currentEditor() == nil { caption.stringValue = s.caption }
        caption.setAccessibilityLabel("Step \(n) caption")
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Step \(n)")
        needsDisplay = true
        if pictureChanged { (superview as? GuideStepList)?.reloadThumbnail(s.id) }
    }

    override func layout() {
        super.layout()
        let b = bounds
        let ew = max(edit.intrinsicContentSize.width, 80), h = SLTheme.controlHeight
        remove.frame = CGRect(x: b.width - 12 - h, y: 12, width: h, height: h)
        edit.frame = CGRect(x: b.width - 12 - ew, y: b.height - 12 - h, width: ew, height: h)
        let x = Self.thumbRect.maxX + 16
        caption.frame = CGRect(x: x, y: 12, width: max(remove.frame.minX - 12 - x, 60), height: b.height - 24 - h - 4)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        SLTheme.surfaceRaised.setFill()
        card.fill()
        (lifted ? SLTheme.accent.withAlphaComponent(0.6) : SLTheme.surfaceHairline).setStroke()
        card.lineWidth = lifted ? 1.5 : 1
        card.stroke()

        // The number: the same blue badge the exports use.
        let badge = CGRect(x: 16, y: (bounds.height - 24) / 2, width: 24, height: 24)
        SLTheme.accent.setFill()
        NSBezierPath(ovalIn: badge).fill()
        let num = "\(number)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: SLTheme.onAccent]
        let size = num.size(withAttributes: attrs)
        num.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2), withAttributes: attrs)

        // The picture, whole, in a quiet well.
        let well = NSBezierPath(roundedRect: Self.thumbRect, xRadius: 6, yRadius: 6)
        SLTheme.canvasBackground.setFill()
        well.fill()
        if let t = thumbnail {
            let k = min(Self.thumbRect.width / CGFloat(t.width), Self.thumbRect.height / CGFloat(t.height))
            let w = CGFloat(t.width) * k, h = CGFloat(t.height) * k
            let r = CGRect(x: Self.thumbRect.midX - w / 2, y: Self.thumbRect.midY - h / 2, width: w, height: h)
            ctx.saveGState()
            well.addClip()
            ctx.translateBy(x: r.minX, y: r.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(t, in: CGRect(origin: .zero, size: r.size))
            ctx.restoreGState()
        }
        SLTheme.surfaceHairline.setStroke()
        well.lineWidth = 1
        well.stroke()
    }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true; updateShadow() }

    private func updateShadow() {
        layer?.shadowColor = SLTheme.floatingAmbientShadow.cgColor
        layer?.shadowOpacity = lifted ? 1 : 0
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)
    }

    // MARK: Dragging (from anywhere but the caption and buttons)

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        pressAt = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressAt else { return }
        if !dragging, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 {
            dragging = true
            onDrag?(.began, start.y)
            NSCursor.closedHand.push()
        }
        if dragging { onDrag?(.moved, event.locationInWindow.y) }
    }

    override func mouseUp(with event: NSEvent) {
        if dragging {
            onDrag?(.ended, event.locationInWindow.y)
            NSCursor.pop()
        } else if event.clickCount == 2 {
            onEdit?(step.id)
        }
        pressAt = nil
        dragging = false
    }

    override func resetCursorRects() {
        addCursorRect(Self.thumbRect, cursor: .openHand)
        addCursorRect(CGRect(x: 0, y: 0, width: Self.thumbRect.minX, height: bounds.height), cursor: .openHand)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(GuideMenuTarget.run(_:)), keyEquivalent: "")
            let target = GuideMenuTarget(action)
            item.target = target
            item.representedObject = target
            m.addItem(item)
        }
        add("Annotate") { [weak self] in if let self { self.onEdit?(self.step.id) } }
        m.addItem(.separator())
        add("Move Up") { [weak self] in self?.onMoveBy?(-1) }
        add("Move Down") { [weak self] in self?.onMoveBy?(1) }
        m.addItem(.separator())
        add("Remove Step") { [weak self] in if let self { self.onRemove?(self.step.id) } }
        return m
    }

    // MARK: Caption

    func controlTextDidEndEditing(_ obj: Notification) {
        let text = caption.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text != step.caption { onCaption?(step.id, text) }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        [NSAccessibilityCustomAction(name: "Move Up") { [weak self] in self?.onMoveBy?(-1); return true },
         NSAccessibilityCustomAction(name: "Move Down") { [weak self] in self?.onMoveBy?(1); return true },
         NSAccessibilityCustomAction(name: "Annotate") { [weak self] in if let self { self.onEdit?(self.step.id) }; return true }]
    }
}

/// A closure as a menu item's target.
final class GuideMenuTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run(_ sender: Any?) { action() }
}
