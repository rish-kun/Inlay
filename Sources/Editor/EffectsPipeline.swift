import Annotations
import CoreGraphics
import Foundation

/// Renders the editor's effects stack off the main thread and keeps the result, so the canvas
/// shows the effected screenshot and an export reuses it instead of rendering again.
///
/// One render runs at a time. A request made while one runs waits in a single slot, replacing any
/// request already waiting there, so a slider dragged faster than renders finish still ends on
/// its last position and never builds a queue. While a slider moves, large images render at a
/// reduced size (`previewPixels`); its release renders at full size. Nothing runs between requests.
@MainActor
final class EffectsPipeline {
    /// What a render was made from. Lengths depend on `scale`; only a vignette depends on the crop
    /// (`frame` is nil otherwise, so a crop doesn't render the rest again).
    struct Key: Equatable, Sendable {
        var base: ObjectIdentifier
        var effects: [ImageEffect]
        var scale: CGFloat
        var frame: CGRect?
    }

    /// A slider preview renders at most this many pixels: small enough to keep up with a drag on
    /// a 5K capture, large enough that most screenshots preview at their full size.
    static let previewPixels = 4_000_000

    /// Shows a render on the canvas (nil: the base image, no effects).
    var onPicture: ((CGImage?) -> Void)?

    /// The last full-size render and what it was made from: what exports use.
    private(set) var full: (key: Key, image: CGImage)?
    /// What the canvas shows now, and whether that is the full-size render.
    private(set) var shownKey: Key?
    private var shownIsFull = false
    private var running = false
    /// The render under way: what it's of, and whether it's a full-size one.
    private var runningJob: (key: Key, full: Bool)?
    /// What the canvas should end up showing (nil: no effects). A render of anything else that
    /// finishes late is dropped, rather than showing effects since cleared.
    private var desired: Key?
    private var waiting: (key: Key, base: CGImage, frame: CGRect, interactive: Bool)?
    /// The base scaled down for previews, kept while the base is the same image.
    private var smallBase: (id: ObjectIdentifier, image: CGImage)?
    private let queue = DispatchQueue(label: "inlay.effects", qos: .userInitiated)

    /// The key for rendering `effects` over `base`; nil when none of them draws anything.
    static func key(base: CGImage, effects: [ImageEffect], scale: CGFloat, frame: CGRect) -> Key? {
        let visible = effects.filter(\.isVisible)
        guard !visible.isEmpty else { return nil }
        return Key(base: ObjectIdentifier(base), effects: visible, scale: scale,
                   frame: visible.contains { $0.kind.dependsOnFrame } ? frame : nil)
    }

    /// The full-size picture for `effects` over `base`, if the last render made it (else nil:
    /// the caller renders it, `Exporter.picture`).
    func picture(base: CGImage, effects: [ImageEffect], scale: CGFloat, frame: CGRect) -> CGImage? {
        guard let key = Self.key(base: base, effects: effects, scale: scale, frame: frame) else { return base }
        return full?.key == key ? full?.image : nil
    }

    /// Brings the canvas up to `effects` over `base`. `interactive`: a slider is moving, so a large
    /// image renders small. `frame` is what the crop shows (image pixels), as `Exporter.picture` takes it.
    func update(base: CGImage, effects: [ImageEffect], scale: CGFloat, frame: CGRect, interactive: Bool) {
        let key = Self.key(base: base, effects: effects, scale: scale, frame: frame)
        desired = key
        guard let key else {
            waiting = nil
            full = nil
            smallBase = nil
            if shownKey != nil { shownKey = nil; onPicture?(nil) }
            return
        }
        if shownKey == key, shownIsFull || interactive { waiting = nil; return }
        if let r = runningJob, r.key == key, r.full || interactive { waiting = nil; return }
        if !interactive, let full, full.key == key {
            waiting = nil
            show(full.image, key: key, isFull: true)
            return
        }
        // The canvas must never show another image's effects (a rotate or rasterize swapped the
        // base): until the render lands, it shows the base itself.
        if let shownKey, shownKey.base != key.base { self.shownKey = nil; onPicture?(nil) }
        waiting = (key, base, frame, interactive)
        startNext()
    }

    /// Renders the waiting request, if any and none is running.
    private func startNext() {
        guard !running, let job = waiting else { return }
        waiting = nil
        running = true
        let pixels = job.base.width * job.base.height
        let small = job.interactive && pixels > Self.previewPixels
        let source: CGImage
        if small, let s = smallBase, s.id == job.key.base {
            source = s.image
        } else {
            source = job.base
        }
        let needsSmall = small && source === job.base
        runningJob = (job.key, !small)
        let key = job.key
        let render = Render(source: source, effects: key.effects, scale: key.scale, frame: job.frame, fullWidth: job.base.width,
                            downscale: needsSmall ? (Double(Self.previewPixels) / Double(max(pixels, 1))).squareRoot() : nil)
        queue.async { [weak self] in
            let out = render.run()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.running = false
                    self.runningJob = nil
                    if needsSmall, let smallImage = out.source { self.smallBase = (key.base, smallImage) }
                    if let result = out.image, let desired = self.desired, desired.base == key.base {
                        if !small { self.full = (key, result) }
                        // Shown even if the slider has moved on since: it's closer than what showed before,
                        // and the newer render replaces it as soon as it lands.
                        self.show(result, key: key, isFull: !small)
                    }
                    self.startNext()
                }
            }
        }
    }

    private func show(_ image: CGImage, key: Key, isFull: Bool) {
        shownKey = key
        shownIsFull = isFull
        onPicture?(image)
    }

    /// Whether a render is running or waiting (for tests and the self-test report).
    var isBusy: Bool { running || waiting != nil }
}

/// One render's inputs, handed to the render queue. Images are immutable, so sharing them is safe.
struct Render: @unchecked Sendable {
    var source: CGImage
    var effects: [ImageEffect]
    var scale: CGFloat
    var frame: CGRect
    /// The base's width, which `source` may be a scaled-down copy of.
    var fullWidth: Int
    /// Scale `source` down by this first (a preview of a large image).
    var downscale: Double?

    struct Output: @unchecked Sendable {
        /// The picture source the effects were drawn on (the scaled-down copy, worth keeping).
        var source: CGImage?
        var image: CGImage?
    }

    func run() -> Output {
        guard let base = downscale.map({ EffectRenderer.downscaled(source, by: $0) }) ?? source else { return Output() }
        let f = CGFloat(base.width) / CGFloat(fullWidth)
        let image = EffectRenderer.apply(Self.effects(effects, scaledBy: f), to: base, scale: scale * f, frame: Self.scaled(frame, by: f))
        return Output(source: base, image: image)
    }

    /// The effects for a picture `f` times the base's size. Lengths in points follow `scale`; the
    /// one thing in image pixels, Focus's area, is scaled here, so a preview keeps it where the
    /// full-size render does. (Angles, percentages and colours don't depend on size.)
    static func effects(_ effects: [ImageEffect], scaledBy f: CGFloat) -> [ImageEffect] {
        guard f != 1 else { return effects }
        return effects.map { e in
            var e = e
            e.rect = e.rect.map { scaled($0, by: f) }
            return e
        }
    }

    static func scaled(_ r: CGRect, by f: CGFloat) -> CGRect {
        CGRect(x: r.minX * f, y: r.minY * f, width: r.width * f, height: r.height * f)
    }
}
