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
