import CoreGraphics
import Foundation
import os
import Vision

/// One recognised line of text; `box` is in image pixels with a top-left origin.
public struct TextLine: Sendable, Equatable {
    public var text: String
    public var box: CGRect
    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

public struct RecognitionResult: Sendable, Equatable {
    public var lines: [TextLine]
    /// QR and other 2D-code payloads.
    public var codes: [String]
    public var isEmpty: Bool { lines.isEmpty && codes.isEmpty }
    public init(lines: [TextLine], codes: [String]) {
        self.lines = lines
        self.codes = codes
    }
}

/// On-device text and QR recognition (Vision). Never hangs a flow: the accurate model's
/// first use in a process compiles it (about 13 s measured on the dev Mac), so it races a
/// timeout and the fast model answers instead. The slow call is left to finish, which warms
/// the accurate model for the rest of the session.
public enum Recognizer {
    /// Text (accurate, falling back to fast after `timeout`) and 2D codes, in parallel.
    /// `language` is a BCP-47 code, or nil to detect it automatically.
    public static func recognize(_ image: CGImage, language: String?, timeout: Duration = .seconds(3)) async -> RecognitionResult {
        // Codes get the same guard: their model also compiles on first use.
        async let codes = withTimeout(timeout, primary: { await barcodes(image) }, fallback: { [] })
        let lines = await withTimeout(timeout,
                                      primary: { try? await text(image, level: .accurate, language: language) },
                                      fallback: { (try? await text(image, level: .fast, language: language)) ?? [] })
        return RecognitionResult(lines: lines, codes: await codes)
    }

    /// One box per word inside `rect` (image pixels), for the text-only conceal modes.
    /// Accurate model only, however long its first compile takes: the fast one misses small
    /// text, which would leave it readable in a "redacted" image.
    public static func wordBoxes(_ image: CGImage, in rect: CGRect) async -> [CGRect] {
        await wordBoxes(image, in: rect, retryAfter: .milliseconds(150), recognize: wordRects)
    }

    /// `wordBoxes` with the Vision call and the pause before its retry handed in (tests fake both).
    static func wordBoxes(_ image: CGImage, in rect: CGRect, retryAfter pause: Duration,
                          recognize: (CGImage, RecognizeTextRequest.RecognitionLevel) async throws -> [CGRect]) async -> [CGRect] {
        let r = rect.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !r.isNull, r.width >= 4, r.height >= 4, let crop = image.cropping(to: r) else { return [] }
        // Vision can throw when busy (another request loading the model): retry the accurate
        // model once. Never fall back to the fast one here (see above); if both attempts fail the
        // caller gets no boxes and tells the user no text was found, rather than half-redacting.
        let words: [CGRect]
        if let first = try? await recognize(crop, .accurate) { words = first }
        else {
            try? await Task.sleep(for: pause)
            words = (try? await recognize(crop, .accurate)) ?? []
        }
        return words.map { $0.offsetBy(dx: r.minX, dy: r.minY).intersection(r) }.filter { !$0.isNull && !$0.isEmpty }
    }

    /// Lines in reading order: top to bottom, and left to right within a row (lines whose
    /// centres are within half a line height). Rows join with newlines, or with spaces when
    /// `removeLineBreaks`, which also re-joins words hyphenated across a break.
    public static func joined(_ lines: [TextLine], removeLineBreaks: Bool) -> String {
        var rows: [[TextLine]] = []
        for line in lines.sorted(by: { $0.box.minY < $1.box.minY }) {
            if let first = rows.last?.first, abs(first.box.midY - line.box.midY) < first.box.height * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        let texts = rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
        guard removeLineBreaks else { return texts.joined(separator: "\n") }
        var out = ""
        for t in texts {
            if out.isEmpty { out = t }
            else if out.hasSuffix("-") { out.removeLast(); out += t }
            else { out += " " + t }
        }
        return out
    }

    /// BCP-47 codes the accurate model can read.
    public static var supportedLanguages: [String] {
        RecognizeTextRequest().supportedRecognitionLanguages.map(\.minimalIdentifier)
    }

    // MARK: - Vision

    private static func request(level: RecognizeTextRequest.RecognitionLevel, language: String?) -> RecognizeTextRequest {
        var req = RecognizeTextRequest()
        req.recognitionLevel = level
        req.usesLanguageCorrection = true
        // The fast model's default ignores text under ~1/32 of the image height: on a full
        // Retina screen that's nearly everything (1 line found vs 44 at this setting).
        if level == .fast { req.minimumTextHeightFraction = 0.005 }
        let wanted = language.map { Locale.Language(identifier: $0) }
        // The chosen language may not exist for this level; detect automatically then.
        if let wanted, req.supportedRecognitionLanguages.contains(wanted) {
            req.recognitionLanguages = [wanted]
        } else {
            req.automaticallyDetectsLanguage = true
        }
        return req
    }

    private static func text(_ image: CGImage, level: RecognizeTextRequest.RecognitionLevel, language: String?) async throws -> [TextLine] {
        let observations = try await request(level: level, language: language).perform(on: image, orientation: .up)
        let size = CGSize(width: image.width, height: image.height)
        return observations.compactMap { o in
            guard let t = o.topCandidates(1).first, !t.string.isEmpty else { return nil }
            return TextLine(text: t.string, box: o.boundingBox.toImageCoordinates(size, origin: .upperLeft))
        }
    }

    private static func wordRects(_ image: CGImage, level: RecognizeTextRequest.RecognitionLevel) async throws -> [CGRect] {
        let observations = try await request(level: level, language: nil).perform(on: image, orientation: .up)
        let size = CGSize(width: image.width, height: image.height)
        var rects: [CGRect] = []
        for o in observations {
            guard let t = o.topCandidates(1).first else { continue }
            var found = false
            t.string.enumerateSubstrings(in: t.string.startIndex..<t.string.endIndex, options: .byWords) { _, range, _, _ in
                if let box = t.boundingBox(for: range) {
                    rects.append(box.boundingBox.toImageCoordinates(size, origin: .upperLeft).insetBy(dx: -2, dy: -2))
                    found = true
                }
            }
            // Symbols-only lines have no "words"; cover the whole line.
            if !found { rects.append(o.boundingBox.toImageCoordinates(size, origin: .upperLeft).insetBy(dx: -2, dy: -2)) }
        }
        return rects
    }

    private static func barcodes(_ image: CGImage) async -> [String] {
        var req = DetectBarcodesRequest()
        req.symbologies = [.qr, .aztec, .dataMatrix, .pdf417]
        guard let found = try? await req.perform(on: image, orientation: .up) else { return [] }
        return found.compactMap(\.payloadString)
    }

    // MARK: - Timeout

    /// Slow primaries (accurate-model runs) still going after their caller moved on.
    private static let pending = OSAllocatedUnfairLock(initialState: 0)

    /// Waits until late primaries finish (at most `limit`): the OCR helper stays alive for a
    /// first-time model compile so it gets cached.
    static func waitForPendingWork(limit: Duration) async {
        let end = ContinuousClock.now + limit
        while pending.withLock({ $0 }) > 0, ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// `primary`'s result if it arrives within `timeout` (and isn't nil), else `fallback`'s.
    /// Never waits for a slow primary: the first of result-or-timeout wins. A late primary
    /// still runs to completion (its result is dropped) so a model compile isn't wasted.
    static func withTimeout<T: Sendable>(_ timeout: Duration, primary: @escaping @Sendable () async -> T?,
                                         fallback: @escaping @Sendable () async -> T) async -> T {
        let first: T? = await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ value: T?) -> Bool {
                let claim = resumed.withLock { done -> Bool in
                    if done { return false }
                    done = true
                    return true
                }
                if claim { cont.resume(returning: value) }
                return claim
            }
            pending.withLock { $0 += 1 }
            Task {
                let value = await primary()
                pending.withLock { $0 -= 1 }
                _ = finish(value)
            }
            Task {
                try? await Task.sleep(for: timeout)
                _ = finish(nil)
            }
        }
        if let first { return first }
        return await fallback()
    }
}
