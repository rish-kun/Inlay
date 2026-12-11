import CoreGraphics
import Foundation
import Vision

/// A piece of sensitive text found in an image: what kind it is, the text itself (kept in memory
/// only, for the review list's masked preview), and the box that hides it, in image pixels with a
/// top-left origin, already padded.
public struct SensitiveFinding: Codable, Equatable, Sendable {
    public var kind: SensitiveKind
    public var text: String
    public var box: CGRect
    public init(kind: SensitiveKind, text: String, box: CGRect) {
        self.kind = kind
        self.text = text
        self.box = box
    }

    /// The masked form, the only one that may leave the app (CLI results, logs, the review list).
    public var preview: String { SensitiveText.preview(text, kind: kind) }
}

extension Recognizer {
    /// Sensitive text of `kinds` in `image`, each match boxed on its own characters (not its whole
    /// line), so "Key: sk-…" hides the key and leaves the label readable. Nil when the image
    /// couldn't be read at all: that must never pass for "nothing sensitive here".
    ///
    /// Accurate model only, as for the text-only conceal modes: the fast one misses small text,
    /// which would leave a secret readable in a "redacted" image. Language correction is off: it
    /// "fixes" random strings into words, and a key read wrong is a key whose matcher misses it.
    public static func sensitiveFindings(_ image: CGImage, kinds: Set<SensitiveKind>) async -> [SensitiveFinding]? {
        await sensitiveFindings(image, kinds: kinds, retryAfter: .milliseconds(150), recognize: recognizedLines)
    }

    /// One recognised line, with a way to box any range of its text.
    struct BoxableLine: Sendable {
        var text: String
        var box: CGRect
        var boxFor: @Sendable (Range<String.Index>) -> CGRect?
    }

    /// `sensitiveFindings` with the Vision call handed in (tests fake it).
    static func sensitiveFindings(_ image: CGImage, kinds: Set<SensitiveKind>, retryAfter pause: Duration,
                                  recognize: (CGImage) async throws -> [BoxableLine]) async -> [SensitiveFinding]? {
        guard !kinds.isEmpty else { return [] }
        // Vision can throw while another request loads the model: one retry, as `wordBoxes` does.
        let lines: [BoxableLine]
        if let first = try? await recognize(image) { lines = first }
        else {
            try? await Task.sleep(for: pause)
            guard let second = try? await recognize(image) else { return nil }
            lines = second
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var out: [SensitiveFinding] = []
        for line in lines {
            let context = rowText(of: line, in: lines)
            for m in SensitiveText.matches(in: line.text, context: context, kinds: kinds) {
                guard let range = Range(m.range, in: line.text) else { continue }
                // A range Vision can't box gets its whole line: hiding too much beats leaving it.
                let raw = line.boxFor(range) ?? line.box
                let box = padded(raw).intersection(bounds)
                guard !box.isNull, box.width >= 1, box.height >= 1 else { continue }
                out.append(SensitiveFinding(kind: m.kind, text: String(line.text[range]), box: box.integral))
            }
        }
        return out
    }

    /// The text of every line on `line`'s row (centres within half a line height), left to right:
    /// a form's label and its value are often separate lines.
    static func rowText(of line: BoxableLine, in lines: [BoxableLine]) -> String {
        lines.filter { abs($0.box.midY - line.box.midY) < max(line.box.height, $0.box.height) * 0.5 }
            .sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
    }

    /// Vision's boxes hug the glyphs; antialiasing and descenders reach past them, so a little
    /// room keeps a sliver of the secret from showing at the edge.
    static func padded(_ r: CGRect) -> CGRect {
        r.insetBy(dx: -max(3, r.height * 0.18), dy: -max(2, r.height * 0.14))
    }

    private static func recognizedLines(_ image: CGImage) async throws -> [BoxableLine] {
        var req = RecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.automaticallyDetectsLanguage = true
        let observations = try await req.perform(on: image, orientation: .up)
        let size = CGSize(width: image.width, height: image.height)
        return observations.compactMap { o in
            guard let t = o.topCandidates(1).first, !t.string.isEmpty else { return nil }
            return BoxableLine(text: t.string, box: o.boundingBox.toImageCoordinates(size, origin: .upperLeft)) { range in
                t.boundingBox(for: range)?.boundingBox.toImageCoordinates(size, origin: .upperLeft)
            }
        }
    }
}
