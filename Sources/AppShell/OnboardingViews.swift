import AppKit
import SnaplineUI

/// The app's mark in two colours (spec section 5): crop corners and the L in `label`, the square in
/// the icon's green (`brand`), on an 18-unit, y-down grid scaled into the view. Made of three shape
/// layers so it can come in: the corners close in, the L fades up, the square pops in last.
@MainActor
final class OnboardingMark: NSView {
    private let corners = CAShapeLayer(), ell = CAShapeLayer(), square = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for l in [corners, ell, square] { layer?.addSublayer(l) }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let k = min(bounds.width, bounds.height) / 18
        // y-down grid → y-up layers.
        var t = CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: 0, ty: 18 * k)
        let c = CGMutablePath()
        for (x, y, dx, dy) in [(1.75, 1.75, 1.0, 1.0), (16.25, 1.75, -1, 1), (16.25, 16.25, -1, -1), (1.75, 16.25, 1, -1)]
            as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
            c.move(to: CGPoint(x: x, y: y + dy * 3.75))
            c.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + dx * 3.75, y: y), radius: 2)
            c.addLine(to: CGPoint(x: x + dx * 3.75, y: y))
        }
        // The L: box 4.5…12.5 with 4-unit arms; outer corners radius 1.5, the notch 1.
        let l = CGMutablePath()
        let pts: [(CGFloat, CGFloat, CGFloat)] = [(12.5, 4.5, 1.5), (12.5, 8.5, 1.5), (8.5, 8.5, 1), (8.5, 12.5, 1.5), (4.5, 12.5, 1.5), (4.5, 4.5, 1.5)]
        l.move(to: CGPoint(x: 6, y: 4.5))
        for (i, p) in pts.enumerated() {
            let n = pts[(i + 1) % pts.count]
            l.addArc(tangent1End: CGPoint(x: p.0, y: p.1), tangent2End: CGPoint(x: n.0, y: n.1), radius: p.2)
        }
        l.closeSubpath()
        for s in [corners, ell] { s.frame = bounds }
        corners.path = c.copy(strokingWithWidth: 1.5, lineCap: .round, lineJoin: .round, miterLimit: 4).copy(using: &t)
        ell.path = l.copy(using: &t)
        // The square has a layer of its own frame, so it pops about its own centre.
        let sq = CGRect(x: 9.5, y: 9.5, width: 5, height: 5).applying(t)
        square.frame = sq
        square.path = CGPath(roundedRect: CGRect(origin: .zero, size: sq.size), cornerWidth: 1.25 * k, cornerHeight: 1.25 * k, transform: nil)
        applyColors()
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        applyColors()
        CATransaction.commit()
    }

    private func applyColors() {
        corners.fillColor = SLTheme.cgColor(SLTheme.label, in: self)
        ell.fillColor = SLTheme.cgColor(SLTheme.label, in: self)
        square.fillColor = SLTheme.cgColor(SLTheme.brand, in: self)
    }

    /// The mark's arrival, about half a second long. Without `motion` it only fades in.
    func playEntrance(motion: Bool) {
        layoutSubtreeIfNeeded()
        guard motion else {
            SLFloatingSurface.animate(layer!, "opacity", from: 0, SLFloatingSurface.appearDuration)
            return
        }
        typealias S = SLFloatingSurface
        S.animate(corners, "opacity", from: 0, S.fadeInDuration)
        S.animate(corners, "transform.scale", from: 1.16, 0.42)
        S.animate(ell, "opacity", from: 0, S.appearDuration, after: 0.08)
        S.animate(ell, "transform.translation.y", from: -2, S.appearDuration, after: 0.08)
        S.animate(square, "opacity", from: 0, S.fadeInDuration, after: 0.22)
        S.animate(square, "transform.scale", from: 0.4, 0.34, S.pop, after: 0.22)
    }
}

/// A permission's status: a hollow ring while it's off, the green success badge once it's allowed.
@MainActor
final class PermissionBadge: NSView {
    private let shape = CAShapeLayer()
    private(set) var granted = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(shape)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 18) }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.frame = bounds
        update()
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        update()
        CATransaction.commit()
    }

    /// Shows `granted`; turning green with `animated`, the badge fades in and pops (a fade alone
    /// without `motion`), as the toast's mark does.
    func set(granted: Bool, animated: Bool, motion: Bool) {
        let turnsGreen = granted && !self.granted
        self.granted = granted
        CATransaction.begin(); CATransaction.setDisableActions(true)
        update()
        CATransaction.commit()
        guard animated, turnsGreen else { return }
        SLFloatingSurface.animate(shape, "opacity", from: 0, SLFloatingSurface.fadeInDuration)
        if motion { SLFloatingSurface.animate(shape, "transform.scale", from: 0.82, 0.3, SLFloatingSurface.pop) }
    }

    private func update() {
        if granted {
            shape.path = SLIcon.statusSuccess.path(in: bounds)
            shape.fillColor = SLTheme.cgColor(SLTheme.statusSuccess, in: self)
            shape.strokeColor = nil
        } else {
            // The same circle the badge fills (2…18 on its 20-unit grid), drawn as a ring.
            let k = min(bounds.width, bounds.height) / 20
            let r = CGRect(x: bounds.midX - 7.25 * k, y: bounds.midY - 7.25 * k, width: 14.5 * k, height: 14.5 * k)
            shape.path = CGPath(ellipseIn: r, transform: nil)
            shape.fillColor = nil
            shape.strokeColor = SLTheme.cgColor(SLTheme.info, in: self)
            shape.lineWidth = 1.5
        }
    }
}

/// One permission: its badge, name and what it's for (or that it's allowed), and a button.
@MainActor
final class PermissionRow: NSView {
    let badge = PermissionBadge()
    let name: SLLabel
    let detail = SLLabel("", style: .small)
    private let buttonSlot = NSStackView()
    private(set) var button: SLButton?

    init(name: String) {
        self.name = SLLabel(name, style: .title)
        super.init(frame: .zero)
        detail.maxWidth = 300
        let text = NSStackView(views: [self.name, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        for v in [badge, text, buttonSlot] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            badge.leadingAnchor.constraint(equalTo: leadingAnchor),
            badge.topAnchor.constraint(equalTo: topAnchor),
            badge.widthAnchor.constraint(equalToConstant: 18), badge.heightAnchor.constraint(equalToConstant: 18),
            text.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 10),
            text.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            text.bottomAnchor.constraint(equalTo: bottomAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: buttonSlot.leadingAnchor, constant: -12),
            buttonSlot.trailingAnchor.constraint(equalTo: trailingAnchor),
            buttonSlot.centerYAnchor.constraint(equalTo: text.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The row's button (nil: none). The slot keeps its place, so the text never moves.
    func setButton(_ title: String?, action: (() -> Void)?) {
        if button?.title == title { button?.onPress = action; return }
        buttonSlot.arrangedSubviews.forEach { $0.removeFromSuperview() }
        button = nil
        guard let title else { return }
        let b = SLButton(title: title)
        b.onPress = action
        buttonSlot.addArrangedSubview(b)
        button = b
    }

    // VoiceOver reads the row as one: its name and how it stands.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "\(name.text): \(detail.text)" }
}

/// Which step of how many: small dots, the current one in the label colour.
@MainActor
final class PageDots: NSView {
    var count = 4 { didSet { invalidateIntrinsicContentSize(); needsDisplay = true } }
    var current = 0 { didSet { needsDisplay = true } }
    private static let side: CGFloat = 6, gap: CGFloat = 8

    override var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(count) * Self.side + CGFloat(max(count - 1, 0)) * Self.gap, height: Self.side)
    }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        for i in 0..<count {
            let r = NSRect(x: CGFloat(i) * (Self.side + Self.gap), y: (bounds.height - Self.side) / 2, width: Self.side, height: Self.side)
            (i == current ? SLTheme.label : SLTheme.toolbarDivider).setFill()
            NSBezierPath(ovalIn: r).fill()
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { "Step \(current + 1) of \(count)" }
}

/// The user's shortcuts: each action's name, and its keys on the right in the info colour.
@MainActor
final class ShortcutList: NSView {
    init(rows: [(title: String, keys: String)], width: CGFloat) {
        super.init(frame: .zero)
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        for row in rows {
            let keys = SLLabel(row.keys)
            keys.color = SLTheme.info
            let line = NSStackView(views: [SLLabel(row.title), NSView(), keys])
            line.translatesAutoresizingMaskIntoConstraints = false
            line.widthAnchor.constraint(equalToConstant: width).isActive = true
            stack.addArrangedSubview(line)
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
