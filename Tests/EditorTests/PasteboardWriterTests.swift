import AppKit
import Synchronization
import Testing
import TestSupport
import Imaging
@testable import Editor

@MainActor private func pasteboard() -> NSPasteboard { NSPasteboard(name: .init("snapline-test-\(UUID())")) }

/// At quit every promised type is handed over: after it, the PNG and the extra type paste though
/// the file behind them is gone and the writer holds nothing; TIFF, never promised, is converted
/// from the PNG by AppKit for whoever asks.
@Test @MainActor func quitHandsOverEveryPromisedType() async throws {
    let writer = PasteboardWriter()
    let pb = pasteboard()
    defer { pb.releaseGlobally() }
    let png = SharedPNG(TestImages.flatUI(width: 140, height: 90))
    let extraType = NSPasteboard.PasteboardType("dev.snapline.test-extra")
    let asked = Mutex(0)
    let written = try #require(writer.write(png, to: pb, extra: [extraType: { asked.withLock { $0 += 1 }; return Data("clip".utf8) }]))
    #expect(await written.value)
    let file = try #require(png.file())
    #expect(writer.providers.first?.value.provider.types.sorted { $0.rawValue < $1.rawValue } == [extraType, .png])
    writer.fulfillForQuit()
    #expect(writer.providers.isEmpty && !FileManager.default.fileExists(atPath: file.path) && png.file() == nil)
    #expect(NSBitmapImageRep(data: try #require(pb.data(forType: .png)))?.pixelsWide == 140)
    #expect(NSBitmapImageRep(data: try #require(pb.data(forType: .tiff)))?.pixelsWide == 140)
    #expect(pb.data(forType: extraType) == Data("clip".utf8) && asked.withLock { $0 } == 1)
}

/// Once another copy takes the pasteboard, the writer lets go of the old one, and its file goes.
@Test @MainActor func aCopyReplacedOnThePasteboardTakesItsFileWithIt() async throws {
    let writer = PasteboardWriter()
    let pb = pasteboard()
    defer { pb.releaseGlobally() }
    var file: URL?
    do {
        let png = SharedPNG(TestImages.flatUI(width: 40, height: 30))
        #expect(await writer.write(png, to: pb)?.value == true)
        file = png.file()
    }
    let old = try #require(file)
    pb.clearContents()
    pb.setString("other", forType: .string)
    for _ in 0..<100 where !writer.providers.isEmpty || FileManager.default.fileExists(atPath: old.path) {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(writer.providers.isEmpty && !FileManager.default.fileExists(atPath: old.path))
}

/// A paste right after Copy, on the main thread, waits for the encode without running it there.
@Test @MainActor func aPasteRightAfterCopyDoesNotEncodeOnTheMainThread() async throws {
    let writer = PasteboardWriter()
    let pb = pasteboard()
    defer { pb.releaseGlobally() }
    let onMain = Mutex<Bool?>(nil)
    let png = SharedPNG { onMain.withLock { $0 = Thread.isMainThread }; return TestImages.page(width: 1600, height: 1000) }
    writer.write(png, to: pb)
    #expect(NSBitmapImageRep(data: try #require(pb.data(forType: .png)))?.pixelsWide == 1600)
    #expect(onMain.withLock { $0 } == false)
    writer.fulfillForQuit()
}

/// An extra type (a copied annotation, say) is made once, off the main thread, alongside the PNG:
/// a paste inside Snapline and the hand-over at quit read the bytes made then, never make them again.
@Test @MainActor func extraTypesArePreparedOnceOffTheMainThread() async throws {
    let writer = PasteboardWriter()
    let pb = pasteboard()
    defer { pb.releaseGlobally() }
    let extraType = NSPasteboard.PasteboardType("dev.snapline.test-extra")
    let made = Mutex<[Bool]>([])
    let png = SharedPNG(TestImages.flatUI(width: 60, height: 40))
    let written = try #require(writer.write(png, to: pb, extra: [extraType: { made.withLock { $0.append(Thread.isMainThread) }; return Data("clip".utf8) }]))
    #expect(await written.value)
    #expect(made.withLock { $0 } == [false] && writer.providers.first?.value.provider.isPrepared == true)
    #expect(pb.data(forType: extraType) == Data("clip".utf8))
    writer.fulfillForQuit()
    #expect(made.withLock { $0 } == [false])
}

/// A paste that comes before the extra type is ready waits for it without making it on the main thread.
@Test @MainActor func aPasteBeforeTheExtraIsReadyDoesNotMakeItOnTheMainThread() throws {
    let writer = PasteboardWriter()
    let pb = pasteboard()
    defer { pb.releaseGlobally() }
    let extraType = NSPasteboard.PasteboardType("dev.snapline.test-extra")
    let made = Mutex<[Bool]>([])
    let png = SharedPNG(TestImages.flatUI(width: 60, height: 40))
    writer.write(png, to: pb, extra: [extraType: { made.withLock { $0.append(Thread.isMainThread) }; Thread.sleep(forTimeInterval: 0.05); return Data("clip".utf8) }])
    #expect(pb.data(forType: extraType) == Data("clip".utf8))
    #expect(made.withLock { $0 } == [false])
    writer.fulfillForQuit()
}
