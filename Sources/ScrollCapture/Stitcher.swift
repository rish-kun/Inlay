import CoreGraphics
import Imaging

/// Builds the tall image from matched frames. Keeps only the new rows of each frame (as
/// their own small bitmaps), the first frame until its bands are known, and the latest
/// header or footer; composites once at the end.
public final class Stitcher {
    public let direction: ScrollDirection
    public let width: Int
    private let frameHeight: Int
    private var firstFrame: CGImage?
    /// Top to bottom.
    private var strips: [CGImage]
    private var header: CGImage?
    private var footer: CGImage?
    /// Fixed from the first match: changing bands between frames would skip or repeat rows,
    /// while a consistent (even over-counted) band always joins seamlessly.
    private var bands: (top: Int, bottom: Int)?
    /// Largest result, in bytes, before height is capped.
    public static let maxBytes = 800 * 1024 * 1024

    public init(first: CGImage, direction: ScrollDirection) {
        self.direction = direction
        width = first.width
        frameHeight = first.height
        firstFrame = first
        strips = [first]
    }

    public var height: Int { strips.reduce(0) { $0 + $1.height } + (header?.height ?? 0) + (footer?.height ?? 0) }

    private func rows(_ frame: CGImage, _ y0: Int, _ y1: Int) -> CGImage? {
        guard y1 > y0 else { return nil }
        return ImageCopy.region(frame, pixelRect: CGRect(x: 0, y: y0, width: frame.width, height: y1 - y0))
    }

    /// Adds the rows `frame` revealed; false when it adds nothing (no movement).
    @discardableResult
    public func append(_ frame: CGImage, match: ScrollMatch) -> Bool {
        guard match.shift > 0, frame.width == width, frame.height == frameHeight else { return false }
        let h = frameHeight
        if bands == nil {
            let b = (top: min(match.stickyTop, h / 2), bottom: min(match.stickyBottom, h / 2))
            bands = b
            if let first = firstFrame {
                switch direction {
                case .down: strips = [rows(first, 0, h - b.bottom)].compactMap { $0 }
                case .up: strips = [rows(first, b.top, h)].compactMap { $0 }
                }
            }
            firstFrame = nil
        }
        let b = bands!
        let moving = h - b.top - b.bottom
        let s = min(match.shift, moving)
        switch direction {
        case .down:
            guard let strip = rows(frame, h - b.bottom - s, h - b.bottom) else { return false }
            strips.append(strip)
            footer = rows(frame, h - b.bottom, h)
        case .up:
            guard let strip = rows(frame, b.top, b.top + s) else { return false }
            strips.insert(strip, at: 0)
            header = rows(frame, 0, b.top)
        }
        return true
    }

    /// The finished image, at most `maxHeight` px (and `maxBytes`) tall. The strips are
    /// released as it's drawn, so the peak is about one result plus the strips.
    public func composite(maxHeight: Int) -> CGImage? {
        let total = min(height, maxHeight, Self.maxBytes / max(width * 4, 1))
        guard total > 0, let space = strips.first.map(rgbColorSpace(for:)),
              let ctx = CGContext(data: nil, width: width, height: total, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        var y = 0   // from the top
        let parts = [header].compactMap { $0 } + strips + [footer].compactMap { $0 }
        strips = []
        header = nil
        footer = nil
        for part in parts where y < total {
            ctx.draw(part, in: CGRect(x: 0, y: total - y - part.height, width: part.width, height: part.height))
            y += part.height
        }
        return ctx.makeImage()
    }
}

/// When to stop a scrolling capture. The session decides manual captures with this, and paces
/// automatic ones with `AutoScrollPacer` (which shares its reasons).
public struct ScrollProgress {
    public enum Mode: Sendable { case auto, manual }
    /// `pointerAway`, `targetGone`: automatic scrolling without its HUD (the command line) waited
    /// too long for the pointer to come back over the region, or for the captured window to be
    /// under it again.
    public enum StopReason: Equatable, Sendable { case reachedEnd, lostTrack, maxHeight, pointerAway, targetGone }
    public enum Decision: Equatable, Sendable {
        case `continue`
        case stop(StopReason)
    }

    public let mode: Mode
    public let maxHeight: Int
    private var still = 0
    private var lost = 0

    public init(mode: Mode, maxHeight: Int) {
        self.mode = mode
        self.maxHeight = maxHeight
    }

    /// Records one scroll attempt's outcome (nil: no confident match) and the height so far.
    /// Auto: three attempts without movement mean the end; five lost frames in a row give up.
    /// Manual: only the height stops it; the user finishes.
    public mutating func record(_ match: ScrollMatch?, height: Int) -> Decision {
        if height >= maxHeight { return .stop(.maxHeight) }
        guard mode == .auto else { return .continue }
        guard let match else {
            lost += 1
            return lost >= 5 ? .stop(.lostTrack) : .continue
        }
        lost = 0
        if match.shift == 0 {
            still += 1
            return still >= 3 ? .stop(.reachedEnd) : .continue
        }
        still = 0
        return .continue
    }
}
