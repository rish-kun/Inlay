import CoreGraphics
import CoreText
import Foundation
import Testing
import TestSupport
import Vision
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
    // Vision's word split varies between runs on macOS 27 (sometimes two words share a box while
    // its model is still loading), so ask up to three times; the check itself stays strict.
    let image = rendered("alpha beta gamma"), area = CGRect(x: 0, y: 0, width: 900, height: 160)
    var boxes = await Recognizer.wordBoxes(image, in: area)
    for _ in 0..<2 where boxes.count != 3 { boxes = await Recognizer.wordBoxes(image, in: area) }
    #expect(boxes.count == 3, "\(boxes)")
    #expect(boxes.allSatisfy { $0.minY > 40 && $0.maxY < 160 })
}

@Test func findsNoTextInSolidImage() async {
    let result = await Recognizer.recognize(TestImages.solid(width: 300, height: 200, rgba: (128, 128, 128, 255)), language: nil)
    #expect(result.isEmpty)
}

// MARK: - Word boxes: one retry, accurate model only (a faked Vision call, no real timing)

private struct VisionBusy: Error {}

@Test func wordBoxesRetryOnceWhenTheFirstAttemptThrows() async {
    let image = TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255))
    var levels: [RecognizeTextRequest.RecognitionLevel] = []
    var cropSizes: [CGSize] = []
    let boxes = await Recognizer.wordBoxes(image, in: CGRect(x: 100, y: 50, width: 200, height: 100), retryAfter: .zero) { crop, level in
        levels.append(level)
        cropSizes.append(CGSize(width: crop.width, height: crop.height))
        if levels.count == 1 { throw VisionBusy() }
        return [CGRect(x: 10, y: 20, width: 30, height: 12), CGRect(x: 190, y: 90, width: 40, height: 40)]
    }
    // Retried once, on the same crop, with the accurate model both times; boxes back in image
    // pixels, clipped to the rect.
    #expect(levels == [.accurate, .accurate] && cropSizes == [CGSize(width: 200, height: 100), CGSize(width: 200, height: 100)])
    #expect(boxes == [CGRect(x: 110, y: 70, width: 30, height: 12), CGRect(x: 290, y: 140, width: 10, height: 10)])
}

@Test func wordBoxesGiveNothingWhenBothAttemptsThrowAndNeverTryTheFastModel() async {
    let image = TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255))
    var levels: [RecognizeTextRequest.RecognitionLevel] = []
    let boxes = await Recognizer.wordBoxes(image, in: CGRect(x: 0, y: 0, width: 400, height: 300), retryAfter: .zero) { _, level in
        levels.append(level)
        throw VisionBusy()
    }
    #expect(boxes.isEmpty && levels == [.accurate, .accurate])
}

@Test func wordBoxesAskOnceWhenTheFirstAttemptWorks() async {
    let image = TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255))
    var calls = 0
    let boxes = await Recognizer.wordBoxes(image, in: CGRect(x: 0, y: 0, width: 400, height: 300), retryAfter: .zero) { _, level in
        calls += 1
        #expect(level == .accurate)
        return [CGRect(x: 1, y: 2, width: 3, height: 4)]
    }
    #expect(calls == 1 && boxes == [CGRect(x: 1, y: 2, width: 3, height: 4)])
}
