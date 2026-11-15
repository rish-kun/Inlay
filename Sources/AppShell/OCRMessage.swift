import Recognition

/// What a Recognize Text/QR result puts on the clipboard and says in its toast.
struct OCRMessage: Equatable {
    var copy: String?
    var toast: String

    static func `for`(_ r: RecognitionResult, removeLineBreaks: Bool) -> OCRMessage {
        let text = Recognizer.joined(r.lines, removeLineBreaks: removeLineBreaks)
        switch (text.isEmpty, r.codes.first) {
        case (false, nil):
            let n = r.lines.count
            return OCRMessage(copy: text, toast: "Copied text (\(n) line\(n == 1 ? "" : "s"))")
        case (false, _?):
            return OCRMessage(copy: text, toast: "Copied text · QR code found")
        case (true, let code?):
            let short = code.count > 40 ? String(code.prefix(40)) + "…" : code
            return OCRMessage(copy: code, toast: "Copied QR code: \(short)")
        case (true, nil):
            return OCRMessage(copy: nil, toast: "No text found")
        }
    }
}
