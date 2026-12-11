import Foundation

/// The app a capture came from: the window's owner for a window capture, else the app whose
/// window was frontmost under the middle of what was captured. Kept with the capture (its
/// history entry) so per-app styles can be learned from it and applied to the next one.
public struct SourceApp: Codable, Hashable, Sendable {
    /// Nil for a process without a bundle (a command-line tool's window); such apps are matched by name.
    public var bundleID: String?
    /// The name the app shows (Finder's), for Settings and the toast.
    public var name: String

    public init(bundleID: String?, name: String) {
        self.bundleID = bundleID
        self.name = name
    }

    /// What styles are filed under: the bundle id, which survives a rename or a localisation.
    public var key: String { bundleID ?? "name:\(name)" }
}

/// The look a document was finished with: its backdrop (the whole value, so fields added to
/// `Backdrop` later come along without changes here) and its effects stack. Annotations are the
/// content, not the look, so they aren't part of it.
public struct AppStyle: Codable, Hashable, Sendable {
    public var backdrop: Backdrop?
    public var effects: [ImageEffect]

    public init(backdrop: Backdrop?, effects: [ImageEffect]) {
        self.backdrop = backdrop
        self.effects = effects
    }

    /// No backdrop and no effects: finishing like this is a choice too (it breaks a pattern),
    /// but there is nothing to apply.
    public var isPlain: Bool { backdrop == nil && effects.isEmpty }

    /// The same look, whichever document it came from. Each document gives its effects their own
    /// ids, so those don't count.
    public func sameLook(as other: AppStyle) -> Bool {
        backdrop == other.backdrop && Self.looks(effects) == Self.looks(other.effects)
    }

    /// The effects as they look: everything but the id.
    private static func looks(_ list: [ImageEffect]) -> [ImageEffect] {
        list.map { var e = $0; e.id = Self.anyID; return e }
    }
    private static let anyID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// The effects with fresh ids, for applying to another document (ids are per document).
    public var freshEffects: [ImageEffect] {
        effects.map { var e = $0; e.id = UUID(); return e }
    }
}
