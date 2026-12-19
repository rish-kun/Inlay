import Foundation

/// What a describer knows about a capture besides its pixels.
public struct CaptureContext: Sendable, Equatable {
    public var kind: CaptureKind
    /// The frontmost or captured app, e.g. "Safari".
    public var app: String?
    /// The captured window's title, when one window was captured.
    public var windowTitle: String?

    public init(kind: CaptureKind = .screenshot, app: String? = nil, windowTitle: String? = nil) {
        self.kind = kind
        self.app = app
        self.windowTitle = windowTitle
    }
}

/// What the image analysis found: the input to every describer.
public struct CaptureSignals: Sendable, Equatable {
    /// Recognised text lines, top to bottom.
    public var lines: [String]
    /// Vision's scene labels, most confident first (e.g. "document", "screenshot").
    public var labels: [String]
    /// QR and other code payloads.
    public var codes: [String]

    public init(lines: [String] = [], labels: [String] = [], codes: [String] = []) {
        self.lines = lines
        self.labels = labels
        self.codes = codes
    }
}

/// Describes a capture without a language model: the title from the window title or the first
/// heading-like line of text, tags from the app, Vision's labels and a few content cues. Always
/// available, instant, and the fallback whenever the on-device model isn't.
public enum HeuristicDescriber {
    public static func describe(_ signals: CaptureSignals, context: CaptureContext) -> CaptureDescription {
        let text = signals.lines.joined(separator: "\n")
        let title = clean(context.windowTitle).flatMap { $0.count >= 3 ? $0 : nil }
            ?? headingLine(in: signals.lines)
            ?? fallbackTitle(context)

        var tags: [String] = []
        func add(_ tag: String) {
            let t = tag.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
            if t.count >= 2, !tags.contains(t) { tags.append(t) }
        }
        if let app = context.app { add(app.replacingOccurrences(of: " ", with: "-")) }
        for cue in contentCues(text: text, codes: signals.codes) { add(cue) }
        for label in signals.labels.prefix(3) { add(label.replacingOccurrences(of: "_", with: "-")) }
        if context.kind != .screenshot { add(context.kind.rawValue) }

        let noun = switch context.kind {
        case .screenshot: "Screenshot"
        case .recording: "Recording"
        case .web: "Web page capture"
        }
        var summary = noun + (context.app.map { " of \($0)" } ?? "")
        let gist = signals.lines.filter { $0 != title && $0.count > 2 }.prefix(3).joined(separator: " · ")
        if !gist.isEmpty { summary += ": " + gist }
        summary = truncate(summary, to: 160)

        return CaptureDescription(title: truncate(title, to: 60), summary: summary, tags: Array(tags.prefix(6)), text: text)
    }

    /// The first line that reads like a heading: 3–60 characters, mostly letters, at least two
    /// words or one long one, and not a time, a URL or a run of symbols.
    static func headingLine(in lines: [String]) -> String? {
        for raw in lines.prefix(12) {
            guard let line = clean(raw), (3...60).contains(line.count) else { continue }
            let letters = line.filter(\.isLetter).count
            guard Double(letters) / Double(line.count) >= 0.6 else { continue }
            let words = line.split(separator: " ").count
            guard words >= 2 || line.count >= 6 else { continue }
            if line.contains("://") || line.hasPrefix("www.") { continue }
            return line
        }
        return nil
    }

    static func contentCues(text: String, codes: [String]) -> [String] {
        let lower = text.lowercased()
        var cues: [String] = []
        if !codes.isEmpty { cues.append("qr-code") }
        let codeMarkers = ["func ", "def ", "=>", "const ", "import ", "return ", "};", "fn ", "class "]
        if codeMarkers.filter({ lower.contains($0) }).count >= 2 { cues.append("code") }
        if ["error", "exception", "failed", "traceback", "fatal"].contains(where: lower.contains) { cues.append("error") }
        if lower.contains("$ ") || (lower.contains("% ") && lower.contains("~")) { cues.append("terminal") }
        if ["sign in", "log in", "password"].contains(where: lower.contains) { cues.append("login") }
        if ["settings", "preferences"].contains(where: lower.contains) { cues.append("settings") }
        return cues
    }

    static func fallbackTitle(_ context: CaptureContext) -> String {
        let noun = switch context.kind {
        case .screenshot: "screenshot"
        case .recording: "recording"
        case .web: "web page"
        }
        if let app = clean(context.app) { return "\(app) \(noun)" }
        return noun.prefix(1).uppercased() + noun.dropFirst()
    }

    /// Trimmed, single-spaced, without trailing punctuation; nil when empty.
    static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let collapsed = s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        let trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: " .:;,-–—|•"))
        return trimmed.isEmpty ? nil : trimmed
    }

    static func truncate(_ s: String, to n: Int) -> String {
        guard s.count > n else { return s }
        let cut = s.prefix(n - 1)
        let atWord = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return atWord.trimmingCharacters(in: .whitespaces) + "…"
    }
}
