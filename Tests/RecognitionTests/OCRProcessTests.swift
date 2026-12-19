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
    #expect(reply.unreadable)
}

/// The helper reads a request straight into one buffer of the pixels' size, from a pipe that
/// delivers the header and pixels in any chunking, and refuses short or oversized requests.
@Test func requestsAreReadIntoOneExactBuffer() throws {
    let img = TestImages.topRowRed(width: 300, height: 200)
    let data = try #require(OCRProcess.encode(OCRProcess.Header(kind: .text, width: 300, height: 200, language: nil), image: img))
    func viaPipe(_ bytes: Data) -> (OCRProcess.Header, CGImage)? {
        let pipe = Pipe()
        let writer = Thread {
            // Small writes, so the header and the pixels arrive split.
            var i = bytes.startIndex
            while i < bytes.endIndex {
                let end = bytes.index(i, offsetBy: 7_777, limitedBy: bytes.endIndex) ?? bytes.endIndex
                try? pipe.fileHandleForWriting.write(contentsOf: bytes[i..<end])
                i = end
            }
            try? pipe.fileHandleForWriting.close()
        }
        writer.start()
        return OCRProcess.readRequest(from: pipe.fileHandleForReading.fileDescriptor)
    }
    let (header, decoded) = try #require(viaPipe(data))
    #expect(header.width == 300 && decoded.width == 300 && decoded.height == 200)
    #expect(try #require(OCRProcess.decode(data)).1.dataProvider?.data as Data? == decoded.dataProvider?.data as Data?)
    #expect(viaPipe(data.prefix(data.count - 10)) == nil)
    let huge = Data(#"{"kind":"text","width":100000,"height":100000}"#.utf8) + Data([10])
    #expect(viaPipe(huge) == nil)
}

@Test func overflowingDimensionsAreRejectedBeforeComputingTheByteCount() throws {
    for (width, height) in [(Int.max, 2), (2, Int.max), (Int.max, 1), (0, 1), (1, 0), (-1, -1)] {
        let header = OCRProcess.Header(kind: .sensitive, width: width, height: height, language: nil)
        let bytes = try JSONEncoder().encode(header) + Data([10])
        #expect(OCRProcess.decode(bytes) == nil)
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: bytes)
        try pipe.fileHandleForWriting.close()
        #expect(OCRProcess.readRequest(from: pipe.fileHandleForReading.fileDescriptor) == nil)
    }
}
