import CoreGraphics

/// The one place that converts between AppKit (bottom-left) and CoreGraphics (top-left) coordinates.
public enum ScreenGeometry {
    public static func appKitToCG(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    public static func cgToAppKit(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        // The flip is its own inverse.
        appKitToCG(r, primaryHeight: primaryHeight)
    }

    /// `r` is in display-local points (bottom-left origin). Returns the top-left pixel
    /// rect in that display's capture, rounded outward to whole pixels.
    public static func pixelRect(forLocal r: CGRect, in display: DisplayInfo) -> CGRect {
        let s = display.scale
        let minX = (r.minX * s).rounded(.down)
        let maxX = (r.maxX * s).rounded(.up)
        let minY = ((display.appKitFrame.height - r.maxY) * s).rounded(.down)
        let maxY = ((display.appKitFrame.height - r.minY) * s).rounded(.up)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
