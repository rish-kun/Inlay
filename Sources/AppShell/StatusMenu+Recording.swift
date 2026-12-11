import AppKit
import Recording
import SnaplineUI

/// The menu-bar item while recording: the record mark and the time recorded, so the human can see
/// at a glance that the screen is being recorded (an agent's quiet recording included) and stop it
/// from the dropdown. Back to the plain icon (with the command line's dot, if it's busy) after.
extension StatusMenu {
    struct RecordingState: Equatable {
        var time: String
        var paused: Bool
        /// An agent started it.
        var agent: Bool
    }

    func showRecording(_ state: RecordingState?) {
        guard let button = item.button else { return }
        guard let state else {
            item.length = NSStatusItem.squareLength
            button.title = ""
            button.imagePosition = .imageOnly
            let plain = SLIcon.menuBar.image(pointSize: 18, color: .black)
            let image = commandLineActive ? Self.withDot(plain) : plain
            image.isTemplate = true
            button.image = image
            button.toolTip = commandLineActive ? "Inlay — a command-line request is running" : "Inlay"
            button.setAccessibilityLabel(commandLineActive ? "Inlay, command line running" : "Inlay")
            return
        }
        let image = (state.paused ? RecordingGlyph.pause : RecordingGlyph.record).image(pointSize: 16, color: .black)
        image.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
        // Monospaced digits, so the item doesn't change width every second.
        button.attributedTitle = NSAttributedString(string: " " + state.time,
                                                    attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
        item.length = NSStatusItem.variableLength
        let who = state.agent ? "An agent is recording the screen" : "Recording the screen"
        button.toolTip = "\(who) (\(state.time)\(state.paused ? ", paused" : ""))"
        button.setAccessibilityLabel("Inlay, \(who.lowercased()), \(state.time)\(state.paused ? ", paused" : "")")
    }
}
