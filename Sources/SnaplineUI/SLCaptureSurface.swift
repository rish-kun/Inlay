import AppKit

/// The toast's floating surface (`SLFloatingSurface`) for the capture UI: the all-in-one mode bar,
/// the countdown, the overlay's size pill and the scrolling capture's panel. The look, shadows and
/// motion are `SLFloatingSurface`'s; this only adds what the overlay needs: it lives in plain layers
/// with no view of its own (over a frozen screenshot), takes its appearance and scale as given, and
/// moves by its position alone, so a pill that follows the pointer costs one property per move.
public enum SLCaptureSurface {
    /// The toast's corners (a 36 pt capsule).
    public static let cornerRadius: CGFloat = 18

    /// `color` (a kit colour, which differs by appearance) as it is in the light or dark appearance.
    @MainActor public static func resolve(_ color: NSColor, dark: Bool) -> CGColor {
        var out = color.cgColor
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance { out = color.cgColor }
        return out
    }

    @MainActor public static var reduceMotion: Bool { SLFloatingSurface.reduceMotion() }
}

/// One `SLFloatingSurface` in a layer of its own: `layer` is placed at the surface's frame (the
/// shadows spill outside it), and `body` is the surface, which clips what is put in it.
@MainActor
public final class SLCaptureSurfaceLayer {
    /// Positioned at `frame`; holds the surface's stage.
    public let layer = CALayer()
    public let surface: SLFloatingSurface
    /// The surface itself: fill, hairline, corners. Sublayers are clipped to it.
    public var body: CALayer { surface.content }
    public private(set) var frame: CGRect = .zero
    /// Carries the appearance the colours are resolved in (it is never shown).
    private let appearanceHost = NSView()

    public init(cornerRadius: CGFloat = SLCaptureSurface.cornerRadius) {
        surface = SLFloatingSurface(cornerRadius: cornerRadius)
        layer.actions = Self.still
        surface.stage.actions = Self.still
        surface.content.actions = Self.still
        layer.addSublayer(surface.stage)
        apply(dark: false, scale: 2)
    }

    private static let still: [String: any CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull(),
        "borderColor": NSNull(), "borderWidth": NSNull(), "contents": NSNull(), "sublayers": NSNull(), "anchorPoint": NSNull(),
    ]

    /// The toast's colours in the light or dark appearance (Increase Contrast's stronger hairline
    /// included), with a one-device-pixel hairline at `scale`.
    public func apply(dark: Bool, scale: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        appearanceHost.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        surface.applyColors(for: appearanceHost)
        surface.content.borderWidth = 1 / max(scale, 1)
        CATransaction.commit()
    }

    /// Places the surface. A move only moves `layer`; a new size re-lays the surface, and with
    /// `morph` the surface changes shape from the old frame as the toast does.
    public func setFrame(_ f: CGRect, morph: Bool = false) {
        guard f != frame else { return }
        let old = frame
        frame = f
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.frame = f
        if f.size != old.size {
            let local = CGRect(origin: .zero, size: f.size)
            let from = morph && !old.isEmpty && !SLCaptureSurface.reduceMotion ? old.offsetBy(dx: -f.minX, dy: -f.minY) : nil
            surface.setFrame(local, in: local, morphingFrom: from)
        }
        CATransaction.commit()
    }

    /// The toast's entrance: a fade, and with `motion` a short rise from slightly smaller. Run by the
    /// render server; nothing is left running here.
    public func appear(motion: Bool) { surface.appear(motion: motion) }

    /// The toast's exit (a fade, sinking a little with `motion`), then `done`.
    public func disappear(motion: Bool, done: @escaping @MainActor () -> Void) { surface.disappear(motion: motion, done: done) }

    /// Stops any appear or disappear and shows the surface at rest.
    public func settle() {
        surface.stage.removeAllAnimations()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        surface.stage.opacity = 1
        surface.stage.transform = CATransform3DIdentity
        CATransaction.commit()
    }
}
