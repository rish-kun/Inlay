import CoreGraphics
import Testing
import Recognition
@testable import AppShell

private func line(_ t: String, _ y: CGFloat) -> TextLine { TextLine(text: t, box: CGRect(x: 0, y: y, width: 100, height: 20)) }

@Test func ocrMessageCases() {
    let text = RecognitionResult(lines: [line("Hello", 0), line("world", 30)], codes: [])
    #expect(OCRMessage.for(text, removeLineBreaks: false) == OCRMessage(copy: "Hello\nworld", toast: "Copied text (2 lines)"))
    #expect(OCRMessage.for(text, removeLineBreaks: true).copy == "Hello world")
    let one = RecognitionResult(lines: [line("Hi", 0)], codes: [])
    #expect(OCRMessage.for(one, removeLineBreaks: false).toast == "Copied text (1 line)")
    let code = RecognitionResult(lines: [], codes: ["https://example.com/a/very/long/path/that/keeps/going/on"])
    #expect(OCRMessage.for(code, removeLineBreaks: false)
            == OCRMessage(copy: "https://example.com/a/very/long/path/that/keeps/going/on", toast: "Copied QR code: https://example.com/a/very/long/path/tha…"))
    let both = RecognitionResult(lines: [line("Scan me", 0)], codes: ["x"])
    #expect(OCRMessage.for(both, removeLineBreaks: false) == OCRMessage(copy: "Scan me", toast: "Copied text · QR code found"))
    #expect(OCRMessage.for(RecognitionResult(lines: [], codes: []), removeLineBreaks: false) == OCRMessage(copy: nil, toast: "No text found"))
}
