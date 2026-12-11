import AppKit
import Annotations
import Imaging

/// The canvas's device, when the backdrop has one (as `Exporter.drawOnDevice` draws it): behind the
/// screenshot, the device's shadows and the screen's bars of edge colour; over the screenshot but
/// under the annotations, the device itself, so an annotation reaching past the crop breaks out
/// over it; and a mask that rounds the screenshot to the screen's corners.
@MainActor
final class CanvasDeviceLayers {
    /// At the canvas root, in view points (y up), under the content.
    let back = CALayer()
    private let screenFill = CAShapeLayer()
    private var shadowLayers: [CALayer] = []
    /// Inside the content layer (image pixels, y down), just above the screenshot.
    let front = CALayer()
    /// The screenshot's clip, rounded to the screen.
    private let imageMask = CAShapeLayer()
    /// What the front and shadows were drawn for, so a padding drag only moves them.
    private var drawn: (geometry: DeviceGeometry, finish: DeviceFrame.Finish, shadow: Double)?
    private var shadows: [(image: CGImage, rect: CGRect)] = []

    /// The device drawing's longest side on the canvas: a bezel needs no more detail than a sharp
    /// screen shows, and a full-size drawing of a large capture's device would cost tens of MB.
    static let maxFrontSide: CGFloat = 2800

    init() {
        let quiet: [String: any CAAction] = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "hidden": NSNull(), "path": NSNull(),
                                             "fillColor": NSNull(), "frame": NSNull(), "sublayers": NSNull(), "transform": NSNull()]
        for l in [back, screenFill, front, imageMask] as [CALayer] { l.actions = quiet }
        back.anchorPoint = .zero
        back.isHidden = true
        back.addSublayer(screenFill)
        front.isHidden = true
        front.contentsGravity = .resize
    }

    /// Shows `layout`'s device (nil: hides everything) on a canvas view of `bounds`, `scale` canvas
    /// pixels per view point; `toContent` turns canvas pixels into the content layer's image pixels;
    /// `imageClip` is the screenshot's clip (in the content layer), which gets the screen's rounded mask.
    func update(_ layout: BackdropLayout?, backdrop: Backdrop?, edgeColor: CGColor?, bounds: CGRect, scale: CGFloat,
                toContent: CGPoint, imageClip: CALayer) {
        guard let device = layout?.device, let backdrop else {
            back.isHidden = true
            front.isHidden = true
            if imageClip.mask === imageMask { imageClip.mask = nil }
            return
        }
        let g = device.geometry
        // Canvas pixels (y down) to view points (y up).
        let toView = CGAffineTransform(a: 1 / scale, b: 0, c: 0, d: -1 / scale, tx: 0, ty: bounds.height)
        func viewFrame(_ r: CGRect) -> CGRect { r.applying(toView) }
        if drawn?.geometry != g || drawn?.finish != device.frame.finish || drawn?.shadow != backdrop.shadow {
            front.contents = Self.frontImage(g, finish: device.frame.finish)
            shadows = BackdropRenderer.deviceShadows(PlacedDevice(frame: device.frame, geometry: g, origin: .zero), shadow: backdrop.shadow)
            drawn = (g, device.frame.finish, backdrop.shadow)
        }
        back.isHidden = false
        back.frame = bounds
        while shadowLayers.count < shadows.count {
            let l = CALayer()
            l.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "hidden": NSNull()]
            back.insertSublayer(l, below: screenFill)
            shadowLayers.append(l)
        }
        for (i, l) in shadowLayers.enumerated() {
            l.isHidden = i >= shadows.count
            guard i < shadows.count else { continue }
            l.contents = shadows[i].image
            l.frame = viewFrame(shadows[i].rect.offsetBy(dx: device.origin.x, dy: device.origin.y))
        }
        // The screen's bars, in view points.
        var flip = toView
        screenFill.frame = back.bounds
        screenFill.path = device.screenPath.copy(using: &flip)
        screenFill.fillColor = edgeColor ?? CGColor(gray: 0, alpha: 1)
        front.isHidden = false
        front.frame = CGRect(origin: CGPoint(x: device.origin.x + toContent.x, y: device.origin.y + toContent.y), size: g.size)
        // The clip's own space is image pixels from its top-left (y down, as the content layer is flipped).
        var shift = CGAffineTransform(translationX: toContent.x - imageClip.frame.minX, y: toContent.y - imageClip.frame.minY)
        imageMask.frame = imageClip.bounds
        imageMask.path = device.screenPath.copy(using: &shift)
        if imageClip.mask !== imageMask { imageClip.mask = imageMask }
    }

    /// The device drawn over a transparent screen, upright, at most `maxFrontSide` on its long side.
    static func frontImage(_ g: DeviceGeometry, finish: DeviceFrame.Finish) -> CGImage? {
        let k = min(1, maxFrontSide / max(g.size.width, g.size.height, 1))
        let w = Int((g.size.width * k).rounded(.up)), h = Int((g.size.height * k).rounded(.up))
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: k, y: -k)
        DeviceRenderer.drawFront(g, finish: finish, pixel: 1 / k, in: ctx)
        return ctx.makeImage()
    }
}
