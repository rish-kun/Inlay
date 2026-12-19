import AppKit
import Annotations
import Editor
import Imaging
import Overlay
import Recognition

public enum AreaPresentation: String, Sendable, CaseIterable { case editor, thumbnail }
public enum CaptureCursor: String, Sendable, CaseIterable { case auto, include, exclude }
/// What window captures sit on, in Shottr's tile order.
public enum WindowBackground: String, Sendable, CaseIterable { case wallpaper, transparent, solid, trimShadow }

public struct StoredArea: Codable, Equatable, Sendable {
    public var cgRect: CGRect
    public var displayID: UInt32
    public init(cgRect: CGRect, displayID: UInt32) {
        self.cgRect = cgRect
        self.displayID = displayID
    }
}

/// App preferences backed by `UserDefaults`. Every setter posts `Settings.didChange`.
@MainActor
public final class Settings {
    public static let didChange = Notification.Name("SnaplineSettingsDidChange")
    public static let shared = Settings(defaults: .standard)

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Registration failures from the last hotkey sync (in memory only).
    public var hotkeyErrors: [HotkeyAction: HotkeyError] = [:]

    public var afterCaptureShow: Bool { get { bool("afterCaptureShow", true) } set { set(newValue, "afterCaptureShow") } }
    public var afterCaptureCopy: Bool { get { bool("afterCaptureCopy", true) } set { set(newValue, "afterCaptureCopy") } }
    public var afterCaptureSave: Bool { get { bool("afterCaptureSave", false) } set { set(newValue, "afterCaptureSave") } }
    public var downscaleRetina: Bool { get { bool("downscaleRetina", false) } set { set(newValue, "downscaleRetina") } }
    public var escCopies: Bool { get { bool("escCopies", true) } set { set(newValue, "escCopies") } }
    /// A Copy or Save of the image in the editor closes it once done, as in Shottr.
    public var closeEditorAfterOutput: Bool { get { bool("closeEditorAfterOutput", true) } set { set(newValue, "closeEditorAfterOutput") } }
    public var launchAtLogin: Bool { get { bool("launchAtLogin", false) } set { set(newValue, "launchAtLogin") } }
    public var hideMenuBarIcon: Bool { get { bool("hideMenuBarIcon", false) } set { set(newValue, "hideMenuBarIcon") } }
    /// Restore Previous Capture keeps recent captures on disk (as Shottr does).
    public var keepCaptureHistory: Bool { get { bool("keepCaptureHistory", true) } set { set(newValue, "keepCaptureHistory") } }
    /// The `inlay` command line may control the app (Settings ▸ Advanced). Off: there's no socket at all.
    public var allowCommandLine: Bool { get { bool("allowCommandLine", false) } set { set(newValue, "allowCommandLine") } }
    /// A command-line capture says so with a toast; off, only the menu-bar icon's dot shows it.
    public var notifyOnCommandLineCapture: Bool {
        get { bool("notifyOnCommandLineCapture", false) }
        set { set(newValue, "notifyOnCommandLineCapture") }
    }
    /// The app installs and refreshes the agent skill for Claude Code and Codex (`SkillInstaller`).
    public var keepAgentSkill: Bool { get { bool("keepAgentSkill", true) } set { set(newValue, "keepAgentSkill") } }
    /// Inlay learns the look each app's captures are finished with and starts the next one in it
    /// (Settings ▸ Styles). Off: nothing is learned or applied from what was learned; pinned styles still apply.
    public var learnAppStyles: Bool { get { bool("learnAppStyles", true) } set { set(newValue, "learnAppStyles") } }

    public var areaPresentation: AreaPresentation { get { raw("areaPresentation", .thumbnail) } set { set(newValue.rawValue, "areaPresentation") } }
    public var thumbnailHide: ThumbnailHide { get { raw("thumbnailHide", .auto) } set { set(newValue.rawValue, "thumbnailHide") } }
    /// When the post-capture card closes by itself; hovering the stack pauses it.
    public var thumbnailAutoClose: ThumbnailAutoClose {
        get { ThumbnailAutoClose(rawValue: defaults.object(forKey: "thumbnailAutoClose") as? Int ?? 0) ?? .never }
        set { set(newValue.rawValue, "thumbnailAutoClose") }
    }
    /// Play the system's screen-capture sound with each capture.
    public var captureSound: Bool { get { bool("captureSound", false) } set { set(newValue, "captureSound") } }
    /// A light trackpad tap when something snaps into place (`SLHaptics`).
    public var hapticFeedback: Bool { get { bool("hapticFeedback", true) } set { set(newValue, "hapticFeedback") } }
    public var saveFormat: SaveFormat { get { raw("saveFormat", .auto) } set { set(newValue.rawValue, "saveFormat") } }
    public var captureCursor: CaptureCursor { get { raw("captureCursor", .exclude) } set { set(newValue.rawValue, "captureCursor") } }
    public var windowBackground: WindowBackground { get { raw("windowBackground", .transparent) } set { set(newValue.rawValue, "windowBackground") } }
    /// Format for colours copied in the editor (Tab, Shift-Tab, C).
    public var colorFormat: ColorFormat { get { raw("colorFormat", .hex) } set { set(newValue.rawValue, "colorFormat") } }
    public var contrastMode: ContrastMode { get { raw("contrastMode", .wcag) } set { set(newValue.rawValue, "contrastMode") } }
    public var convertToSRGB: Bool { get { bool("convertToSRGB", true) } set { set(newValue, "convertToSRGB") } }
    /// What the editor's canvas shows past the image when annotations extend it.
    public var extendedCanvas: ExtendedCanvas { get { raw("extendedCanvas", .imageBackground) } set { set(newValue.rawValue, "extendedCanvas") } }
    /// Solid Color window background, "#RRGGBB".
    public var windowSolidColor: String {
        get { defaults.string(forKey: "windowSolidColor") ?? "#E9E9EB" }
        set { set(newValue, "windowSolidColor") }
    }
    /// The backdrop the editor's Backdrop tool starts with.
    public var lastBackdrop: Backdrop? {
        get { decode("lastBackdrop") }
        set { encode(newValue, "lastBackdrop") }
    }

    /// What the editor needs to know from these settings.
    public var editorPreferences: EditorPreferences {
        EditorPreferences(escCopies: escCopies, colorFormat: colorFormat, contrastMode: contrastMode, convertToSRGB: convertToSRGB,
                          lastBackdrop: lastBackdrop, extendedCanvas: extendedCanvas, redaction: redaction)
    }

    // MARK: Privacy (Settings ▸ Privacy)

    /// What Redact Sensitive Info looks for; everything but names until the user chooses.
    public var redactKinds: Set<SensitiveKind> {
        get { defaults.stringArray(forKey: "redactKinds").map { Set($0.compactMap(SensitiveKind.init(rawValue:))) } ?? SensitiveKind.defaults }
        set { set(newValue.map(\.rawValue).sorted(), "redactKinds") }
    }
    /// How it hides what it finds; nil follows the Blur tool's mode.
    public var redactStyle: RedactionStyle? {
        get { defaults.string(forKey: "redactStyle").flatMap(RedactionStyle.init(rawValue:)) }
        set { set(newValue?.rawValue, "redactStyle") }
    }
    /// Copy, Save and drag-out redact first: the editor's, a capture card's, and the automatic ones after a capture.
    public var redactBeforeOutput: Bool { get { bool("redactBeforeOutput", false) } set { set(newValue, "redactBeforeOutput") } }
    public var redaction: RedactionPreferences {
        RedactionPreferences(kinds: redactKinds, style: redactStyle, beforeOutput: redactBeforeOutput)
    }

    public var fileNameTemplate: String {
        get { defaults.string(forKey: "fileNameTemplate") ?? "SCR-%Y%m%d-%T" }
        set { set(newValue, "fileNameTemplate") }
    }

    public var saveFolder: URL {
        get {
            if let path = defaults.string(forKey: "saveFolder") { return URL(fileURLWithPath: path) }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Desktop")
        }
        set { set(newValue.path, "saveFolder") }
    }

    public static let defaultHotkeys: [HotkeyAction: Hotkey] = [
        .fullscreen: Hotkey(keyCode: 0x12, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue),
        .area: Hotkey(keyCode: 0x13, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue),
        .ocr: Hotkey(keyCode: 0x1F, modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue),
        // All-in-one: ⇧⌘6 (⇧⌘5 is macOS's own screenshot toolbar).
        .allInOne: Hotkey(keyCode: 0x16, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue),
        // Record Screen: ⇧⌘7, next to All-in-One (cleared in Hotkeys, it's off).
        .record: Hotkey(keyCode: 0x1A, modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue),
    ]

    /// Phase 1 stored hotkeys without recording which actions existed; its OCR slot had no
    /// default then, so it counts as unseen and picks up the new one.
    private static let phase1Actions: [String] = ["fullscreen", "area", "repeatArea", "activeWindow", "anyWindow", "delayed"]

    /// The user's hotkeys. Actions added since they last saved get their defaults (unless
    /// that combination is already in use); actions they cleared stay cleared.
    public var hotkeys: [HotkeyAction: Hotkey] {
        get {
            guard var stored: [HotkeyAction: Hotkey] = decode("hotkeys") else { return Self.defaultHotkeys }
            let known = Set(defaults.stringArray(forKey: "knownHotkeyActions") ?? Self.phase1Actions)
            for action in HotkeyAction.allCases where !known.contains(action.rawValue) {
                if let hk = Self.defaultHotkeys[action], !stored.values.contains(hk) { stored[action] = hk }
            }
            return stored
        }
        set {
            defaults.set(HotkeyAction.allCases.map(\.rawValue), forKey: "knownHotkeyActions")
            encode(newValue, "hotkeys")
        }
    }

    /// Text recognition language (BCP-47), or nil to detect it.
    public var ocrLanguage: String? {
        get { defaults.string(forKey: "ocrLanguage") }
        set { set(newValue, "ocrLanguage") }
    }
    /// Scrolling capture stops at this height, in pixels (1,000…200,000).
    public var scrollMaxHeight: Int {
        get { (defaults.object(forKey: "scrollMaxHeight") as? Int).map(Self.clampMaxHeight) ?? 20_000 }
        set { set(Self.clampMaxHeight(newValue), "scrollMaxHeight") }
    }
    /// Auto-scroll step, 0 (gentle) … 3 (fast).
    public var scrollSpeed: Int {
        get { min(max(defaults.object(forKey: "scrollSpeed") as? Int ?? 2, 0), 3) }
        set { set(min(max(newValue, 0), 3), "scrollSpeed") }
    }
    static func clampMaxHeight(_ v: Int) -> Int { min(max(v, 1_000), 200_000) }

    public var ocrRemoveLineBreaks: Bool { get { bool("ocrRemoveLineBreaks", false) } set { set(newValue, "ocrRemoveLineBreaks") } }

    // MARK: Capture (Settings ▸ Capture)

    /// Window captures keep their shadow (macOS's own, or a drawn one on a padded canvas).
    public var windowShadow: Bool { get { bool("windowShadow", true) } set { set(newValue, "windowShadow") } }
    /// Points of space around window captures, 0 (none, as captured) … 100.
    public var windowPadding: Int {
        get { Self.clampPadding(defaults.object(forKey: "windowPadding") as? Int ?? 0) }
        set { set(Self.clampPadding(newValue), "windowPadding") }
    }
    static func clampPadding(_ v: Int) -> Int { min(max(v, 0), 100) }
    /// Leave Finder's desktop icons out of screen and area captures.
    public var hideDesktopIcons: Bool { get { bool("hideDesktopIcons", false) } set { set(newValue, "hideDesktopIcons") } }
    /// Lines across the whole screen through the pointer while selecting an area.
    public var crosshairLines: Bool { get { bool("crosshairLines", false) } set { set(newValue, "crosshairLines") } }
    /// The mode the all-in-one capture last ended in, which it starts in next time.
    public var allInOneMode: CaptureMode { get { raw("allInOneMode", .area) } set { set(newValue.rawValue, "allInOneMode") } }

    public var lastArea: StoredArea? {
        get { decode("lastArea") }
        set { encode(newValue, "lastArea") }
    }

    // MARK: - Storage helpers

    /// For settings kept in files of their own (Settings+Recording.swift): the store, and a write that posts `didChange`.
    var store: UserDefaults { defaults }
    func store(_ value: (any Sendable)?, forKey key: String) { set(value, key) }

    private func bool(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    private func raw<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        guard let s = defaults.string(forKey: key) else { return fallback }
        return T(rawValue: s) ?? fallback
    }

    private func set(_ value: (any Sendable)?, _ key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func decode<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func encode<T: Encodable>(_ value: T?, _ key: String) {
        set(value.flatMap { try? JSONEncoder().encode($0) }, key)
    }
}
