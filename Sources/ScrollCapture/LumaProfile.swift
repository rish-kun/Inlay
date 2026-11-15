import CoreGraphics

/// A frame reduced to what matching needs: the luma of `columns` evenly spaced samples
/// on every row (about 1.6 MB for a 4K-tall frame at 256 columns, vs 33 MB of pixels).
public struct LumaProfile: Sendable {
    public let columns: Int
    public let height: Int
    /// Row-major: `rows[y * columns + x]`.
    public let rows: [UInt8]

    public init(columns: Int, height: Int, rows: [UInt8]) {
        self.columns = columns
        self.height = height
        self.rows = rows
    }

    /// From 8-bit BGRA pixels (a capture frame's buffer).
    public init(bgra: UnsafeRawPointer, width: Int, height: Int, bytesPerRow: Int, columns: Int = 256) {
        let cols = max(1, min(columns, width))
        var out = [UInt8](repeating: 0, count: cols * height)
        let px = bgra.assumingMemoryBound(to: UInt8.self)
        let xs = (0..<cols).map { Int((Double($0) + 0.5) * Double(width) / Double(cols)) * 4 }
        out.withUnsafeMutableBufferPointer { o in
            for y in 0..<height {
                let row = px + y * bytesPerRow
                for (k, x) in xs.enumerated() {
                    let b = Int(row[x]), g = Int(row[x + 1]), r = Int(row[x + 2])
                    o[y * cols + k] = UInt8((r * 77 + g * 150 + b * 29) >> 8)
                }
            }
        }
        self.init(columns: cols, height: height, rows: out)
    }

    public init(image: CGImage, columns: Int = 256) {
        let w = image.width, h = image.height
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        self.init(bgra: ctx.data!, width: w, height: h, bytesPerRow: ctx.bytesPerRow, columns: columns)
    }
}
