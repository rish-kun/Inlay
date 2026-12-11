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
    var scan: [SensitiveFinding] = []
    /// Indices into `scan` already offered (inside the crop at some redaction): what the user
    /// un-redacted after that stays as they left it.
    var offered: Set<Int> = []
    /// Reads the image: the OCR helper; tests hand in made-up findings.
    var scanner: @MainActor (CGImage, Set<SensitiveKind>) async -> [SensitiveFinding]? = { image, kinds in
        await OCRProcess.sensitiveFindings(image, kinds: kinds)
    }
    let review = SLPopover()
    weak var reviewView: RedactionReviewView?
}
