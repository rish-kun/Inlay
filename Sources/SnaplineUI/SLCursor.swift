import AppKit

/// Drawn pointer cursors. Each image is drawn lazily, at whatever scale the screen asks for,
/// the first time it's shown, and kept for the app's life.
@MainActor
public enum SLCursor {
    /// Area selection: a thin white cross with a dark rim and an open centre, so the pixel under
    /// the hot spot stays visible.
    public static let crosshair: NSCursor = {
        let side: CGFloat = 23, c = side / 2
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let arms = CGMutablePath()
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                arms.move(to: CGPoint(x: c + dx * 3, y: c + dy * 3))
                arms.addLine(to: CGPoint(x: c + dx * 10, y: c + dy * 10))
            }
            ctx.setLineCap(.butt)
            ctx.addPath(arms); ctx.setStrokeColor(NSColor(white: 0, alpha: 0.6).cgColor); ctx.setLineWidth(3); ctx.strokePath()
            ctx.addPath(arms); ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1); ctx.strokePath()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: c, y: c))
    }()

    /// Window selection: a small camera, as macOS's own screenshot tool shows, white with a dark rim.
    public static let window: NSCursor = {
        let w: CGFloat = 24, h: CGFloat = 20
        let image = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let body = CGMutablePath()
            body.addRoundedRect(in: CGRect(x: 2.5, y: 2.5, width: 19, height: 12.5), cornerWidth: 2.5, cornerHeight: 2.5)
            body.addRoundedRect(in: CGRect(x: 8, y: 13, width: 8, height: 4.5), cornerWidth: 1.5, cornerHeight: 1.5)
            let lens = CGPath(ellipseIn: CGRect(x: 8, y: 4.5, width: 8, height: 8), transform: nil)
            ctx.addPath(body); ctx.setStrokeColor(NSColor(white: 0, alpha: 0.6).cgColor); ctx.setLineWidth(2); ctx.strokePath()
            ctx.addPath(body); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
            ctx.addPath(lens); ctx.setFillColor(NSColor(white: 0.15, alpha: 1).cgColor); ctx.fillPath()
            ctx.fill(CGRect(x: 17.5, y: 11.5, width: 2, height: 1.5))
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: w / 2, y: h / 2))
    }()
}
