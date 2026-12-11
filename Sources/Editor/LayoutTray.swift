import AppKit
import SnaplineUI

/// The layout window's strip of images, in layout order, then an Add tile. Drag an image sideways
/// to move it: it lifts and follows the pointer while the others slide apart to make room, and it
/// settles where it's let go. Hovering an image shows its remove badge.
///
/// It takes the keyboard as a list does: Tab reaches it, ← → move between the images (in Devices
/// mode that picks the image, as a click does), ⌥← ⌥→ move the image itself, Delete removes it.
/// The image under the keyboard has the focus ring; VoiceOver reads each as "Image 2 of 5,
/// 1200 × 800", with Remove and Move actions.
@MainActor
final class LayoutTray: NSView {
    struct Item {
        let id: UUID
        let thumbnail: CGImage
        /// Width over height.
        let aspect: CGFloat
        /// The image's own size in pixels, for VoiceOver (zero: not given).
        var pixelSize: CGSize = .zero
    }

    /// The new order (item ids), after a drag.
    var onReorder: (([UUID]) -> Void)?
    var onRemove: ((UUID) -> Void)?
    /// The Add tile was pressed; it's passed as the anchor for what it opens.
    var onAdd: ((NSView) -> Void)?
    /// An image was clicked while the tray is `selectable`.
    var onSelect: ((UUID) -> Void)?
    /// In Devices mode a click picks the image whose device the sidebar edits; it's ringed in the
    /// accent colour, as the chosen layout tile is.
    var selectable = false { didSet { if selectable != oldValue { updateColors() } } }
    var selectedID: UUID? { didSet { if selectedID != oldValue { updateColors() } } }

    static let height: CGFloat = 64
    static let spacing: CGFloat = 10
    static let minWidth: CGFloat = 44
    static let maxWidth: CGFloat = 144
    static let radius: CGFloat = 6
    /// Before the first item and after the Add tile.
    static let leading: CGFloat = 20

    private(set) var items: [Item] = []
    private var layers: [UUID: CALayer] = [:]
    private let addTile = LayoutAddTile()
    private var hovered: UUID?
    private let badge = CALayer()
    private var drag: (id: UUID, grab: CGFloat, start: CGFloat, moved: Bool, order: [UUID])?
    /// The image the keyboard is on: the selected one while `selectable`, else one of its own.
    private var cursorID: UUID?
    /// The focus ring round the keyboard's image, shown while the tray has the keyboard and was
    /// last used from it (a click selects without a ring, as lists do).
    private let focusRing = CALayer()
    private var keyboardActive = false { didSet { if keyboardActive != oldValue { placeFocusRing() } } }
    private var elements: [UUID: LayoutTrayElement] = [:]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addTile.onPress = { [weak self] in
            guard let self else { return }
            onAdd?(addTile)
        }
        addSubview(addTile)
        badge.contentsGravity = .resizeAspect
        badge.isHidden = true
        badge.zPosition = 10
        layer?.addSublayer(badge)
        focusRing.isHidden = true
        focusRing.zPosition = 8
        focusRing.borderWidth = 3
        focusRing.cornerRadius = Self.radius + 3
        focusRing.cornerCurve = .continuous
        layer?.addSublayer(focusRing)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Images in the layout")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static func width(_ aspect: CGFloat) -> CGFloat { min(max((height * aspect).rounded(), minWidth), maxWidth) }

    /// The width the items and the Add tile take.
    var contentWidth: CGFloat {
        items.reduce(0) { $0 + Self.width($1.aspect) + Self.spacing } + Self.height + 2 * Self.leading
    }

    func setItems(_ new: [Item]) {
        let ids = Set(new.map(\.id))
        for (id, l) in layers where !ids.contains(id) { l.removeFromSuperlayer(); layers[id] = nil }
        for item in new where layers[item.id] == nil {
            // A host that carries the lifted shadow, round the clipped picture.
            let l = CALayer()
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = 0
            l.shadowRadius = 8
            l.shadowOffset = CGSize(width: 0, height: 3)
            let picture = CALayer()
            picture.contents = item.thumbnail
            picture.contentsGravity = .resizeAspectFill
            picture.masksToBounds = true
            picture.cornerRadius = Self.radius
            picture.cornerCurve = .continuous
            picture.borderWidth = 1
            l.addSublayer(picture)
            layer?.addSublayer(l)
            layers[item.id] = l
        }
        items = new
        if let h = hovered, !ids.contains(h) { hovered = nil }
        if let c = cursorID, !ids.contains(c) { cursorID = nil }
        updateColors()
        place(animated: false)
        setAccessibilityValue("\(items.count) image\(items.count == 1 ? "" : "s")")
        updateElements()
    }

    /// Each item's x in `order`, from the left.
    private func xs(_ order: [UUID]) -> [UUID: CGFloat] {
        var x = Self.leading, out: [UUID: CGFloat] = [:]
        for id in order {
            out[id] = x
            x += Self.width(aspect(id)) + Self.spacing
        }
        return out
    }

    private func aspect(_ id: UUID) -> CGFloat { items.first { $0.id == id }?.aspect ?? 1 }

    private func place(animated: Bool) {
        let order = drag?.order ?? items.map(\.id)
        let x = xs(order)
        let y = ((bounds.height - Self.height) / 2).rounded()
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        for id in order {
            guard let l = layers[id], drag?.id != id else { continue }
            let w = Self.width(aspect(id))
            l.bounds = CGRect(x: 0, y: 0, width: w, height: Self.height)
            l.position = CGPoint(x: (x[id] ?? 0) + w / 2, y: y + Self.height / 2)
            l.sublayers?.first?.frame = l.bounds
        }
        CATransaction.commit()
        let end = order.last.map { (x[$0] ?? 0) + Self.width(aspect($0)) + Self.spacing } ?? Self.leading
        addTile.frame = CGRect(x: end, y: y, width: Self.height, height: Self.height)
        placeBadge()
        placeFocusRing(animated: animated)
    }

    private func placeBadge() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let h = hovered, drag == nil, let l = layers[h] {
            badge.frame = CGRect(x: l.frame.maxX - 22, y: l.frame.minY + 4, width: 18, height: 18)
            badge.isHidden = false
        } else {
            badge.isHidden = true
        }
        CATransaction.commit()
    }

    private func updateColors() {
        let edge = SLTheme.cgColor(SLTheme.surfaceHairline, in: self), accent = SLTheme.cgColor(SLTheme.accent, in: self)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (id, l) in layers {
            let ringed = selectable && id == selectedID
            l.sublayers?.first?.borderColor = ringed ? accent : edge
            l.sublayers?.first?.borderWidth = ringed ? 2 : 1
        }
        focusRing.borderColor = SLTheme.cgColor(SLTheme.focusRing, in: self)
        CATransaction.commit()
        placeFocusRing()
        for (id, e) in elements { e.selected = selectable && id == selectedID }
        badge.contents = Self.badgeImage(dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func layout() {
        super.layout()
        place(animated: false)
    }

    /// A small round close badge: a dark disc with a light cross, as the capture card's.
    static func badgeImage(dark: Bool) -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(NSColor(white: 0.12, alpha: 0.78).cgColor)
            ctx.fillEllipse(in: r.insetBy(dx: 0.5, dy: 0.5))
            ctx.setStrokeColor(NSColor(white: 1, alpha: dark ? 0.22 : 0.5).cgColor)
            ctx.setLineWidth(0.5)
            ctx.strokeEllipse(in: r.insetBy(dx: 0.75, dy: 0.75))
            SLIcon.close.draw(in: r.insetBy(dx: 4, dy: 4), color: .white, context: ctx)
            return true
        }
    }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { !items.isEmpty }
    override var canBecomeKeyView: Bool { !items.isEmpty }

    override func becomeFirstResponder() -> Bool {
        keyboardActive = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        keyboardActive = false
        return true
    }

    /// The image the keyboard acts on: the selected one in Devices mode, else the last one moved
    /// to, else the first.
    var keyboardItem: UUID? {
        let ids = items.map(\.id)
        if selectable, let s = selectedID, ids.contains(s) { return s }
        if let c = cursorID, ids.contains(c) { return c }
        return ids.first
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    /// ← → move between images (Home and End to the ends), ⌥← ⌥→ move the image, Delete removes
    /// it. False for any other key.
    @discardableResult
    func handleKey(_ event: NSEvent) -> Bool {
        let ids = items.map(\.id)
        guard let current = keyboardItem, let i = ids.firstIndex(of: current) else { return false }
        let option = event.modifierFlags.contains(.option)
        switch event.keyCode {
        case 123, 124:   // ← →
            let step = event.keyCode == 123 ? -1 : 1
            if option { move(current, by: step) } else { focus(ids[min(max(i + step, 0), ids.count - 1)]) }
        case 115: focus(ids[0])                 // Home
        case 119: focus(ids[ids.count - 1])     // End
        case 51, 117:                           // Delete, Forward Delete
            let next = i + 1 < ids.count ? ids[i + 1] : (i > 0 ? ids[i - 1] : nil)
            onRemove?(current)
            if let next { focus(next) }
        default:
            return false
        }
        keyboardActive = true
        return true
    }

    /// Puts the keyboard on `id`; in Devices mode that selects it.
    private func focus(_ id: UUID) {
        cursorID = id
        if selectable, id != selectedID { onSelect?(id) }
        placeFocusRing()
        if let l = layers[id] { scrollToVisible(l.frame.insetBy(dx: -Self.spacing, dy: 0)) }
        if let e = elements[id] { NSAccessibility.post(element: e, notification: .focusedUIElementChanged) }
    }

    /// Moves `id` one place left or right, as a drag there would.
    func move(_ id: UUID, by step: Int) {
        var order = items.map(\.id)
        guard let i = order.firstIndex(of: id), order.indices.contains(i + step) else { return }
        order.swapAt(i, i + step)
        items = order.compactMap { o in items.first { $0.id == o } }
        cursorID = id
        place(animated: true)
        updateElements()
        onReorder?(order)
        if let l = layers[id] { scrollToVisible(l.frame.insetBy(dx: -Self.spacing, dy: 0)) }
        NSAccessibility.post(element: self, notification: .announcementRequested,
                             userInfo: [.announcement: "Image \(i + step + 1) of \(order.count)", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func placeFocusRing(animated: Bool = false) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        if keyboardActive, drag == nil, let id = keyboardItem, layers[id] != nil {
            focusRing.frame = order(of: id).insetBy(dx: -4, dy: -4)
            focusRing.isHidden = false
        } else {
            focusRing.isHidden = true
        }
        CATransaction.commit()
    }

    /// Where `id` sits in the current order (its frame before any lift).
    private func order(of id: UUID) -> CGRect {
        let x = xs(drag?.order ?? items.map(\.id))[id] ?? 0
        let y = ((bounds.height - Self.height) / 2).rounded()
        return CGRect(x: x, y: y, width: Self.width(aspect(id)), height: Self.height)
    }

    // MARK: Accessibility

    private func updateElements() {
        let ids = Set(items.map(\.id))
        elements = elements.filter { ids.contains($0.key) }
        for (n, item) in items.enumerated() {
            let e = elements[item.id] ?? LayoutTrayElement(tray: self, id: item.id)
            elements[item.id] = e
            var label = "Image \(n + 1) of \(items.count)"
            if item.pixelSize.width > 0 { label += ", \(Int(item.pixelSize.width)) × \(Int(item.pixelSize.height))" }
            e.setAccessibilityLabel(label)
            e.setAccessibilityFrameInParentSpace(order(of: item.id))
            e.selected = selectable && item.id == selectedID
        }
        setAccessibilityChildren(items.compactMap { elements[$0.id] } + [addTile])
    }

    /// For VoiceOver's actions on an image.
    fileprivate func accessibilityPress(_ id: UUID) {
        cursorID = id
        if selectable { onSelect?(id) }
    }

    fileprivate func accessibilityRemove(_ id: UUID) { onRemove?(id) }

    // MARK: Pointer

    private func item(at p: CGPoint) -> UUID? {
        items.map(\.id).first { layers[$0]?.frame.contains(p) == true }
    }

    private func onBadge(_ p: CGPoint) -> Bool { !badge.isHidden && badge.frame.insetBy(dx: -3, dy: -3).contains(p) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        let id = item(at: convert(event.locationInWindow, from: nil))
        if id != hovered { hovered = id; placeBadge() }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        placeBadge()
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if onBadge(p), let h = hovered { onRemove?(h); return }
        guard let id = item(at: p), let l = layers[id] else { return }
        // A click puts the keyboard here too, without the ring.
        window?.makeFirstResponder(self)
        keyboardActive = false
        cursorID = id
        drag = (id, p.x - l.frame.minX, p.x, false, items.map(\.id))
    }

    override func mouseDragged(with event: NSEvent) {
        guard var d = drag, let l = layers[d.id] else { return }
        let p = convert(event.locationInWindow, from: nil)
        if !d.moved {
            guard abs(p.x - d.start) > 3 else { return }
            d.moved = true
            // Lifted: above the others, a touch larger, with a shadow.
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.12)
            l.zPosition = 5
            l.shadowOpacity = 0.28
            l.transform = CATransform3DMakeScale(1.05, 1.05, 1)
            CATransaction.commit()
            placeBadge()
        }
        // It follows the pointer; the slot it would drop into is the one whose middle it has passed.
        let w = Self.width(aspect(d.id))
        let x = min(max(p.x - d.grab, Self.leading), max(contentWidth - Self.leading - Self.height - w - Self.spacing, Self.leading))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.position.x = x + w / 2
        CATransaction.commit()
        var rest = d.order.filter { $0 != d.id }
        let centre = x + w / 2
        var slot = rest.count
        var cursor = Self.leading
        for (i, other) in rest.enumerated() {
            let ow = Self.width(aspect(other))
            if centre < cursor + ow / 2 { slot = i; break }
            cursor += ow + Self.spacing
        }
        rest.insert(d.id, at: slot)
        let changed = rest != d.order
        d.order = rest
        drag = d
        if changed { place(animated: true) }
    }

    override func mouseUp(with event: NSEvent) {
        guard let d = drag else { return }
        drag = nil
        if let l = layers[d.id] {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.18)
            l.zPosition = 0
            l.shadowOpacity = 0
            l.transform = CATransform3DIdentity
            CATransaction.commit()
        }
        if !d.moved, selectable { onSelect?(d.id) }
        if d.moved, d.order != items.map(\.id) {
            items = d.order.compactMap { id in items.first { $0.id == id } }
            place(animated: true)
            updateElements()
            onReorder?(d.order)
        } else {
            place(animated: true)
        }
        hovered = item(at: convert(event.locationInWindow, from: nil))
        placeBadge()
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let id = item(at: convert(event.locationInWindow, from: nil)) else { return }
        let menu = NSMenu()
        let remove = NSMenuItem(title: "Remove from Layout", action: #selector(removeFromMenu(_:)), keyEquivalent: "")
        remove.target = self
        remove.representedObject = id
        menu.addItem(remove)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func removeFromMenu(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { onRemove?(id) }
    }
}

/// One image in the tray, for VoiceOver: pressing it picks it (Devices mode), with Remove and
/// Move Left / Move Right actions.
private final class LayoutTrayElement: NSAccessibilityElement, @unchecked Sendable {
    nonisolated(unsafe) private weak var tray: LayoutTray?
    private let id: UUID
    nonisolated(unsafe) var selected = false

    @MainActor init(tray: LayoutTray, id: UUID) {
        self.tray = tray
        self.id = id
        super.init()
        setAccessibilityParent(tray)
        setAccessibilityRole(.image)
        setAccessibilityRoleDescription("image")
        let actions: [(String, @MainActor @Sendable (LayoutTray, UUID) -> Void)] = [
            ("Remove", { t, id in t.accessibilityRemove(id) }),
            ("Move Left", { t, id in t.move(id, by: -1) }),
            ("Move Right", { t, id in t.move(id, by: 1) }),
        ]
        setAccessibilityCustomActions(actions.map { name, act in
            NSAccessibilityCustomAction(name: name) { [weak tray] in
                MainActor.assumeIsolated {
                    guard let tray else { return false }
                    act(tray, id)
                    return true
                }
            }
        })
    }

    override func isAccessibilitySelected() -> Bool { selected }

    // Accessibility calls come on the main thread.
    override func accessibilityPerformPress() -> Bool {
        let id = id
        return MainActor.assumeIsolated { [tray] in
            guard let tray else { return false }
            tray.accessibilityPress(id)
            return true
        }
    }
}

/// The tray's last tile: a plus in a dashed outline, which adds images.
@MainActor
final class LayoutAddTile: SLControl {
    override func accessibilityLabel() -> String? { "Add Images" }
    override var accessibilityKind: NSAccessibility.Role? { .button }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = CGPath(roundedRect: r, cornerWidth: LayoutTray.radius, cornerHeight: LayoutTray.radius, transform: nil)
        if let fill = stateFill() {
            ctx.addPath(path)
            ctx.setFillColor(SLTheme.cgColor(fill, in: self))
            ctx.fillPath()
        }
        ctx.addPath(path)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.setLineWidth(1)
        ctx.setStrokeColor(SLTheme.cgColor(SLTheme.toolbarDivider, in: self))
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        let c = CGPoint(x: bounds.midX, y: bounds.midY), s: CGFloat = 7
        ctx.setStrokeColor(SLTheme.cgColor(SLTheme.label, in: self))
        ctx.setLineWidth(1.5)
        ctx.setLineCap(.round)
        ctx.strokeLineSegments(between: [CGPoint(x: c.x - s, y: c.y), CGPoint(x: c.x + s, y: c.y), CGPoint(x: c.x, y: c.y - s), CGPoint(x: c.x, y: c.y + s)])
        if showsKeyFocus { drawKeyFocusRing(NSBezierPath(roundedRect: r, xRadius: LayoutTray.radius, yRadius: LayoutTray.radius)) }
    }
}
