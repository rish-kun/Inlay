import AppKit
import QuartzCore

/// The look and motion of Snapline's floating surfaces, first made for the toast: one rounded
/// surface (continuous corners, a 1-px hairline, colours for light and dark) over two shadows — a
/// soft ambient one around it and a tight contact one under it — that move with it. It appears by
/// rising, growing and fading in, leaves by sinking and fading out, changes size in place (the
/// surface and its shadows morph together) and can nudge to acknowledge a repeat. Under Reduce
/// Motion only opacity changes. Under Increase Contrast the hairline is stronger.
///
/// Use it from a layer-backed view in a borderless, non-opaque window with a clear background and
/// `hasShadow = false` (the surface draws its own shadow, which moves and morphs with it):
///
///     let surface = SLFloatingSurface(cornerRadius: 18)          // or palette: .card for a dark card
///     view.layer?.addSublayer(surface.stage)
///     surface.setFrame(rect, in: view.bounds, morphingFrom: nil) // the surface in the view; keep `shadowMargin` around it
///     surface.content.addSublayer(text)                          // drawn on the surface, clipped to its corners
///     surface.applyColors(for: view)                             // and again from viewDidChangeEffectiveAppearance
///     surface.appear(motion: !SLFloatingSurface.reduceMotion)
///     surface.disappear(motion: !SLFloatingSurface.reduceMotion) { window.orderOut(nil) }
///
/// Content that has to be views (buttons) goes in a view above the stage, sized to `frame`, with its
/// layer's corners matching. `SLFloatingSurface.mark(_:frame:scale:motion:)` draws the status marks
/// (done, info, warning, error, and a spinner for work under way). The timing curves and durations
/// are here too, for motion a surface's owner adds itself.
@MainActor
public final class SLFloatingSurface {
    /// The surface's fill and hairline.
    public struct Palette {
        public var fill: NSColor
        public var border: NSColor
        public init(fill: NSColor, border: NSColor) {
            self.fill = fill
            self.border = border
        }
        /// The toast's: near-white in light, charcoal in dark. Solid, so it reads the same over anything.
        public static var standard: Palette { Palette(fill: SLTheme.surfaceRaised, border: SLTheme.surfaceHairline) }
        /// Dark in both appearances, as Shottr's post-capture card is, with a light hairline.
        public static var card: Palette { Palette(fill: SLTheme.thumbnailBackground, border: SLTheme.cream(0.16)) }
    }

    /// Room the shadows need around the surface, inside its window.
    public static let shadowMargin: CGFloat = 28
    /// Quick out, long settle: appearing, morphing, re-flowing.
    public static let easeOut = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
    /// Overshoots a little: a mark's pop.
    public static let pop = CAMediaTimingFunction(controlPoints: 0.3, 1.5, 0.5, 1)
    /// Leaving.
    public static let easeIn = CAMediaTimingFunction(name: .easeIn)
    public static let appearDuration: CFTimeInterval = 0.26
    public static let fadeInDuration: CFTimeInterval = 0.16
    public static let morphDuration: CFTimeInterval = 0.24
    public static let disappearDuration: CFTimeInterval = 0.18
    /// Where an appearing surface starts and a leaving one ends, relative to its place.
    public static let appearFrom = CATransform3DScale(CATransform3DMakeTranslation(0, -8, 0), 0.94, 0.94, 1)
    public static let disappearTo = CATransform3DScale(CATransform3DMakeTranslation(0, -4, 0), 0.97, 0.97, 1)

    /// The user's Reduce Motion and Increase Contrast settings (tests replace them).
    public static var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    public static var increaseContrast: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    /// Holds the shadows and the surface; appear, disappear and nudge move it as one, about the surface's centre.
    public let stage = CALayer()
    /// The surface itself: fill, hairline, rounded corners. Sublayers are clipped to it.
    public let content = CALayer()
    /// The soft shadow around the surface and the tight one under it.
    private let ambient = CALayer(), contact = CALayer()
    public let palette: Palette
    public var cornerRadius: CGFloat { didSet { content.cornerRadius = cornerRadius; updateShadowPaths() } }
    /// The surface, in the stage's coordinates.
    public private(set) var frame = CGRect.zero

    public init(cornerRadius: CGFloat, palette: Palette = .standard) {
        self.cornerRadius = cornerRadius
        self.palette = palette
        ambient.shadowRadius = 14
        ambient.shadowOffset = CGSize(width: 0, height: -5)
        contact.shadowRadius = 1.5
        contact.shadowOffset = CGSize(width: 0, height: -1)
        content.cornerRadius = cornerRadius
        content.cornerCurve = .continuous
        content.masksToBounds = true
        for l in [ambient, contact, content] { stage.addSublayer(l) }
    }

    /// Places the surface at `new` in a stage filling `bounds` (the host view's), with the stage at
    /// rest: any appear or disappear in progress stops. From `old`, it changes shape in place:
    /// bounds, position and shadows animate together. Call inside a transaction with actions disabled.
    public func setFrame(_ new: CGRect, in bounds: CGRect, morphingFrom old: CGRect?, duration: CFTimeInterval = morphDuration) {
        stage.removeAllAnimations()
        stage.transform = CATransform3DIdentity
        stage.opacity = 1
        // The stage scales about the surface's centre.
        stage.anchorPoint = bounds.isEmpty ? CGPoint(x: 0.5, y: 0.5) : CGPoint(x: new.midX / bounds.width, y: new.midY / bounds.height)
        stage.frame = bounds
        for l in [ambient, contact, content] {
            if let old {
                Self.animate(l, "bounds", from: l.bounds, duration)
                Self.animate(l, "position", from: CGPoint(x: old.midX, y: old.midY), duration)
                if l !== content { Self.animate(l, "shadowPath", from: l.shadowPath, duration) }
            }
            l.frame = new
        }
        frame = new
        updateShadowPaths()
    }

    private func updateShadowPaths() {
        let path = CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        ambient.shadowPath = path
        contact.shadowPath = path
    }

    /// Fades in; with `motion` it also rises and grows into place.
    public func appear(motion: Bool) {
        Self.animate(stage, "opacity", from: 0, Self.fadeInDuration)
        if motion { Self.animate(stage, "transform", from: Self.appearFrom, Self.appearDuration) }
    }

    /// Fades out (sinking a little, with `motion`), then calls `done`.
    public func disappear(motion: Bool, done: @escaping @MainActor () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { done() } }
        Self.animate(stage, "opacity", from: stage.presentation()?.opacity ?? 1, Self.disappearDuration, Self.easeIn)
        stage.opacity = 0
        if motion {
            Self.animate(stage, "transform", from: CATransform3DIdentity, Self.disappearDuration, Self.easeIn)
            stage.transform = Self.disappearTo
        }
        CATransaction.commit()
    }

    /// A small swell and back, acknowledging the same thing again.
    public func nudge() {
        let nudge = CAKeyframeAnimation(keyPath: "transform.scale")
        nudge.values = [1, 1.04, 1]
        nudge.duration = 0.22
        nudge.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        stage.add(nudge, forKey: "nudge")
    }

    /// Colours as they look in `view`'s appearance. The shadows follow `shadowsFor` when given
    /// (a dark card on a light desktop wants the lighter shadows), else the view's appearance too.
    public func applyColors(for view: NSView, shadowsFor appearance: NSAppearance? = nil) {
        content.backgroundColor = SLTheme.cgColor(palette.fill, in: view)
        content.borderColor = SLTheme.cgColor(Self.increaseContrast() ? Self.contrastBorder : palette.border, in: view)
        content.borderWidth = Self.hairline(for: view)
        // The theme's floating shadows (a touch warm in light mode, black in dark), resolved in the
        // shadows' appearance; their alpha is the strength.
        let shadows = appearance ?? view.effectiveAppearance
        for (l, color) in [(contact, SLTheme.floatingContactShadow), (ambient, SLTheme.floatingAmbientShadow)] {
            var cg = color.cgColor
            shadows.performAsCurrentDrawingAppearance { cg = color.cgColor }
            l.shadowColor = cg
            l.shadowOpacity = 1
        }
    }

    /// The hairline under Increase Contrast.
    public static let contrastBorder = SLTheme.dynamic(light: SLTheme.warmBlack(0.55), dark: SLTheme.cream(0.55))

    /// One device pixel, in points, on `view`'s screen.
    public static func hairline(for view: NSView) -> CGFloat {
        1 / (view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2)
    }

    public static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Animates `key` of `layer` from `from` to the value it is given next, holding `from` for `delay` first.
    public static func animate(_ layer: CALayer, _ key: String, from: Any?, _ duration: CFTimeInterval,
                               _ timing: CAMediaTimingFunction = easeOut, after delay: CFTimeInterval = 0) {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.duration = duration
        a.timingFunction = timing
        if delay > 0 {
            a.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
            a.fillMode = .backwards
        }
        layer.add(a, forKey: key)
    }

    // MARK: Marks

    /// A status mark: `kind`'s drawn icon in a layer at `frame` (its colour is set with `tint`).
    /// The spinner turns while it shows; without `motion` it pulses instead.
    public static func mark(_ kind: SLStatusMark, frame: CGRect, scale: CGFloat, motion: Bool) -> CAShapeLayer {
        let l = CAShapeLayer()
        l.frame = frame
        l.contentsScale = scale
        l.path = kind.icon.path(in: l.bounds)
        guard kind == .progress else { return l }
        let still = !motion
        let spin = CABasicAnimation(keyPath: still ? "opacity" : "transform.rotation.z")
        spin.fromValue = still ? 1 : 0
        spin.toValue = still ? 0.35 : -2 * CGFloat.pi
        spin.duration = still ? 0.7 : 0.8
        spin.autoreverses = still
        spin.repeatCount = .infinity
        spin.timingFunction = CAMediaTimingFunction(name: still ? .easeInEaseOut : .linear)
        l.add(spin, forKey: "spin")
        return l
    }
}

/// What a status mark says: done, for information, a caution, a failure, or work under way.
public enum SLStatusMark: Sendable, Equatable {
    case success, info, warning, error, progress

    public var icon: SLIcon {
        switch self {
        case .success: .statusSuccess
        case .info: .statusInfo
        case .warning: .statusWarning
        case .error: .statusError
        case .progress: .spinner
        }
    }

    public var tint: NSColor {
        switch self {
        case .success: SLTheme.statusSuccess
        case .warning: SLTheme.statusWarning
        case .error: SLTheme.statusError
        case .info, .progress: SLTheme.info
        }
    }
}
