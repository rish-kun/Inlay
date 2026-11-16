import CoreGraphics
import Foundation
import Testing
import TestSupport
import Annotations
import Imaging
@testable import AppShell

private func tempHistory(limit: Int = 5, byteCap: Int = 50_000_000) -> CaptureHistory {
    CaptureHistory(directory: FileManager.default.temporaryDirectory.appending(path: "snapline-history-\(UUID().uuidString)"),
                   limit: limit, byteCap: byteCap)
}

@MainActor private func load(_ h: CaptureHistory, _ t: CaptureHistory.Target) async -> CaptureHistory.Entry? {
    await withCheckedContinuation { c in h.load(t) { c.resume(returning: $0) } }
}

@Test @MainActor func keepsTheNewestFiveAndStepsThroughThem() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let ids = (0..<6).map { h.add(TestImages.solid(width: 10 + $0, height: 8, rgba: (UInt8($0 * 40), 0, 0, 255)), scale: 2) }
    let newest = await load(h, .newest)
    #expect(newest?.id == ids[5] && newest?.image.width == 15 && newest?.scale == 2 && newest?.document == nil)
    #expect(PixelReader.color(newest!.image, at: .zero)?.r == 200)
    // The oldest went; stepping back from the newest walks the rest in order, then stops.
    #expect(try! FileManager.default.contentsOfDirectory(atPath: h.directory.path).count == 5)
    var id: String? = ids[5]
    var seen: [String] = []
    while let next = await load(h, .neighbour(of: id, older: true)) { seen.append(next.id); id = next.id }
    #expect(seen == [ids[4], ids[3], ids[2], ids[1]])
    #expect(await load(h, .neighbour(of: ids[2], older: false))?.id == ids[3])
    #expect(await load(h, .neighbour(of: ids[5], older: false)) == nil)
    // An editor that shows no capture steps back to the newest.
    #expect(await load(h, .neighbour(of: nil, older: true))?.id == ids[5])
}

@Test @MainActor func keepsTheDocumentAndPastedImagesWithTheCapture() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let id = h.add(TestImages.solid(width: 40, height: 30, rgba: (0, 0, 255, 255)), scale: 1)
    var d = EditorDocument(imageSize: CGSize(width: 30, height: 40))
    let asset = UUID()
    d.apply(.add(Annotation(id: UUID(), shape: .image(asset: asset, rect: CGRect(x: 1, y: 1, width: 4, height: 4)), style: .default)))
    // A turned capture: the new pixels replace the old.
    h.save(id: id, document: d.snapshot, images: [asset: TestImages.solid(width: 4, height: 4, rgba: (0, 255, 0, 255))],
           base: TestImages.solid(width: 30, height: 40, rgba: (255, 0, 0, 255)))
    let e = await load(h, .newest)
    #expect(e?.document == d.snapshot && e?.image.width == 30 && PixelReader.color(e!.image, at: .zero)?.r == 255)
    #expect(e?.images[asset]?.width == 4)
    // Saving again without the image drops its file.
    h.save(id: id, document: EditorDocument(imageSize: CGSize(width: 30, height: 40)).snapshot, images: [:], base: nil)
    #expect(await load(h, .newest)?.images.isEmpty == true)
}

@Test @MainActor func theByteCapDropsTheOldestButNeverTheNewest() async {
    let h = tempHistory(byteCap: 1)
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let old = h.add(TestImages.noise(width: 64, height: 64), scale: 1)
    let new = h.add(TestImages.noise(width: 64, height: 64, seed: 3), scale: 1)
    #expect(await load(h, .newest)?.id == new)
    #expect(await load(h, .neighbour(of: new, older: true)) == nil)
    // An editor closing on a capture that's gone writes nothing back.
    h.save(id: old, document: EditorDocument(imageSize: CGSize(width: 64, height: 64)).snapshot, images: [:], base: nil)
    _ = await load(h, .newest)
    #expect(!FileManager.default.fileExists(atPath: h.directory.appending(path: old).path))
}
