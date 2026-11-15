// Draws Snapline's app icon: `swift scripts/make-icon.swift` from the repo root.
// Writes the Icon Composer layers into Support/AppIcon.icon/Assets (art only, on a 1024
// canvas; icon.json adds the gradient fill, and macOS the squircle and glass) and a flat
// preview to docs/icon.png. build-app.sh compiles the .icon with actool.
//
// Design: four white crop corners around a screen region, with a yellow "snap line" (a ruler) across it.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let layers = URL(fileURLWithPath: "Support/AppIcon.icon/Assets")
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, a])!
}

let top = rgb(0x2BD9C9), bottom = rgb(0x2E5BF0)
let white = rgb(0xFFFFFF), yellow = rgb(0xFFD23F)

func canvas(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func save(_ ctx: CGContext, _ url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest))
}

// Art in a 1024 y-up space where the whole canvas is the icon face.
func corners(_ c: CGContext) {
    let r = CGRect(x: 236, y: 272, width: 552, height: 480), len: CGFloat = 138
    c.setStrokeColor(white); c.setLineWidth(62); c.setLineCap(.round); c.setLineJoin(.round)
    for (x, y, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1, 1), (r.minX, r.maxY, 1, -1), (r.maxX, r.maxY, -1, -1)] {
        c.move(to: CGPoint(x: x, y: y + dy * len))
        c.addLine(to: CGPoint(x: x, y: y))
        c.addLine(to: CGPoint(x: x + dx * len, y: y))
    }
    c.strokePath()
}

func line(_ c: CGContext) {
    let a = CGPoint(x: 352, y: 392), b = CGPoint(x: 672, y: 632)
    c.setStrokeColor(yellow); c.setLineWidth(52); c.setLineCap(.round)
    c.move(to: a); c.addLine(to: b)
    c.strokePath()
    c.setFillColor(yellow)
    for p in [a, b] { c.fillEllipse(in: CGRect(x: p.x - 54, y: p.y - 54, width: 108, height: 108)) }
}

do {   // Icon Composer layers
    let a = canvas(1024); corners(a); save(a, layers.appendingPathComponent("corners.png"))
    let b = canvas(1024); line(b); save(b, layers.appendingPathComponent("line.png"))
}

do {   // Flat preview: Apple's macOS grid, an 824 pt squircle centred on a 1024 canvas.
    let c = canvas(1024)
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.3))
    c.addPath(shape); c.setFillColor(bottom); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(shape); c.clip()
    let g = CGGradient(colorsSpace: srgb, colors: [top, bottom] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
    // Art scaled from the full-bleed 1024 face into the body.
    c.translateBy(x: body.minX, y: body.minY); c.scaleBy(x: body.width / 1024, y: body.height / 1024)
    c.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: rgb(0x0B2A6B, 0.35))
    c.beginTransparencyLayer(auxiliaryInfo: nil); corners(c); line(c); c.endTransparencyLayer()
    c.restoreGState()
    c.addPath(CGPath(roundedRect: body.insetBy(dx: 1, dy: 1), cornerWidth: 184, cornerHeight: 184, transform: nil))
    c.setStrokeColor(rgb(0xFFFFFF, 0.18)); c.setLineWidth(2); c.strokePath()
    save(c, URL(fileURLWithPath: "docs/icon.png"))
}
