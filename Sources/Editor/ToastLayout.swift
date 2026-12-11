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

    /// The drawn mark (and its colour) on the pill.
    var mark: SLStatusMark {
        switch self {
        case .success: .success
        case .info: .info
        case .warning: .warning
        case .error: .error
        case .progress: .progress
        }
    }

    var icon: SLIcon { mark.icon }
    var tint: NSColor { mark.tint }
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

    /// An action (`Toast.Action`): its word sits in a capsule (shown on hover) that keeps the same
    /// inset from the pill's end as from its top and bottom, so the two curves stay concentric.
    static let actionHeight: CGFloat = 24
    static let actionPadding: CGFloat = 8
    static let actionGap: CGFloat = 10
    static var actionInset: CGFloat { cornerRadius - actionHeight / 2 }

    static var font: NSFont { SLTheme.hudFont }
    static var actionFont: NSFont { NSFont.systemFont(ofSize: font.pointSize, weight: .semibold) }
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
        /// The action's capsule width; 0 without one.
        var actionWidth: CGFloat = 0
        var iconFrame: CGRect { CGRect(x: iconX, y: (size.height - iconSide) / 2, width: iconSide, height: iconSide) }
        var textFrame: CGRect {
            CGRect(x: textX, y: verticalPadding, width: size.width - textX - trailing(actionWidth), height: size.height - 2 * verticalPadding)
        }
        /// The action's capsule, in the pill's coordinates (nil: no action).
        var actionFrame: CGRect? {
            guard actionWidth > 0 else { return nil }
            return CGRect(x: size.width - actionInset - actionWidth, y: (size.height - actionHeight) / 2, width: actionWidth, height: actionHeight)
        }
        /// The action's word, inside its capsule.
        var actionTextFrame: CGRect? {
            actionFrame.map { CGRect(x: $0.minX + actionPadding, y: ((size.height - lineHeight) / 2).rounded(), width: $0.width - 2 * actionPadding,
                                     height: lineHeight) }
        }
    }

    /// Room right of the text: the usual padding, or the action and the gap before it.
    static func trailing(_ actionWidth: CGFloat) -> CGFloat {
        actionWidth > 0 ? actionGap + actionWidth + actionInset : trailingPadding
    }

    static func actionWidth(_ title: String?) -> CGFloat {
        guard let title, !title.isEmpty else { return 0 }
        return ceil((title as NSString).size(withAttributes: [.font: actionFont]).width) + 2 * actionPadding
    }

    /// The pill for `text` (already through `displayText`) and an `action`'s title: as wide as its text up to `maxWidth`
    /// (less on a narrow screen), then wrapping to at most `maxLines`; the rest is cut with "…" when drawn.
    static func metrics(for text: String, availableWidth: CGFloat = .greatestFiniteMagnitude, action: String? = nil) -> Metrics {
        let actionWidth = actionWidth(action)
        let chrome = textX + trailing(actionWidth)
        let widest = max(40, min(maxWidth, availableWidth - 2 * screenMargin) - chrome)
        let r = (text as NSString).boundingRect(with: CGSize(width: widest, height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin], attributes: attributes(color: .black))
        let lines = min(maxLines, max(1, Int((r.height / lineHeight).rounded())))
        return Metrics(size: CGSize(width: min(widest, ceil(r.width)) + chrome, height: CGFloat(lines) * lineHeight + 2 * verticalPadding),
                       lines: lines, actionWidth: actionWidth)
    }

    /// How long the message stays once shown: 1.5 s, a little longer for longer text (up to 1.6 s
    /// more), and a second more for something that went wrong. Work under way waits for its result,
    /// but not for ever.
    /// `hasAction`: 3 s more, time to reach it (hovering holds it too).
    static func duration(for text: String, kind: ToastKind, hasAction: Bool = false) -> TimeInterval {
        if kind == .progress { return 20 }
        let reading = min(1.6, Double(max(0, text.count - 16)) * 0.03)
        return 1.5 + reading + (kind == .error || kind == .warning ? 1 : 0) + (hasAction ? 3 : 0)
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
