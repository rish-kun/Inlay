import CoreGraphics
import Foundation

/// One step of a document's effects stack (Image ▸ Effects): a whole-picture treatment of the
/// screenshot's pixels, applied under the annotations (which stay crisp) and before the backdrop
/// frames it. The stack runs top to bottom, each effect on the last one's result. Values, not
/// pixels: the document keeps only these, and every render derives the pixels again from the
/// base image, so effects stay editable, undoable and identical between the canvas and an export.
///
/// One flat set of parameters serves every kind (each kind reads only those it lists in
/// `parameters`), so the editor's sliders and the command line's flags are the same for all.
/// Lengths are in points, scaled by the capture's pixels per point, so an effect looks the same on
/// a Retina capture as on a 1× one.
public struct ImageEffect: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case motionBlur = "motion-blur"
        case grain
        case dither
        case halftone
        case chromaticAberration = "chromatic-aberration"
        case vignette
        /// Everything but one area (`rect`) blurred and a little dimmed: attention on that area.
        case focus
        /// The picture fading out toward one edge of the crop, into `color` or what's behind it.
        case fade

        public var title: String {
            switch self {
            case .motionBlur: "Motion Blur"
            case .grain: "Grain"
            case .dither: "Dither"
            case .halftone: "Halftone"
            case .chromaticAberration: "Colour Fringe"
            case .vignette: "Vignette"
            case .focus: "Focus"
            case .fade: "Fade"
            }
        }

        /// The sliders this kind has, in the order they show.
        public var parameters: [ParameterSpec] {
            switch self {
            case .motionBlur:
                [ParameterSpec(.amount, "Amount", 0...100, default: 16, unit: .points), ParameterSpec(.angle, "Angle", 0...359, default: 0, unit: .degrees)]
            case .grain:
                [ParameterSpec(.amount, "Amount", 0...100, default: 30, unit: .percent),
                 ParameterSpec(.size, "Size", 0.5...4, default: 1, unit: .points, step: 0.5)]
            case .dither:
                [ParameterSpec(.size, "Pixel", 1...8, default: 1, unit: .points)]
            case .halftone:
                [ParameterSpec(.size, "Dot", 3...24, default: 6, unit: .points), ParameterSpec(.angle, "Angle", 0...90, default: 45, unit: .degrees)]
            case .chromaticAberration:
                [ParameterSpec(.amount, "Amount", 0...20, default: 3, unit: .points), ParameterSpec(.angle, "Angle", 0...359, default: 0, unit: .degrees)]
            case .vignette:
                [ParameterSpec(.amount, "Amount", 0...100, default: 45, unit: .percent), ParameterSpec(.size, "Size", 0...100, default: 60, unit: .percent)]
            case .focus:
                [ParameterSpec(.amount, "Blur", 0...40, default: 10, unit: .points), ParameterSpec(.size, "Dim", 0...80, default: 15, unit: .percent)]
            case .fade:
                [ParameterSpec(.size, "Length", 5...100, default: 35, unit: .percent), ParameterSpec(.amount, "Strength", 0...100, default: 100, unit: .percent),
                 ParameterSpec(.angle, "Edge", 0...359, default: 270, unit: .degrees)]
            }
        }

        /// Whether the result depends on what the crop shows (a vignette darkens the crop's edges,
        /// not the whole image's), so a new crop renders it again.
        public var dependsOnFrame: Bool { self == .vignette || self == .fade || self == .focus }
    }

    public enum Parameter: String, CaseIterable, Sendable { case amount, angle, size }

    public enum Unit: Sendable { case points, percent, degrees }

    /// A slider: what it sets, its label, range, starting value and unit; values snap to `step`.
    public struct ParameterSpec: Sendable, Equatable {
        public var parameter: Parameter
        public var title: String
        public var range: ClosedRange<Double>
        public var defaultValue: Double
        public var unit: Unit
        public var step: Double
        public init(_ parameter: Parameter, _ title: String, _ range: ClosedRange<Double>, default d: Double, unit: Unit, step: Double = 1) {
            self.parameter = parameter
            self.title = title
            self.range = range
            self.defaultValue = d
            self.unit = unit
            self.step = step
        }

        /// `v` within the range, on a step.
        public func clamped(_ v: Double) -> Double {
            let snapped = (v / step).rounded() * step
            return min(max(snapped, range.lowerBound), range.upperBound)
        }

        /// The value as the editor shows it beside its slider: "16 pt", "30%", "45°".
        public func text(_ v: Double) -> String {
            let n = step < 1 && v.rounded() != v ? String(format: "%.1f", v) : String(Int(v.rounded()))
            switch unit {
            case .points: return "\(n) pt"
            case .percent: return "\(n)%"
            case .degrees: return "\(n)°"
            }
        }
    }

    /// Dither's colours. Mono and grays run from an ink to a paper (the app's neutrals, not pure
    /// black and white, which read harsh on screen); the colour palettes reduce each channel.
    public enum Palette: String, Codable, CaseIterable, Sendable {
        case mono, gray, color, retro

        public var title: String {
            switch self {
            case .mono: "1-bit"
            case .gray: "4 Grays"
            case .color: "64 Colours"
            case .retro: "8 Colours"
            }
        }
    }

    /// Ordered dithering keeps a regular, screen-like pattern; error diffusion looks more organic.
    public enum DitherMethod: String, Codable, CaseIterable, Sendable {
        case bayer
        case floydSteinberg = "floyd-steinberg"

        public var title: String {
            switch self {
            case .bayer: "Ordered"
            case .floydSteinberg: "Diffusion"
            }
        }
    }

    public var id: UUID
    public var kind: Kind
    /// Off keeps the effect and its settings in the stack without drawing it.
    public var enabled: Bool
    public var amount: Double
    /// Degrees, counterclockwise from pointing right, as the picture shows it.
    public var angle: Double
    public var size: Double
    public var palette: Palette
    public var method: DitherMethod
    /// Focus: the area kept sharp, in image pixels (top-left origin); nil keeps the middle of the
    /// crop (its central half each way).
    public var rect: CGRect?
    /// Fade: the colour faded into; nil fades to transparent, so whatever is behind the picture
    /// (the backdrop's background) shows through.
    public var color: RGBAColor?

    /// A `kind` with its default settings.
    public init(_ kind: Kind, id: UUID = UUID()) {
        self.id = id
        self.kind = kind
        enabled = true
        amount = 0
        angle = 0
        size = 0
        palette = .mono
        method = .bayer
        for p in kind.parameters { self[p.parameter] = p.defaultValue }
    }

    public subscript(_ p: Parameter) -> Double {
        get {
            switch p {
            case .amount: amount
            case .angle: angle
            case .size: size
            }
        }
        set {
            switch p {
            case .amount: amount = newValue
            case .angle: angle = newValue
            case .size: size = newValue
            }
        }
    }

    /// Sets `p` within its range (on a step); parameters this kind doesn't have are ignored.
    public mutating func set(_ p: Parameter, _ v: Double) {
        guard let spec = kind.parameters.first(where: { $0.parameter == p }) else { return }
        self[p] = spec.clamped(v)
    }

    /// Whether it changes any pixel: on, and not at a strength that draws nothing.
    public var isVisible: Bool {
        guard enabled else { return false }
        switch kind {
        case .motionBlur, .grain, .chromaticAberration, .vignette: return amount > 0
        case .dither, .halftone: return true
        case .focus: return amount > 0 || size > 0
        case .fade: return amount > 0 && size > 0
        }
    }

    /// The area a focus keeps sharp within `frame` (the crop, image pixels): its own, or the
    /// middle of the frame.
    public func focusRect(in frame: CGRect) -> CGRect {
        rect ?? frame.insetBy(dx: frame.width / 4, dy: frame.height / 4)
    }

    /// The effect after a quarter turn of the image (`EditOp.rotate`): directions turn with the
    /// picture, so a blur along a slanted line stays along it.
    public func rotated(clockwise: Bool, imageSize: CGSize? = nil) -> ImageEffect {
        var e = self
        if let r = rect, let imageSize { e.rect = AnnotationEditing.rotated(r, clockwise: clockwise, imageSize: imageSize) }
        switch kind {
        case .motionBlur, .chromaticAberration, .fade:
            e.angle = (angle + (clockwise ? -90 : 90)).truncatingRemainder(dividingBy: 360)
            if e.angle < 0 { e.angle += 360 }
        case .grain, .dither, .halftone, .vignette, .focus:
            break   // a halftone screen repeats every 90°
        }
        return e
    }

    private enum CodingKeys: String, CodingKey { case id, kind, enabled, amount, angle, size, palette, method, rect, color }

    /// Missing fields take the kind's defaults, so a hand-written or older archive still opens.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(Kind.self, forKey: .kind), id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID())
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        amount = try c.decodeIfPresent(Double.self, forKey: .amount) ?? amount
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? angle
        size = try c.decodeIfPresent(Double.self, forKey: .size) ?? size
        palette = try c.decodeIfPresent(Palette.self, forKey: .palette) ?? palette
        method = try c.decodeIfPresent(DitherMethod.self, forKey: .method) ?? method
        rect = try c.decodeIfPresent(CGRect.self, forKey: .rect)
        color = try c.decodeIfPresent(RGBAColor.self, forKey: .color)
    }
}
