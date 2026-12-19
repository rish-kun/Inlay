import Annotations
import CoreGraphics
import Foundation
import Recognition

/// Settings ▸ Privacy's "Redact before Copy or Save" for outputs made outside the editor: the
/// automatic copy and save right after a capture, and a capture card's Copy, Save and drag-out.
/// The capture is read on device (the OCR helper) once, however many of those ask, and what is
/// found is covered with conceals in the redaction style, as the editor would.
@MainActor
public final class OutputRedaction {
    public enum Outcome: Sendable {
        /// Nothing sensitive was found: the capture goes out as it is.
        case unchanged
        /// `count` findings covered: this image goes out instead.
        case redacted(CGImage, count: Int)
        /// The image couldn't be read, so it isn't known to be safe: nothing goes out.
        case unreadable
    }

    public typealias Scanner = @MainActor (CGImage, Set<SensitiveKind>) async -> [SensitiveFinding]?

    /// What reads images: the OCR helper; tests hand in made-up findings.
    public static let ocr: Scanner = { image, kinds in await OCRProcess.sensitiveFindings(image, kinds: kinds) }

    let image: CGImage
    let scale: CGFloat
    let kinds: Set<SensitiveKind>
    let mode: ConcealMode
    let scanner: Scanner
    private var reading: SensitiveReading?
    private var prefetchTask: Task<Void, Never>?
    private var rendered: Task<Outcome, Never>?

    /// `style`: Settings' redaction style; nil uses the Blur tool's default mode.
    public init(image: CGImage, scale: CGFloat, preferences: RedactionPreferences, scanner: @escaping Scanner = OutputRedaction.ocr) {
        self.image = image
        self.scale = scale
        kinds = preferences.kinds
        mode = (preferences.style ?? RedactionStyle(AnnotationStyle.default.conceal)).mode
        self.scanner = scanner
    }

    /// The kinds looked for (Settings ▸ Privacy).
    public var lookingFor: Set<SensitiveKind> { kinds }

    private func currentReading() -> SensitiveReading {
        if let reading, !reading.failed { return reading }
        let r = SensitiveReading(image: image) { [scanner, image, kinds] in await scanner(image, kinds) }
        reading = r
        return r
    }

    public func findings() async -> [SensitiveFinding]? {
        guard !kinds.isEmpty else { return [] }
        return await currentReading().value()
    }

    /// A card owns one waiter. Don't keep the card or a second full-size image alive for a
    /// speculative read. The first real output renders once, off the main thread.
    public func prefetch() {
        guard !kinds.isEmpty, prefetchTask == nil else { return }
        let r = currentReading()
        prefetchTask = Task.immediate { _ = await r.value() }
    }

    /// Release the card's interest. Editors and pending outputs have their own waiters.
    public func cancel() {
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    public func outcome() async -> Outcome {
        guard let found = await findings(), !Task.isCancelled else { return .unreadable }
        guard !found.isEmpty else { return .unchanged }
        if let rendered { return await rendered.value }
        let task = Task { [image, scale, mode] () -> Outcome in
            guard let out = await Self.renderInBackground(image, scale: scale, covering: found, mode: mode) else { return .unreadable }
            return .redacted(out, count: found.count)
        }
        rendered = task
        return await task.value
    }

    @concurrent
    nonisolated static func renderInBackground(_ image: CGImage, scale: CGFloat, covering findings: [SensitiveFinding],
                                               mode: ConcealMode) async -> CGImage? {
        render(image, scale: scale, covering: findings, mode: mode)
    }

    /// `image` with a conceal in `mode` over each finding, at its own pixel size.
    nonisolated static func render(_ image: CGImage, scale: CGFloat, covering findings: [SensitiveFinding], mode: ConcealMode) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        var document = EditorDocument(imageSize: size, scale: scale)
        var style = AnnotationStyle.default
        style.conceal = mode
        // At least medium strength: a light blur over small text can still be read.
        style.sizeStep = max(style.sizeStep, 3)
        let bounds = CGRect(origin: .zero, size: size)
        let conceals = findings.compactMap { f in
            AnnotationGeometry.clampedToImage(Annotation(id: UUID(), shape: .conceal(f.box, mode: mode, regions: []), style: style), imageRect: bounds)
        }
        document.apply(group: conceals.map { .add($0) })
        return Exporter.render(base: image, document: document, scale: scale)
    }

    /// The toast after an automatic or card output that redacted first.
    public static func redactedText(_ count: Int, then output: String) -> String {
        "Redacted \(count == 1 ? "1 item" : "\(count) items"), then \(output)"
    }

    /// The toast when the image couldn't be read, so `output` didn't happen.
    public static func unreadableText(_ output: String) -> String {
        "Couldn't check the image for sensitive info, so it wasn't \(output)"
    }
}
