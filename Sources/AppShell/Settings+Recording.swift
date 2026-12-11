import Foundation
import Recording

/// Settings ▸ Capture ▸ Recording: how screen recordings are made and the GIF export's defaults.
extension Settings {
    /// 30 or 60 frames per second.
    public var recordFPS: Int {
        get {
            let v = store.object(forKey: "recordFPS") as? Int ?? 30
            return RecordingOptions.frameRates.contains(v) ? v : 30
        }
        set { store(RecordingOptions.frameRates.contains(newValue) ? newValue : 30, forKey: "recordFPS") }
    }
    public var recordCodec: RecordingCodec {
        get { store.string(forKey: "recordCodec").flatMap(RecordingCodec.init(rawValue:)) ?? .h264 }
        set { store(newValue.rawValue, forKey: "recordCodec") }
    }
    /// The pointer shows in recordings (unlike screenshots, where it's left out by default).
    public var recordCursor: Bool {
        get { store.object(forKey: "recordCursor") as? Bool ?? true }
        set { store(newValue, forKey: "recordCursor") }
    }
    public var recordClicks: Bool {
        get { store.object(forKey: "recordClicks") as? Bool ?? false }
        set { store(newValue, forKey: "recordClicks") }
    }
    public var recordKeys: Bool {
        get { store.object(forKey: "recordKeys") as? Bool ?? false }
        set { store(newValue, forKey: "recordKeys") }
    }
    public var recordAudio: RecordingAudio {
        get { store.string(forKey: "recordAudio").flatMap(RecordingAudio.init(rawValue:)) ?? .none }
        set { store(newValue.rawValue, forKey: "recordAudio") }
    }
    /// The trim window's GIF frame rate.
    public var gifFPS: Int {
        get {
            let v = store.object(forKey: "gifFPS") as? Int ?? 15
            return GIFOptions.frameRates.contains(v) ? v : 15
        }
        set { store(GIFOptions.frameRates.contains(newValue) ? newValue : 15, forKey: "gifFPS") }
    }
    /// The trim window's GIF width in pixels; nil keeps the recording's.
    public var gifWidth: Int? {
        get {
            let v = store.object(forKey: "gifWidth") as? Int ?? 640
            return v <= 0 ? nil : v
        }
        set { store(newValue ?? 0, forKey: "gifWidth") }
    }

    /// How the human's recordings are made, from these settings.
    var recordingOptions: RecordingOptions {
        RecordingOptions(fps: recordFPS, codec: recordCodec, showsCursor: recordCursor, clickHighlights: recordClicks,
                         keystrokes: recordKeys, audio: recordAudio)
    }
}
