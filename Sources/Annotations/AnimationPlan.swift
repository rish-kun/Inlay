import CoreGraphics

/// Seconds in, a camera in unscaled export pixels and a prefix of the document out.
/// Only the last visible annotation can be partway through its entrance. `visible` counts the
/// annotations that take turns: every one but the concealments, which are always shown.
public struct AnimationPlan: Sendable {
    public enum Speed: Sendable { case relaxed, normal, quick }

    public struct Frame: Equatable, Sendable {
        public let camera: CGRect
        public let visible: Int
        public let lastProgress: CGFloat

        public func progress(at index: Int) -> CGFloat {
            guard index >= 0, index < visible else { return 0 }
            return index == visible - 1 ? lastProgress : 1
        }
    }

    public let duration: Double
    private let canvas: CGRect
    private let target: CGRect
    private let count: Int
    private let beat: Double
    private let start: Double
    private let finish: Double
    private let step: Double

    public init(document: EditorDocument, zoom: Bool = true, speed: Speed = .normal) {
        canvas = CGRect(origin: .zero, size: document.canvasSize)
        target = zoom ? Self.focus(document, canvas) : canvas
        // Concealments show from the first frame (see Exporter.drawAnnotations), so only the
        // rest take turns.
        count = document.annotations.filter { !$0.shape.isConceal }.count
        let pace: Double = switch speed { case .relaxed: 1.4; case .normal: 1; case .quick: 0.65 }
        beat = 0.35 * pace
        start = beat + (zoom ? 0.45 * pace : 0)
        let sequence = 0.55 * Double(count) * pace
        finish = min(10.5, start + max(zoom || count == 0 ? 1.1 * pace : 0, sequence))
        step = min(0.55 * pace, (finish - start) / Double(max(1, count)))
        duration = finish + 1.5
    }

    public func frame(at seconds: Double) -> Frame {
        func ease(_ t: Double) -> CGFloat {
            let u = min(1, max(0, t))
            return u * u * (3 - 2 * u)
        }
        let t = ease((seconds - beat) / (finish - beat))
        let camera = CGRect(x: target.minX * t, y: target.minY * t,
                            width: canvas.width + (target.width - canvas.width) * t,
                            height: canvas.height + (target.height - canvas.height) * t)
        guard count > 0, seconds > start else { return Frame(camera: camera, visible: 0, lastProgress: 0) }
        let position = min(Double(count), (seconds - start) / step)
        let visible = Int(position.rounded(.up))
        // Leave a little space between entrances.
        return Frame(camera: camera, visible: visible, lastProgress: ease((position - Double(visible - 1)) / 0.8))
    }

    private static func focus(_ d: EditorDocument, _ canvas: CGRect) -> CGRect {
        guard !canvas.isEmpty else { return canvas }
        let image = d.backdropLayout?.image(inset: ((d.backdrop?.inset ?? 0) * d.scale).rounded()).origin ?? .zero
        var region = CGRect.null
        for a in d.annotations {
            var r = AnnotationGeometry.bounds(a, scale: d.scale)
            if let clip = d.clips[a.id] { r = r.intersection(clip) }
            region = region.union(r.intersection(d.canvasRect))
        }
        if region.isNull {
            region = CGRect(x: canvas.midX, y: canvas.midY, width: 0, height: 0)
        } else {
            region = region.offsetBy(dx: image.x - d.canvasRect.minX, dy: image.y - d.canvasRect.minY)
        }
        let pad = min(canvas.width, canvas.height) * 0.06
        let padded = region.insetBy(dx: -pad, dy: -pad).intersection(canvas)
        let fraction = min(1, max(1 / 1.12, padded.width / canvas.width, padded.height / canvas.height))
        let w = canvas.width * fraction, h = canvas.height * fraction
        return CGRect(x: min(max(0, padded.midX - w / 2), canvas.width - w),
                      y: min(max(0, padded.midY - h / 2), canvas.height - h), width: w, height: h)
    }
}

extension Shape {
    /// Shorten the geometry, leaving arrowheads, line styles and freehand smoothing to the
    /// normal renderer. Split a quadratic with de Casteljau so its tip follows the curve.
    func drawn(to t: CGFloat) -> Shape {
        func mix(_ a: CGPoint, _ b: CGPoint, _ p: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p)
        }
        switch self {
        case .line(let a, let b): return .line(from: a, to: mix(a, b, t))
        case .arrow(let a, let b, nil): return .arrow(from: a, to: mix(a, b, t))
        case .arrow(let a, let b, let c?):
            let first = mix(a, c, t)
            return .arrow(from: a, to: mix(first, mix(c, b, t), t), control: first)
        case .freehand(let points) where points.count > 1:
            let lengths = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
            var left = lengths.reduce(0, +) * t
            for (i, length) in lengths.enumerated() {
                if length > 0, left <= length {
                    return .freehand(Array(points[...i]) + [mix(points[i], points[i + 1], left / length)])
                }
                left -= length
            }
            return self
        default: return self
        }
    }
}
