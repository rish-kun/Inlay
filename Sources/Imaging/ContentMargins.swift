import CoreGraphics

/// How much plain margin a screenshot has on each side: the rows (or columns) in from each edge
/// that are all the colour of that edge. A window captured with uneven desktop around it, or a
/// page with a wide empty column on one side, has more on one side than the other; a backdrop's
/// Auto-balance pads the other side by the difference so the content sits in the middle.
public struct ContentMargins: Equatable, Sendable {
    public var top, left, bottom, right: CGFloat

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        self.top = top; self.left = left; self.bottom = bottom; self.right = right
    }

    public static let zero = ContentMargins(top: 0, left: 0, bottom: 0, right: 0)

    /// Pixels further than this from a side's colour (per channel) end its margin.
    public static let tolerance = 10
    /// The image is read at most this many pixels on its long side: a margin is measured to a
    /// fraction of a percent, at a constant cost (~1 ms) whatever the capture's size.
    public static let maxSide = 640

    /// `rect` of `image`'s margins (image pixels, top-left origin), each at most half the rect.
    /// Zero all round for a rect of one colour (nothing to centre) or outside the image.
    public static func measure(_ image: CGImage, in rect: CGRect) -> ContentMargins {
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !r.isNull, r.width >= 4, r.height >= 4, let cropped = image.cropping(to: r) else { return .zero }
        let k = min(1, CGFloat(maxSide) / max(r.width, r.height))
        let w = max(2, Int((r.width * k).rounded())), h = max(2, Int((r.height * k).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return .zero }
        ctx.interpolationQuality = .low
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = data.assumingMemoryBound(to: UInt8.self)
        // The context's rows run bottom-up in memory order of CGContext's y-up space: row 0 is the top.
        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
            let i = (y * w + x) * 4
            return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]), Int(px[i + 3]))
        }
        func near(_ a: (Int, Int, Int, Int), _ b: (Int, Int, Int, Int)) -> Bool {
            abs(a.0 - b.0) <= tolerance && abs(a.1 - b.1) <= tolerance && abs(a.2 - b.2) <= tolerance && abs(a.3 - b.3) <= tolerance
        }
        /// Lines in from one edge that match that edge's colour throughout, up to half the image.
        func run(count: Int, length: Int, at: (Int, Int) -> (Int, Int)) -> Int {
            let ref = pixel(at(0, length / 2).0, at(0, length / 2).1)
            for line in 0..<(count / 2) {
                for i in 0..<length {
                    let (x, y) = at(line, i)
                    if !near(pixel(x, y), ref) { return line }
                }
            }
            return count / 2
        }
        let top = run(count: h, length: w) { line, i in (i, line) }
        let bottom = run(count: h, length: w) { line, i in (i, h - 1 - line) }
        let left = run(count: w, length: h) { line, i in (line, i) }
        let right = run(count: w, length: h) { line, i in (w - 1 - line, i) }
        // One colour throughout: no content to centre.
        if top >= h / 2 && bottom >= h / 2 { return .zero }
        let sx = r.width / CGFloat(w), sy = r.height / CGFloat(h)
        return ContentMargins(top: (CGFloat(top) * sy).rounded(), left: (CGFloat(left) * sx).rounded(),
                              bottom: (CGFloat(bottom) * sy).rounded(), right: (CGFloat(right) * sx).rounded())
    }
}
