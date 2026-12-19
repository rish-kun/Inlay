import AppKit
import Annotations
import Recognition
import SnaplineUI

/// How auto-redaction hides what it finds. Each is one of the conceal modes the Blur tool draws,
/// over the finding's own box (never a text-only mode: the box already is the text).
public enum RedactionStyle: String, CaseIterable, Sendable {
    case blur, pixelate
    /// Filled with the colour around it (the Erase conceal): the text is simply gone.
    case solid

    public var mode: ConcealMode {
        switch self {
        case .blur: .blur
        case .pixelate: .pixelate
        case .solid: .erase
        }
    }

    /// The style closest to a Blur tool mode.
    public init(_ mode: ConcealMode) {
        switch mode {
        case .blur, .blurText: self = .blur
        case .pixelate, .pixelateText: self = .pixelate
        case .erase, .eraseText: self = .solid
        }
    }

    public var title: String {
        switch self {
        case .blur: "Blur"
        case .pixelate: "Pixelate"
        case .solid: "Solid fill"
        }
    }
}

/// Settings ▸ Privacy, as the editor needs them.
public struct RedactionPreferences: Sendable, Equatable {
    /// What Redact looks for.
    public var kinds: Set<SensitiveKind>
    /// How it hides it; nil follows the Blur tool's mode.
    public var style: RedactionStyle?
    /// Copy, Save, Save As and Esc's copy redact first (once per image; what the user then
    /// un-redacts stays visible).
    public var beforeOutput: Bool

    public init(kinds: Set<SensitiveKind> = SensitiveKind.defaults, style: RedactionStyle? = nil, beforeOutput: Bool = false) {
        self.kinds = kinds
        self.style = style
        self.beforeOutput = beforeOutput
    }
}

/// A finding and what was done about it (`EditorWindowController.scriptRedact`).
public struct RedactionFinding: Sendable {
    public var finding: SensitiveFinding
    /// The conceal added for it (nil: a dry run, or it was already hidden).
    public var annotation: Annotation?
    /// An existing blur, pixelate or erase already covers it, so nothing was added.
    public var alreadyHidden: Bool
}

/// One editor's redaction state, made on first use: the last redaction's findings and their
/// conceals (for the review popover and the toast's Undo), the scan in progress, and which image
/// was last scanned before an output.
@MainActor
final class RedactionState {
    struct Item {
        var finding: SensitiveFinding
        var annotation: Annotation
    }

    var items: [Item] = []
    /// The undo depth right after the redaction's step: it is still the last change while this holds.
    var depthAfter = 0
    var task: Task<String?, Never>?
    /// The base image last scanned, the kinds looked for, and everything found anywhere in it
    /// (outside the crop too), so Copy then Save scans once, and a crop widened later still has its
    /// newly shown findings hidden before an output.
    var scannedBase: CGImage?
    var scannedKinds: Set<SensitiveKind> = []
    /// The same pixels may be pasted more than once, moved, clipped, or placed above an
    /// existing conceal. Re-map cached findings whenever any of those changes.
    struct Placement: Equatable {
        let id: UUID
        let image: CGImage
        let rect: CGRect
        let visible: CGRect
        let concealsBelow: [UUID]

        static func == (a: Self, b: Self) -> Bool {
            a.id == b.id && a.image === b.image && a.rect == b.rect && a.visible == b.visible && a.concealsBelow == b.concealsBelow
        }
    }
    var scannedAssets: [Placement] = []
    struct Hit {
        let finding: SensitiveFinding
        /// Nil for the base image. Only a conceal above this layer can hide the finding.
        let source: UUID?
    }
    var scan: [Hit] = []
    /// Indices into `scan` already offered (inside the crop at some redaction): what the user
    /// un-redacted after that stays as they left it.
    var offered: Set<Int> = []
    /// Reads the image: the OCR helper; tests hand in made-up findings.
    var scanner: @MainActor (CGImage, Set<SensitiveKind>) async -> [SensitiveFinding]? = { image, kinds in
        await OCRProcess.sensitiveFindings(image, kinds: kinds)
    }
    let review = SLPopover()
    weak var reviewView: RedactionReviewView?

    /// Keep the pixels alive with their identity. Drop obsolete entries after a turn, a
    /// rasterization or a change of kinds, so old full-size images don't accumulate.
    private struct Key: Hashable {
        let image: ObjectIdentifier
        let kinds: Set<SensitiveKind>
    }
    private var readings: [Key: SensitiveReading] = [:]

    func keepReadings(of images: Set<ObjectIdentifier>, kinds: Set<SensitiveKind>) {
        // Keep in-flight passes reachable by cancelReading even if another scan starts.
        readings = readings.filter { $0.value.isRunning || (images.contains($0.key.image) && $0.key.kinds == kinds) }
    }

    func hasReading(of image: CGImage, kinds: Set<SensitiveKind>) -> Bool {
        readings[Key(image: ObjectIdentifier(image), kinds: kinds)]?.failed == false
    }

    func read(_ image: CGImage, kinds: Set<SensitiveKind>,
              using read: (@MainActor () async -> [SensitiveFinding]?)? = nil) async -> [SensitiveFinding]? {
        let key = Key(image: ObjectIdentifier(image), kinds: kinds)
        if let reading = readings[key], !reading.failed { return await reading.value() }
        let scanner = scanner
        let reading = SensitiveReading(image: image, read: read ?? { await scanner(image, kinds) })
        readings[key] = reading
        return await reading.value()
    }

    func cancelReading() {
        task?.cancel()
        for reading in readings.values { reading.cancel() }
        readings.removeAll()
    }
}

/// A single OCR pass with independent waiters. Only the last cancellation stops the helper.
/// Successful readings can be reused, while a failed or cancelled one must be replaced.
@MainActor
final class SensitiveReading {
    private let image: CGImage
    private var read: (@MainActor () async -> [SensitiveFinding]?)?
    private var task: Task<Void, Never>?
    private var waiters: [UUID: CheckedContinuation<[SensitiveFinding]?, Never>] = [:]
    private var result: [SensitiveFinding]?
    private(set) var failed = false
    var isRunning: Bool { !waiters.isEmpty }

    init(image: CGImage, read: @escaping @MainActor () async -> [SensitiveFinding]?) {
        self.image = image
        self.read = read
    }

    func value() async -> [SensitiveFinding]? {
        guard !Task.isCancelled, !failed else { return nil }
        if let result { return result }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters[id] = continuation
                guard let read else { return }
                self.read = nil
                // Register interest in a capture's reading before its card can go away.
                task = Task.immediate { [weak self] in
                    let found = await read()
                    self?.finish(found)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.resume(returning: nil)
        if waiters.isEmpty { cancel() }
    }

    func cancel() {
        task?.cancel()
        finish(nil)
    }

    private func finish(_ found: [SensitiveFinding]?) {
        guard !failed else { return }
        failed = found == nil
        result = found
        for waiter in waiters.values { waiter.resume(returning: found) }
        waiters.removeAll()
    }
}
