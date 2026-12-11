import AppKit
import CoreGraphics
import CoreText

/// What a recording draws over its frames: a ring where each click landed, and the last shortcut
/// pressed in a pill at the bottom. Both are burned into the video, so they show wherever the file
/// is played. Times are host seconds, positions are video pixels from the top left.
public struct RecordingOverlay: Sendable, Equatable {
    public struct Click: Sendable, Equatable {
        public var point: CGPoint
        public var time: Double
        public init(point: CGPoint, time: Double) {
            self.point = point
            self.time = time
        }
    }

    public struct Key: Sendable, Equatable {
        public var text: String
        public var time: Double
        public init(text: String, time: Double) {
            self.text = text
            self.time = time
        }
    }

    public var clicks: [Click] = []
    public var key: Key?

    public init() {}

    /// How long a click's ring takes to grow and fade.
    public static let ringDuration = 0.55
    /// How long a shortcut's pill stays at full strength, then how long it takes to fade.
    public static let keyHold = 1.2
    public static let keyFadeIn = 0.08
    public static let keyFadeOut = 0.25

    /// Something is drawn at host time `t`: frames need the overlay (and keep coming while it changes).
    public func isActive(at t: Double) -> Bool {
        clicks.contains { t >= $0.time && t < $0.time + Self.ringDuration }
            || key.map { t >= $0.time && t < $0.time + Self.keyHold + Self.keyFadeOut } ?? false
    }

    /// Drops what has finished by `t`.
    public mutating func prune(at t: Double) {
        clicks.removeAll { t >= $0.time + Self.ringDuration }
        if let k = key, t >= k.time + Self.keyHold + Self.keyFadeOut { key = nil }
    }
}

/// Draws a `RecordingOverlay` into a frame. Runs on the recorder's queue, so it uses only Core
/// Graphics and Core Text (no AppKit drawing). `scale` is video pixels per screen point: rings and
/// the pill are sized in points, so they look the same on a Retina and a standard display.
public enum RecordingOverlayRenderer {
    /// The ring's colour: the system accent (blue by default), resolved once when recording starts.
    public struct Style: Sendable {
        public var accent: CGColor
        public init(accent: CGColor) { self.accent = accent }
        @MainActor public static var current: Style {
            Style(accent: NSColor.controlAccentColor.usingColorSpace(.sRGB)?.cgColor ?? CGColor(srgbRed: 0, green: 0.48, blue: 1, alpha: 1))
        }
    }

    /// The ring's radius in points as it grows (from `ringStart` to `ringEnd`).
    static let ringStart: CGFloat = 9
    static let ringEnd: CGFloat = 30
    static let ringWidth: CGFloat = 3
    /// The pill's text size and its distance from the bottom of the video, in points.
    static let keyFontSize: CGFloat = 22
    static let keyBottom: CGFloat = 28

    /// Draws everything `overlay` shows at host time `t` into `ctx`, a bitmap `width`×`height`
    /// pixels with its origin at the bottom left (Core Graphics' own).
    public static func draw(_ overlay: RecordingOverlay, at t: Double, in ctx: CGContext, width: Int, height: Int,
                            scale: CGFloat, style: Style) {
        let h = CGFloat(height)
        for c in overlay.clicks where t >= c.time && t < c.time + RecordingOverlay.ringDuration {
            let p = (t - c.time) / RecordingOverlay.ringDuration
            drawRing(at: CGPoint(x: c.point.x, y: h - c.point.y), progress: p, in: ctx, scale: scale, style: style)
        }
        if let key = overlay.key {
            let a = keyOpacity(key, at: t)
            if a > 0 { drawKey(key.text, opacity: a, in: ctx, width: CGFloat(width), scale: scale) }
        }
    }

    /// A ring at `centre` (bottom-left pixels), `progress` 0…1 through its life: it grows quickly
    /// and settles, fading as it goes. A soft fill marks the spot; a thin light edge keeps it
    /// visible on dark content.
    static func drawRing(at centre: CGPoint, progress: Double, in ctx: CGContext, scale: CGFloat, style: Style) {
        let p = CGFloat(min(max(progress, 0), 1))
        let grow = 1 - pow(1 - p, 3)
        let fade = pow(1 - p, 1.4)
        let r = (ringStart + (ringEnd - ringStart) * grow) * scale
        let rect = CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)
        ctx.saveGState()
        ctx.setFillColor(style.accent.copy(alpha: 0.22 * fade) ?? style.accent)
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.55 * fade))
        ctx.setLineWidth((ringWidth + 1.5) * scale)
        ctx.strokeEllipse(in: rect)
        ctx.setStrokeColor(style.accent.copy(alpha: 0.95 * fade) ?? style.accent)
        ctx.setLineWidth(ringWidth * scale)
        ctx.strokeEllipse(in: rect)
        ctx.restoreGState()
    }

    static func keyOpacity(_ key: RecordingOverlay.Key, at t: Double) -> CGFloat {
        let age = t - key.time
        guard age >= 0 else { return 0 }
        if age < RecordingOverlay.keyFadeIn { return CGFloat(age / RecordingOverlay.keyFadeIn) }
        if age < RecordingOverlay.keyHold { return 1 }
        return CGFloat(max(0, 1 - (age - RecordingOverlay.keyHold) / RecordingOverlay.keyFadeOut))
    }

    /// The pill's frame for `text` in a video `width` pixels wide (bottom-left pixels).
    static func keyPillFrame(_ text: String, width: CGFloat, scale: CGFloat) -> (pill: CGRect, line: CTLine, baseline: CGFloat) {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, keyFontSize * scale, nil)
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, keyFontSize * scale, nil)
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                         NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let height = ((ascent + descent) * 1.7).rounded()
        let pad = (keyFontSize * 0.8 * scale).rounded()
        let w = min(width * 0.92, textWidth + 2 * pad)
        let pill = CGRect(x: ((width - w) / 2).rounded(), y: (keyBottom * scale).rounded(), width: w.rounded(), height: height)
        let baseline = pill.minY + (pill.height - (ascent + descent)) / 2 + descent
        return (pill, line, baseline)
    }

    /// The shortcut in a charcoal pill (the app's HUD colour) with light text: it reads over any
    /// content, light or dark, the way the toast's text does over its solid fill.
    static func drawKey(_ text: String, opacity: CGFloat, in ctx: CGContext, width: CGFloat, scale: CGFloat) {
        let (pill, line, baseline) = keyPillFrame(text, width: width, scale: scale)
        ctx.saveGState()
        ctx.setAlpha(opacity)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let path = CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil)
        ctx.setShadow(offset: CGSize(width: 0, height: -2 * scale), blur: 10 * scale, color: CGColor(gray: 0, alpha: 0.35))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0x1C / 255, green: 0x1C / 255, blue: 0x1B / 255, alpha: 0.9))
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(srgbRed: 0xF3 / 255, green: 0xEE / 255, blue: 0xE3 / 255, alpha: 0.18))
        ctx.setLineWidth(max(1, scale))
        ctx.strokePath()
        // Clipped to the pill, so a shortcut too long for a narrow video is cut rather than spilling.
        ctx.addPath(path)
        ctx.clip()
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: max(pill.minX + 4 * scale, pill.midX - textWidth / 2), y: baseline)
        ctx.setFillColor(CGColor(srgbRed: 0xF2 / 255, green: 0xF2 / 255, blue: 0xF2 / 255, alpha: 1))
        CTLineDraw(line, ctx)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}

/// The label a key press shows in the recording, or nil for one that would show what was typed.
/// Only shortcuts (a key with ⌘ or ⌃, ⌥ and ⇧ allowed alongside) and keys that type nothing
/// (Return, Esc, Tab, Delete, the arrows, function keys) are shown: plain letters, digits and
/// symbols never are, and neither are keys typed with only ⌥ or ⇧ (⌥ types accents and symbols
/// such as é or ©), so text typed during a recording (a password, a message) can't end up in the
/// video.
public enum KeystrokeLabel {
    public static func label(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags) -> String? {
        let mods = modifiers.intersection([.control, .option, .shift, .command])
        let shortcut = !mods.isDisjoint(with: [.command, .control])
        let special = specialKeys[keyCode]
        // Space on its own (or with ⌥, which types a non-breaking space) is typing, so it shows
        // only with ⌘ or ⌃.
        let showsWithout = special != nil && keyCode != 49
        guard showsWithout || shortcut else { return nil }
        guard let key = special ?? characters.flatMap(printable) else { return nil }
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        return s + key
    }

    /// The key's own character as shown on its cap (letters in capitals); nil for none.
    static func printable(_ characters: String) -> String? {
        guard let c = characters.first, characters.count == 1, !c.isWhitespace, !c.isNewline else { return nil }
        if let scalar = c.unicodeScalars.first, scalar.value < 0x20 || (0xF700...0xF8FF).contains(scalar.value) { return nil }
        return String(c).uppercased()
    }

    /// Keys that type nothing, by virtual key code (Carbon's kVK_ values).
    static let specialKeys: [UInt16: String] = {
        var t: [UInt16: String] = [36: "↩", 76: "⌤", 48: "⇥", 49: "Space", 51: "⌫", 117: "⌦", 53: "⎋",
                                   123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟"]
        let fKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        for (i, k) in fKeys.enumerated() { t[k] = "F\(i + 1)" }
        return t
    }()
}
