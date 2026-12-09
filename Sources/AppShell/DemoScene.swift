#if SNAPLINE_SELFTEST
import AppKit

/// The product demo's "screenshot": a made-up workspace settings page (sidebar, a profile form
/// with an email field and a Save button, a small usage chart, an API key card), drawn in code so
/// no real app, brand, person or screen content is in it. 820×540 pt, drawn at `scale`.
/// The names, address (example.com) and key are invented.
enum DemoScene {
    static let size = CGSize(width: 820, height: 540)

    /// Where the demo's annotations go, in points (top-left origin); image pixels are these × scale.
    enum Spot {
        static let emailField = CGRect(x: 236, y: 278, width: 234, height: 30)
        static let saveButton = CGRect(x: 236, y: 336, width: 116, height: 30)
        static let keyField = CGRect(x: 236, y: 466, width: 352, height: 32)
        static let regenerate = CGRect(x: 678, y: 466, width: 94, height: 32)
        /// The quiet space under the usage card, for a label.
        static let labelSpace = CGRect(x: 536, y: 336, width: 252, height: 60)
    }

    struct Palette {
        var page, sidebar, hair, card, cardEdge, field, fieldEdge, ink, body, faint, accent, accentInk, selected, positive, positiveFill, bar, barStrong: NSColor
    }

    static func palette(dark: Bool) -> Palette {
        func c(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
        }
        return dark
            ? Palette(page: c(0x1B1B1D), sidebar: c(0x212124), hair: c(0x34343A), card: c(0x242428), cardEdge: c(0x36363C), field: c(0x1C1C1F),
                      fieldEdge: c(0x45454C), ink: c(0xF2F2F5), body: c(0xA3A3AB), faint: c(0x7C7C85), accent: c(0x3D7BFA), accentInk: c(0xFFFFFF),
                      selected: c(0x2E2E33), positive: c(0x4ACB7E), positiveFill: c(0x4ACB7E, 0.14), bar: c(0x3A3F4F), barStrong: c(0x3D7BFA))
            : Palette(page: c(0xFFFFFF), sidebar: c(0xF7F7F9), hair: c(0xE6E6EB), card: c(0xFFFFFF), cardEdge: c(0xE4E4EA), field: c(0xFFFFFF),
                      fieldEdge: c(0xD4D4DB), ink: c(0x1C1C1F), body: c(0x6B6B73), faint: c(0x93939B), accent: c(0x2F6BF2), accentInk: c(0xFFFFFF),
                      selected: c(0xEAEAEF), positive: c(0x1E9A55), positiveFill: c(0x1E9A55, 0.10), bar: c(0xDCE3F5), barStrong: c(0x2F6BF2))
    }

    static func image(scale: CGFloat, dark: Bool) -> CGImage {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Top-left origin, in points.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
        let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        draw(palette(dark: dark), dark: dark)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    // MARK: Drawing (flipped: y grows down)

    private static func draw(_ p: Palette, dark: Bool) {
        let W = size.width, H = size.height
        fill(CGRect(x: 0, y: 0, width: W, height: H), p.page)

        // Sidebar.
        let side: CGFloat = 188
        fill(CGRect(x: 0, y: 0, width: side, height: H), p.sidebar)
        fill(CGRect(x: side - 1, y: 0, width: 1, height: H), p.hair)
        let logo = CGRect(x: 16, y: 18, width: 28, height: 28)
        let g = NSGradient(starting: NSColor(srgbRed: 0.42, green: 0.36, blue: 0.95, alpha: 1), ending: NSColor(srgbRed: 0.22, green: 0.62, blue: 0.98, alpha: 1))
        g?.draw(in: NSBezierPath(roundedRect: logo, xRadius: 7, yRadius: 7), angle: -45)
        text("D", at: CGPoint(x: logo.midX, y: logo.midY), font: .systemFont(ofSize: 14, weight: .bold), color: .white, center: true)
        text("Design Team", at: CGPoint(x: 54, y: 17), font: .systemFont(ofSize: 13, weight: .semibold), color: p.ink)
        text("Pro plan · 8 members", at: CGPoint(x: 54, y: 34), font: .systemFont(ofSize: 11), color: p.faint)
        symbol("chevron.up.chevron.down", in: CGRect(x: 160, y: 24, width: 12, height: 14), color: p.faint)

        let nav: [(String, String)] = [("house", "Overview"), ("folder", "Projects"), ("person.2", "Members"), ("chart.bar", "Usage"),
                                       ("creditcard", "Billing"), ("gearshape", "Settings"), ("key", "API keys")]
        var y: CGFloat = 70
        text("WORKSPACE", at: CGPoint(x: 18, y: y), font: .systemFont(ofSize: 10, weight: .semibold), color: p.faint, kern: 0.6)
        y += 20
        for (icon, title) in nav {
            let row = CGRect(x: 8, y: y, width: side - 16, height: 30)
            let on = title == "Settings"
            if on { fill(row, p.selected, radius: 7) }
            symbol(icon, in: CGRect(x: 18, y: y + 7, width: 16, height: 16), color: on ? p.ink : p.body)
            text(title, at: CGPoint(x: 44, y: y + 7), font: .systemFont(ofSize: 13, weight: on ? .semibold : .regular), color: on ? p.ink : p.body)
            y += 32
        }
        // Who's signed in.
        fill(CGRect(x: 16, y: H - 50, width: side - 32, height: 1), p.hair)
        let avatar = CGRect(x: 16, y: H - 38, width: 26, height: 26)
        fill(avatar, dark ? NSColor(srgbRed: 0.33, green: 0.27, blue: 0.22, alpha: 1) : NSColor(srgbRed: 0.98, green: 0.88, blue: 0.80, alpha: 1), radius: 13)
        text("AM", at: CGPoint(x: avatar.midX, y: avatar.midY), font: .systemFont(ofSize: 10.5, weight: .semibold),
             color: dark ? NSColor(srgbRed: 0.98, green: 0.80, blue: 0.66, alpha: 1) : NSColor(srgbRed: 0.62, green: 0.36, blue: 0.18, alpha: 1), center: true)
        text("Alex Morgan", at: CGPoint(x: 50, y: H - 40), font: .systemFont(ofSize: 12, weight: .medium), color: p.ink)
        text("Admin", at: CGPoint(x: 50, y: H - 25), font: .systemFont(ofSize: 11), color: p.faint)

        // Header.
        let x0: CGFloat = 220
        text("Workspace  /  Settings", at: CGPoint(x: x0, y: 22), font: .systemFont(ofSize: 11), color: p.faint)
        text("Settings", at: CGPoint(x: x0, y: 38), font: .systemFont(ofSize: 22, weight: .bold), color: p.ink)
        text("Manage your profile, usage and API access.", at: CGPoint(x: x0, y: 68), font: .systemFont(ofSize: 12.5), color: p.body)
        // Tabs.
        var tx = x0
        for (i, tab) in ["General", "Members", "Notifications", "Security"].enumerated() {
            let f = NSFont.systemFont(ofSize: 12.5, weight: i == 0 ? .semibold : .regular)
            let wTab = (tab as NSString).size(withAttributes: [.font: f]).width
            text(tab, at: CGPoint(x: tx, y: 100), font: f, color: i == 0 ? p.ink : p.body)
            if i == 0 { fill(CGRect(x: tx, y: 122, width: wTab, height: 2), p.accent, radius: 1) }
            tx += wTab + 24
        }
        fill(CGRect(x: x0, y: 124, width: W - x0 - 32, height: 1), p.hair)

        // Profile card.
        let profile = CGRect(x: x0, y: 142, width: 300, height: 250)
        card(profile, p, dark: dark)
        text("Profile", at: CGPoint(x: 236, y: 157), font: .systemFont(ofSize: 14, weight: .semibold), color: p.ink)
        text("How your teammates see you.", at: CGPoint(x: 236, y: 177), font: .systemFont(ofSize: 11.5), color: p.body)
        text("Full name", at: CGPoint(x: 236, y: 204), font: .systemFont(ofSize: 11, weight: .medium), color: p.body)
        field(CGRect(x: 236, y: 220, width: 234, height: 30), "Alex Morgan", p)
        text("Email", at: CGPoint(x: 236, y: 262), font: .systemFont(ofSize: 11, weight: .medium), color: p.body)
        field(Spot.emailField, "alex.morgan@example.com", p)
        let save = Spot.saveButton
        fill(save, p.accent, radius: 7)
        text("Save changes", at: CGPoint(x: save.midX, y: save.midY), font: .systemFont(ofSize: 12.5, weight: .semibold), color: p.accentInk, center: true)

        // Usage card.
        let usage = CGRect(x: 536, y: 142, width: 252, height: 178)
        card(usage, p, dark: dark)
        text("Requests", at: CGPoint(x: 552, y: 157), font: .systemFont(ofSize: 14, weight: .semibold), color: p.ink)
        text("Last 7 days", at: CGPoint(x: 552, y: 177), font: .systemFont(ofSize: 11.5), color: p.body)
        text("12,480", at: CGPoint(x: 552, y: 198), font: .monospacedDigitSystemFont(ofSize: 24, weight: .semibold), color: p.ink)
        let chip = CGRect(x: 650, y: 206, width: 50, height: 20)
        fill(chip, p.positiveFill, radius: 10)
        text("+8.2%", at: CGPoint(x: chip.midX, y: chip.midY), font: .systemFont(ofSize: 11, weight: .semibold), color: p.positive, center: true)
        let values: [CGFloat] = [0.46, 0.62, 0.55, 0.78, 0.70, 0.38, 0.92]
        let base: CGFloat = 292, top: CGFloat = 238, bw: CGFloat = 22, step: CGFloat = 32
        for (i, v) in values.enumerated() {
            let bx = 556 + CGFloat(i) * step
            let bh = (base - top) * v
            fill(CGRect(x: bx, y: base - bh, width: bw, height: bh), i == values.count - 1 ? p.barStrong : p.bar, radius: 4)
            text(["M", "T", "W", "T", "F", "S", "S"][i], at: CGPoint(x: bx + bw / 2, y: base + 12), font: .systemFont(ofSize: 10, weight: .medium),
                 color: p.faint, center: true)
        }

        // API key card.
        let api = CGRect(x: x0, y: 408, width: W - x0 - 32, height: 106)
        card(api, p, dark: dark)
        text("API key", at: CGPoint(x: 236, y: 423), font: .systemFont(ofSize: 14, weight: .semibold), color: p.ink)
        text("Use this key to authenticate requests from your servers.", at: CGPoint(x: 236, y: 443), font: .systemFont(ofSize: 11.5), color: p.body)
        field(Spot.keyField, "ak_7Fq2c9Lr4Xb8Wm1Np6Zt3Hd5", p, mono: true)
        let copy = CGRect(x: 598, y: 466, width: 72, height: 32)
        button(copy, "Copy", icon: "doc.on.doc", p)
        button(Spot.regenerate, "Regenerate", icon: nil, p)
        let active = CGRect(x: 298, y: 424, width: 54, height: 18)
        fill(active, p.positiveFill, radius: 9)
        fill(CGRect(x: active.minX + 8, y: active.midY - 3, width: 6, height: 6), p.positive, radius: 3)
        text("Active", at: CGPoint(x: active.minX + 18, y: active.minY + 2), font: .systemFont(ofSize: 11, weight: .medium), color: p.positive)
    }

    private static func fill(_ r: CGRect, _ color: NSColor, radius: CGFloat = 0) {
        color.setFill()
        (radius > 0 ? NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) : NSBezierPath(rect: r)).fill()
    }

    private static func stroke(_ r: CGRect, _ color: NSColor, radius: CGFloat) {
        color.setStroke()
        let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        path.lineWidth = 1
        path.stroke()
    }

    private static func card(_ r: CGRect, _ p: Palette, dark: Bool) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: dark ? 0.35 : 0.05)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -1)   // down, in the flipped context
        shadow.set()
        fill(r, p.card, radius: 12)
        NSGraphicsContext.restoreGraphicsState()
        stroke(r, p.cardEdge, radius: 12)
    }

    private static func field(_ r: CGRect, _ value: String, _ p: Palette, mono: Bool = false) {
        fill(r, p.field, radius: 7)
        stroke(r, p.fieldEdge, radius: 7)
        let font: NSFont = mono ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 12.5)
        let h = font.ascender - font.descender
        text(value, at: CGPoint(x: r.minX + 10, y: r.midY - h / 2 - 0.5), font: font, color: p.ink)
    }

    private static func button(_ r: CGRect, _ title: String, icon: String?, _ p: Palette) {
        fill(r, p.card, radius: 7)
        stroke(r, p.fieldEdge, radius: 7)
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let tw = (title as NSString).size(withAttributes: [.font: font]).width
        let iconW: CGFloat = icon == nil ? 0 : 18
        let x = r.midX - (tw + iconW) / 2
        if let icon { symbol(icon, in: CGRect(x: x, y: r.midY - 6.5, width: 13, height: 13), color: p.body) }
        text(title, at: CGPoint(x: x + iconW + tw / 2, y: r.midY), font: font, color: p.ink, center: true)
    }

    /// `string` with its top-left at `p` (or centred on it).
    private static func text(_ string: String, at p: CGPoint, font: NSFont, color: NSColor, center: Bool = false, kern: CGFloat = 0) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: kern]
        let s = NSAttributedString(string: string, attributes: attrs)
        let size = s.size()
        let origin = center ? CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2) : p
        s.draw(at: origin)
    }

    private static func symbol(_ name: String, in r: CGRect, color: NSColor) {
        let config = NSImage.SymbolConfiguration(pointSize: r.height * 0.9, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let s = img.size
        let k = min(r.width / s.width, r.height / s.height, 1)
        let fit = CGRect(x: r.midX - s.width * k / 2, y: r.midY - s.height * k / 2, width: s.width * k, height: s.height * k)
        img.draw(in: fit, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}
#endif
