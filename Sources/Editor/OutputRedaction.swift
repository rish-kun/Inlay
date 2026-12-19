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
    private var task: Task<Outcome, Never>?
    private var reading: Task<[SensitiveFinding]?, Never>?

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

    /// What the one reading of the image found (nil: it couldn't be read), started on first use and
    /// shared after: by every output here, and by an editor opened on the same capture.
    public func findings() async -> [SensitiveFinding]? {
        if let reading { return await reading.value }
        guard !kinds.isEmpty else { return [] }
        let image = image, kinds = kinds, scanner = scanner
        let t = Task { @MainActor in await scanner(image, kinds) }
        reading = t
        return await t.value
    }

    /// Starts reading the image now, in the background, so the first output doesn't wait for it.
    public func prefetch() {
        guard task == nil else { return }
        Task { _ = await outcome() }
    }

    /// The outcome, worked out on first use and shared after. The redacted copy is drawn off the
    /// main thread.
    public func outcome() async -> Outcome {
        if let task { return await task.value }
        let image = image, scale = scale, mode = mode
        let t = Task { @MainActor () -> Outcome in
            guard let found = await self.findings() else { return .unreadable }
            guard !found.isEmpty else { return .unchanged }
            guard let out = await Self.renderInBackground(image, scale: scale, covering: found, mode: mode) else { return .unreadable }
            return .redacted(out, count: found.count)
        }
        task = t
        return await t.value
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
