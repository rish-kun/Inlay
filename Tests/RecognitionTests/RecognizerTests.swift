import CoreGraphics
import CoreText
import Foundation
import Testing
import TestSupport
@testable import Recognition

@Test func accurateTimeoutFallsBackToFast() async {
    let start = ContinuousClock.now
    let result = await Recognizer.withTimeout(.milliseconds(100), primary: { () async -> String? in
        // Ignores cancellation, like a hung Vision compile.
        await withCheckedContinuation { c in DispatchQueue.global().asyncAfter(deadline: .now() + 2) { c.resume() } }
        return "slow"
    }, fallback: { "fast" })
    #expect(result == "fast")
    #expect(ContinuousClock.now - start < .seconds(1))
}

@Test func primaryWinsWhenInTime() async {
    let r = await Recognizer.withTimeout(.seconds(2), primary: { "accurate" }, fallback: { "fast" })
    #expect(r == "accurate")
}

@Test func joinedOrdersLinesAndRemovesBreaks() {
    let lines = [
        TextLine(text: "world", box: CGRect(x: 100, y: 0, width: 50, height: 20)),
        TextLine(text: "Hello", box: CGRect(x: 0, y: 2, width: 50, height: 20)),
        TextLine(text: "next-", box: CGRect(x: 0, y: 30, width: 50, height: 20)),
        TextLine(text: "line", box: CGRect(x: 0, y: 60, width: 50, height: 20)),
    ]
    #expect(Recognizer.joined(lines, removeLineBreaks: false) == "Hello world\nnext-\nline")
    #expect(Recognizer.joined(lines, removeLineBreaks: true) == "Hello world nextline")
}

private func rendered(_ text: String, width: Int = 900, height: Int = 160) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let font = CTFontCreateUIFontForLanguage(.system, 56, nil)!
    let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]
    ctx.textPosition = CGPoint(x: 30, y: 55)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs)), ctx)
    return ctx.makeImage()!
}

@Test func recognizesRenderedText() async {
    let result = await Recognizer.recognize(rendered("Snapline reads text 2026"), language: nil)
    #expect(Recognizer.joined(result.lines, removeLineBreaks: false).contains("Snapline"))
    #expect(result.lines.first.map { $0.box.minY < 100 && $0.box.maxY > 60 } == true)   // top-left origin
}

@Test func wordBoxesCoverEachWord() async {
    let boxes = await Recognizer.wordBoxes(rendered("alpha beta gamma"), in: CGRect(x: 0, y: 0, width: 900, height: 160))
    #expect(boxes.count == 3)
    #expect(boxes.allSatisfy { $0.minY > 40 && $0.maxY < 160 })
}

@Test func findsNoTextInSolidImage() async {
    let result = await Recognizer.recognize(TestImages.solid(width: 300, height: 200, rgba: (128, 128, 128, 255)), language: nil)
    #expect(result.isEmpty)
}
