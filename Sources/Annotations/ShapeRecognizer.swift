import CoreGraphics

/// Turns a freehand stroke into the shape it looks like: a line, a rectangle or an oval
/// (Shottr-style shape correction). Returns nil when it doesn't fit any of them well.
public enum ShapeRecognizer {
    public static func recognize(_ pts: [CGPoint]) -> Shape? {
        guard pts.count >= 3, let first = pts.first, let last = pts.last else { return nil }
        let box = pts.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        let diag = hypot(box.width, box.height)
        guard diag >= 10 else { return nil }
        var length: CGFloat = 0
        for i in 1..<pts.count { length += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y) }

        // A line: nothing strays more than 4% of its length from the chord.
        let chord = hypot(last.x - first.x, last.y - first.y)
        if chord >= 10, length <= chord * 1.3 {
            let maxDev = pts.map { distance($0, toLineFrom: first, to: last) }.max() ?? 0
            if maxDev < chord * 0.04 { return .line(from: first, to: last) }
        }

        // Closed shapes: the stroke ends near its start and is about as long as the outline.
        guard hypot(last.x - first.x, last.y - first.y) < diag * 0.15, box.width >= 8, box.height >= 8 else { return nil }
        let a = box.width / 2, b = box.height / 2, c = CGPoint(x: box.midX, y: box.midY)
        let ellipse = pts.map { p -> CGFloat in
            let rn = hypot((p.x - c.x) / a, (p.y - c.y) / b)
            return abs(rn - 1) * (a + b) / 2
        }
        let rect = pts.map { p in min(abs(p.x - box.minX), abs(p.x - box.maxX), abs(p.y - box.minY), abs(p.y - box.maxY)) }
        let ellipsePerimeter = CGFloat.pi * (3 * (a + b) - ((3 * a + b) * (a + 3 * b)).squareRoot())
        let rectPerimeter = 2 * (box.width + box.height)

        func score(_ residuals: [CGFloat], perimeter: CGFloat) -> CGFloat? {
            let mean = residuals.reduce(0, +) / CGFloat(residuals.count)
            guard mean < diag * 0.06, (residuals.max() ?? 0) < diag * 0.12,
                  (0.8...1.4).contains(length / perimeter) else { return nil }
            return mean
        }
        switch (score(ellipse, perimeter: ellipsePerimeter), score(rect, perimeter: rectPerimeter)) {
        case (let e?, let r?): return e <= r ? .oval(box) : .rect(box)
        case (_?, nil): return .oval(box)
        case (nil, _?): return .rect(box)
        default: return nil
        }
    }

    private static func distance(_ p: CGPoint, toLineFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        return abs(dy * p.x - dx * p.y + b.x * a.y - b.y * a.x) / len
    }
}
