import CoreGraphics
import Foundation
import Testing
import TestSupport
@testable import Recognition

@Test func requestRoundTripsThroughThePipeFormat() {
    let img = TestImages.topRowRed(width: 30, height: 20)
    let header = OCRProcess.Header(kind: .words, width: 30, height: 20, language: "en-US")
    let data = OCRProcess.encode(header, image: img)!
    guard let (h, decoded) = OCRProcess.decode(data) else { Issue.record(); return }
    #expect(h == header && decoded.width == 30 && decoded.height == 20)
    // Upright: the red row is still at the top.
    let ctx = CGContext(data: nil, width: 30, height: 20, bitsPerComponent: 8, bytesPerRow: 120, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(decoded, in: CGRect(x: 0, y: 0, width: 30, height: 20))
    let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
    #expect(px[0] == 255 && px[1] == 0)                 // top-left
    #expect(px[19 * 120 + 1] == 255)                    // bottom-left is white
}

@Test func malformedRequestsAreRejected() {
    #expect(OCRProcess.decode(Data("nonsense".utf8)) == nil)
    var short = try! JSONEncoder().encode(OCRProcess.Header(kind: .text, width: 10, height: 10, language: nil))
    short.append(contentsOf: [10, 1, 2, 3])
    #expect(OCRProcess.decode(short) == nil)
}

@Test func helperHandlesARequestInProcess() async {
    let reply = await OCRProcess.handle(Data("garbage\n".utf8))
    #expect(reply == OCRProcess.Reply())
}
