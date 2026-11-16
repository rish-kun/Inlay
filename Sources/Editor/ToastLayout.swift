import AppKit
import SnaplineUI

/// What a toast is saying, which picks its mark and how long it stays.
public enum ToastKind: Sendable, Equatable {
    case success, info, warning, error
    /// Work under way: a spinner, shown until the result replaces it.
    case progress

    /// The kind a message's wording implies, for callers that pass only text.
    public static func inferred(from text: String) -> ToastKind {
        let t = text.lowercased()
        // First, so a copied value that happens to end in "…" isn't taken for work under way.
        if t.hasPrefix("copied") || t.hasPrefix("saved") { return .success }
        if ["couldn't", "couldn’t", "can't", "can’t", "didn't", "didn’t", "failed"].contains(where: t.contains) { return .error }
        if ["unavailable", "too large", "instead"].contains(where: t.contains) { return .warning }
        if t.hasSuffix("…") || t.hasSuffix("...") { return .progress }
        return .info
    }

    var icon: SLIcon {
        switch self {
        case .success: .statusSuccess
        case .info: .statusInfo
        case .warning: .statusWarning
        case .error: .statusError
        case .progress: .spinner
        }
    }

    var tint: NSColor {
        switch self {
        case .success: SLTheme.statusSuccess
        case .warning: SLTheme.statusWarning
        case .error: SLTheme.accent
        case .info, .progress: SLTheme.info
        }
    }
}

/// The toast's sizing, timing and placement: pure, so it can be tested without a window.
enum ToastLayout {
    /// One line of text makes a 36 pt capsule; two lines a 52 pt one with the same corners.
    static let cornerRadius: CGFloat = 18
    static let verticalPadding: CGFloat = 10
    static let iconSide: CGFloat = 20
    /// The mark's 16 pt disc sits as far from the capsule's end as from its top and bottom.
    static let iconX: CGFloat = 8
    static let textX: CGFloat = 32
    static let trailingPadding: CGFloat = 16
    static let maxWidth: CGFloat = 420
    static let maxLines = 2
    /// Room around the pill, inside its window, for the shadow.
    static let shadowMargin: CGFloat = 28
    /// The pill's distance from the screen's edges, and above the bottom of the screen or of a window's canvas.
    static let screenMargin: CGFloat = 12
    static let screenLift: CGFloat = 56
    static let anchorLift: CGFloat = 20
    /// A canvas shorter than this would be mostly covered, so the pill goes under it instead.
    static let minAnchorHeight: CGFloat = 180
    static let anchorGap: CGFloat = 10

    static var font: NSFont { SLTheme.hudFont }
    static var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) }

    static func attributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byWordWrapping
        return [.font: font, .foregroundColor: color, .paragraphStyle: p]
    }

    /// The message on one run of text: line breaks and repeated spaces (recognised text has both)
    /// become single spaces, so wrapping is the pill's own.
    static func displayText(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    struct Metrics: Equatable {
        var size: CGSize
        var lines: Int
        var iconFrame: CGRect { CGRect(x: iconX, y: (size.height - iconSide) / 2, width: iconSide, height: iconSide) }
        var textFrame: CGRect {
            CGRect(x: textX, y: verticalPadding, width: size.width - textX - trailingPadding, height: size.height - 2 * verticalPadding)
        }
    }

    /// The pill for `text` (already through `displayText`): as wide as its text up to `maxWidth`
    /// (less on a narrow screen), then wrapping to at most `maxLines`; the rest is cut with "…" when drawn.
    static func metrics(for text: String, availableWidth: CGFloat = .greatestFiniteMagnitude) -> Metrics {
        let chrome = textX + trailingPadding
        let widest = max(40, min(maxWidth, availableWidth - 2 * screenMargin) - chrome)
        let r = (text as NSString).boundingRect(with: CGSize(width: widest, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin], attributes: attributes(color: .black))
        let lines = min(maxLines, max(1, Int((r.height / lineHeight).rounded())))
        return Metrics(size: CGSize(width: min(widest, ceil(r.width)) + chrome, height: CGFloat(lines) * lineHeight + 2 * verticalPadding),
                       lines: lines)
    }

    /// How long the message stays once shown: 1.5 s, a little longer for longer text (up to 1.6 s
    /// more), and a second more for something that went wrong. Work under way waits for its result,
    /// but not for ever.
    static func duration(for text: String, kind: ToastKind) -> TimeInterval {
        if kind == .progress { return 20 }
        let reading = min(1.6, Double(max(0, text.count - 16)) * 0.03)
        return 1.5 + reading + (kind == .error || kind == .warning ? 1 : 0)
    }

    /// The time left after the pointer stops hovering.
    static let lingerAfterHover: TimeInterval = 0.8

    /// Where the pill goes (its origin, in global AppKit points). With no `anchor`, low on the
    /// screen's centre. With one (the editor's canvas, for a message about an editor action), low on
    /// the anchor's centre, or just under an anchor too short to spare the room. Always inside `visible`.
    static func origin(size: CGSize, anchor: CGRect?, visible: CGRect) -> CGPoint {
        var x = visible.midX - size.width / 2, y = visible.minY + screenLift
        if let anchor, anchor.intersects(visible) {
            x = anchor.midX - size.width / 2
            let under = anchor.minY - anchorGap - size.height
            y = anchor.height >= minAnchorHeight || under < visible.minY + screenMargin ? anchor.minY + anchorLift : under
        }
        x = min(max(x, visible.minX + screenMargin), visible.maxX - screenMargin - size.width)
        y = min(max(y, visible.minY + screenMargin), visible.maxY - screenMargin - size.height)
        return CGPoint(x: x.rounded(), y: y.rounded())
    }
}
