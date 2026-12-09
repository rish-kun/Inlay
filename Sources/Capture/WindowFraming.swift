import CoreGraphics
import Imaging

/// Window captures with padding: the window (captured without macOS's shadow) centred on a canvas
/// `padding` points larger on every side, over a background or transparency, with a soft shadow of
/// our own when the shadow is on. Without padding the window keeps macOS's own shadow (or none),
/// as ScreenCaptureKit renders it.
public enum WindowFraming {
    public struct Options: Equatable, Sendable {
        /// The window's shadow (macOS's own without padding; a drawn one with padding).
        public var shadow: Bool
        /// Points around the window, 0 for none.
        public var padding: CGFloat
        /// The "No shadow, trimmed" background: the window alone, nothing around it.
        public var trimmed: Bool

        public init(shadow: Bool, padding: CGFloat, trimmed: Bool = false) {
            self.shadow = shadow
            self.padding = max(0, padding)
            self.trimmed = trimmed
        }

        /// ScreenCaptureKit should render macOS's shadow: only with the shadow on and no padding
        /// (padding draws its own, so the canvas is exactly the padding around the window).
        public var wantsNativeShadow: Bool { shadow && !framed && !trimmed }
        /// The window goes on a padded canvas.
        public var framed: Bool { padding > 0 && !trimmed }
    }

    /// The padded canvas for a `window` of that many pixels, at `scale` pixels per point.
    public static func canvasSize(window: CGSize, padding: CGFloat, scale: CGFloat) -> CGSize {
        let p = (padding * scale).rounded()
        return CGSize(width: window.width + 2 * p, height: window.height + 2 * p)
    }

    /// Where the window sits on that canvas (pixels): `padding` in from every edge.
    public static func windowRect(window: CGSize, padding: CGFloat, scale: CGFloat) -> CGRect {
        let p = (padding * scale).rounded()
        return CGRect(x: p, y: p, width: window.width, height: window.height)
    }

    /// The drawn shadow for a padding (points): soft and a little below the window like macOS's,
    /// but kept inside the padding so it is never cut off at the canvas edge.
    public static func shadow(padding: CGFloat) -> (blur: CGFloat, offsetY: CGFloat, alpha: CGFloat) {
        let blur = min(28, padding * 0.55)
        return (blur, -min(10, padding * 0.2), 0.42)
    }

    /// The window on its padded canvas over `fill` (transparent when nil); nil if a bitmap can't be made.
    public static func compose(window: CGImage, scale: CGFloat, options: Options, fill: WindowComposer.Fill?) -> CGImage? {
        let wsize = CGSize(width: window.width, height: window.height)
        let size = canvasSize(window: wsize, padding: options.padding, scale: scale)
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: rgbColorSpace(for: window),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let canvas = CGRect(origin: .zero, size: size)
        switch fill {
        case .solid(let c)?:
            ctx.setFillColor(CGColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1))
            ctx.fill(canvas)
        case .image(let img)?:
            let k = max(size.width / CGFloat(img.width), size.height / CGFloat(img.height))
            let iw = CGFloat(img.width) * k, ih = CGFloat(img.height) * k
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: (size.width - iw) / 2, y: (size.height - ih) / 2, width: iw, height: ih))
        case nil:
            break
        }
        let rect = windowRect(window: wsize, padding: options.padding, scale: scale)
        if options.shadow {
            // The shadow follows the window's own alpha, rounded corners and all.
            let sh = shadow(padding: options.padding)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: sh.offsetY * scale), blur: sh.blur * scale,
                          color: CGColor(gray: 0, alpha: sh.alpha))
            ctx.draw(window, in: rect)   // once: drawing it again would thicken any translucent edge
            ctx.restoreGState()
        } else {
            ctx.draw(window, in: rect)
        }
        return ctx.makeImage()
    }
}
