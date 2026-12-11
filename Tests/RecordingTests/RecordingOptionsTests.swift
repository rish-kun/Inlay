import Testing
@testable import Recording

@Test func audioChoicesSayWhichSourcesTheyUse() {
    #expect(RecordingAudio.both.system && RecordingAudio.both.microphone)
    #expect(!RecordingAudio.none.system && !RecordingAudio.none.microphone)
    #expect(RecordingAudio.mic.microphone && !RecordingAudio.mic.system)
}
