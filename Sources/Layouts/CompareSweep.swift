import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// The slider as a short looping GIF: the divider sweeps across and back, for a PR description
// where a still can't show both states. ImageIO's GIF encoder is built in, so it costs no
// dependency; frames are drawn small (GIFs of full Retina screens get huge).

public enum CompareSweep {
    /// Frames for one sweep there and back, eased, with a short hold at each end.
    public static func positions(frames: Int = 40) -> [Double] {
        let n = max(frames / 2, 4)
        let lo = 0.06, hi = 0.94
        // Smoothstep easing: slow at the ends, so each state is readable before it moves.
        let there = (0..<n).map { i -> Double in
            let t = Double(i) / Double(n - 1)
            return lo + (hi - lo) * t * t * (3 - 2 * t)
        }
        let hold = 6
        return [Double](repeating: lo, count: hold) + there + [Double](repeating: hi, count: hold) + there.reversed()
    }

    /// Writes the sweep to `url` (a GIF, at most `maxSide` pixels on its longest side). Returns the
    /// frame size, or nil when the frames or the file couldn't be made.
    @discardableResult
    public static func writeGIF(before: CGImage, after: CGImage, options: CompareOptions, to url: URL,
                                maxSide: CGFloat = 960, frameDelay: Double = 0.04) -> CGSize? {
        var o = options
        o.mode = .slider
        // Shrink the inputs once, not every frame.
        let full = CompareRenderer.size(before: CGSize(width: before.width, height: before.height),
                                        after: CGSize(width: after.width, height: after.height), options: o)
        let k = min(1, maxSide / max(full.width, full.height, 1))
        let b = k < 1 ? LayoutFiles.proxy(LayoutImage(image: before, scale: 1), maxSide: CGFloat(before.width.max(before.height)) * k).image : before
        let a = k < 1 ? LayoutFiles.proxy(LayoutImage(image: after, scale: 1), maxSide: CGFloat(after.width.max(after.height)) * k).image : after
        o.scale = max(o.scale * k, 0.5)
        let positions = positions()
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, positions.count, nil) else { return nil }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frameDelay,
                                                          kCGImagePropertyGIFUnclampedDelayTime: frameDelay]] as CFDictionary
        var size: CGSize?
        for p in positions {
            o.position = p
            guard let frame = CompareRenderer.render(before: b, after: a, options: o)?.image else { return nil }
            size = CGSize(width: frame.width, height: frame.height)
            CGImageDestinationAddImage(dest, frame, frameProps)
        }
        return CGImageDestinationFinalize(dest) ? size : nil
    }
}

private extension Int {
    func max(_ other: Int) -> Int { Swift.max(self, other) }
}
