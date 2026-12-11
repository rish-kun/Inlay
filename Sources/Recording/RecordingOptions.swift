import CoreGraphics
import Foundation

/// What a recording shows: a whole display, an area of one, or a single window.
public enum RecordingTarget: Sendable, Equatable {
    case display(CGDirectDisplayID)
    /// An area in global CoreGraphics points (top-left origin, y down), on the display that holds it.
    case area(CGRect, display: CGDirectDisplayID)
    case window(CGWindowID)
}

/// The video codec of the recorded file.
public enum RecordingCodec: String, Sendable, CaseIterable {
    /// Plays everywhere (browsers, chat apps, older devices).
    case h264
    /// About half the size at the same quality; plays on Apple devices and modern browsers.
    case hevc
}

/// Which sound goes into the recording.
public enum RecordingAudio: String, Sendable, CaseIterable {
    case none, mic, system, both
    public var system: Bool { self == .system || self == .both }
    public var microphone: Bool { self == .mic || self == .both }
}

/// How a recording is made.
public struct RecordingOptions: Sendable, Equatable {
    public var fps: Int
    public var codec: RecordingCodec
    public var showsCursor: Bool
    /// A ring drawn into the video at each mouse click.
    public var clickHighlights: Bool
    /// Shortcuts pressed (⌘C, ⇧⌘4, Return…) drawn in a pill at the bottom of the video.
    public var keystrokes: Bool
    public var audio: RecordingAudio
    /// Stops by itself after this many seconds of recording (paused time doesn't count).
    public var maxSeconds: Double?

    public init(fps: Int = 30, codec: RecordingCodec = .h264, showsCursor: Bool = true, clickHighlights: Bool = false,
                keystrokes: Bool = false, audio: RecordingAudio = .none, maxSeconds: Double? = nil) {
        self.fps = fps
        self.codec = codec
        self.showsCursor = showsCursor
        self.clickHighlights = clickHighlights
        self.keystrokes = keystrokes
        self.audio = audio
        self.maxSeconds = maxSeconds
    }

    /// The frame rates offered; anything else is taken to the nearest.
    public static let frameRates = [30, 60]
}
