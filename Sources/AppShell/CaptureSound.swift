import AppKit

/// The optional capture sound (Settings ▸ General ▸ Capture sound): macOS's own screen-capture
/// sound, read from where the system keeps it. Loaded on first use and kept; if none of the files
/// is there, captures stay silent.
@MainActor
enum CaptureSound {
    static let candidates = [
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Grab.aif",
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Shutter.aif",
    ]

    /// The first of `candidates` on disk.
    static var url: URL? {
        candidates.lazy.map { URL(fileURLWithPath: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static var sound: NSSound?

    static func play() {
        if sound == nil, let url { sound = NSSound(contentsOf: url, byReference: true) }
        guard let sound else { return }
        if sound.isPlaying { sound.stop() }
        sound.play()
    }
}

/// The welcome guide's success sound, when a permission is allowed: one of macOS's own alert
/// sounds, played quietly. Nothing is bundled. It stays silent when the user has turned off
/// System Settings ▸ Sound ▸ Play user interface sound effects, or when none of the sounds is there.
@MainActor
enum SuccessSound {
    /// Looked up by name in the system's sound folders, first found wins.
    static let names = ["Glass", "Tink"]
    static let volume: Float = 0.35

    /// System Settings ▸ Sound ▸ Play user interface sound effects (on unless turned off).
    static var interfaceSoundsOn: Bool {
        (UserDefaults.standard.object(forKey: "com.apple.sound.uiaudio.enabled") as? Int ?? 1) != 0
    }

    /// Plays it (tests count plays instead).
    static var play: @MainActor () -> Void = {
        guard interfaceSoundsOn else { return }
        if sound == nil {
            sound = names.lazy.compactMap { NSSound(named: NSSound.Name($0))?.copy() as? NSSound }.first
            sound?.volume = volume
        }
        guard let sound else { return }
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    private static var sound: NSSound?
}
