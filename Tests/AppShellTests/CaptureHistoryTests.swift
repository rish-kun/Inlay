import CoreGraphics
import Foundation
import Testing
import TestSupport
import Annotations
import Imaging
import Synchronization
@testable import AppShell

private func tempDirectory() -> URL { FileManager.default.temporaryDirectory.appending(path: "snapline-history-\(UUID().uuidString)") }

private func tempHistory(limit: Int = 5, byteCap: Int = 50_000_000, entryCap: Int = 25_000_000, directory: URL = tempDirectory(),
                         freeSpace: @escaping @Sendable (URL) -> Int64? = { _ in 10_000_000_000 },
                         now: @escaping @Sendable () -> Date = Date.init) -> CaptureHistory {
    CaptureHistory(directory: directory, limit: limit, byteCap: byteCap, entryCap: entryCap, freeSpace: freeSpace, now: now)
}

/// Free space a test can change between writes.
private final class Gauge: Sendable {
    let bytes = Mutex<Int64>(10_000_000_000)
    var read: @Sendable (URL) -> Int64? { { [self] _ in bytes.withLock { $0 } } }
}

private func names(_ h: CaptureHistory) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: h.directory.path)) ?? []).sorted()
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

// MARK: - Atomic writes, limits, expiry, corruption

private func document(_ w: Int, _ h: Int, scale: CGFloat = 1, arrows: Int = 1) -> EditorDocument.Snapshot {
    var d = EditorDocument(imageSize: CGSize(width: w, height: h), scale: scale)
    for i in 0..<arrows {
        d.apply(.add(Annotation(id: UUID(), shape: .arrow(from: CGPoint(x: i, y: 1), to: CGPoint(x: 5, y: 5)), style: .default)))
    }
    return d.snapshot
}

@Test @MainActor func aFailedUpdateLeavesThePreviousEntryWhole() async {
    let free = Gauge()
    let h = tempHistory(freeSpace: free.read)
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let id = h.add(TestImages.solid(width: 20, height: 10, rgba: (0, 0, 255, 255)), scale: 1)
    h.save(id: id, document: document(20, 10), images: [:], base: nil, frame: CGRect(x: 10, y: 20, width: 500, height: 300))
    let first = await load(h, .newest)
    #expect(first?.document == document(20, 10).withIDs(of: first?.document) && first?.frame == CGRect(x: 10, y: 20, width: 500, height: 300))
    // A document for another image fails the check: nothing changes.
    h.save(id: id, document: document(99, 10), images: [:], base: nil)
    // Under a gigabyte free: nothing is written, nothing is lost.
    free.bytes.withLock { $0 = 500_000_000 }
    h.save(id: id, document: document(20, 10, arrows: 3), images: [:], base: TestImages.solid(width: 10, height: 20, rgba: (255, 0, 0, 255)))
    let after = await load(h, .newest)
    #expect(after?.document?.annotations.count == 1 && after?.image.width == 20 && PixelReader.color(after!.image, at: .zero)?.b == 255)
    // Nor is a new capture kept, and no half-built folder is left behind.
    _ = h.add(TestImages.solid(width: 8, height: 8, rgba: (1, 2, 3, 255)), scale: 1)
    #expect(await load(h, .newest)?.id == id)
    #expect(names(h) == [id])
}

@Test @MainActor func anInterruptedWriteIsIgnoredAndCleanedUp() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let id = h.add(TestImages.solid(width: 20, height: 10, rgba: (0, 0, 255, 255)), scale: 2)
    _ = await load(h, .newest)
    // What a crash mid-write leaves: a hidden folder with a truncated capture.
    let leftover = h.directory.appending(path: ".staging-crash")
    try? FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
    try? Data([0x89, 0x50, 0x4E, 0x47]).write(to: leftover.appending(path: "capture.png"))
    #expect(await load(h, .newest)?.id == id)
    h.prune()
    _ = await load(h, .newest)
    #expect(names(h) == [id])
}

@Test @MainActor func entriesOverTheCeilingAreNotKeptAndTheTotalCapMakesRoomFirst() async {
    // Noise PNGs of 96×96 are about 37 KB; two fit 80 KB, three don't.
    let h = tempHistory(byteCap: 80_000, entryCap: 60_000)
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let a = h.add(TestImages.noise(width: 96, height: 96, seed: 1), scale: 1)
    let b = h.add(TestImages.noise(width: 96, height: 96, seed: 2), scale: 1)
    _ = await load(h, .newest)
    #expect(names(h) == [a, b])
    let c = h.add(TestImages.noise(width: 96, height: 96, seed: 3), scale: 1)
    _ = await load(h, .newest)
    #expect(names(h) == [b, c])
    // Over the per-entry ceiling: not kept, and nothing else goes to make room for it.
    _ = h.add(TestImages.noise(width: 160, height: 160, seed: 4), scale: 1)
    #expect(await load(h, .newest)?.id == c)
    #expect(names(h) == [b, c])
}

@Test @MainActor func entriesExpireAfterSevenDays() async {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let h = tempHistory(directory: dir)
    let old = h.add(TestImages.solid(width: 8, height: 8, rgba: (1, 2, 3, 255)), scale: 1)
    _ = await load(h, .newest)
    // Six days on it's still there; eight days on it's gone, read or pruned at launch.
    #expect(await load(tempHistory(directory: dir, now: { Date() + 6 * 86_400 }), .newest)?.id == old)
    let later = tempHistory(directory: dir, now: { Date() + 8 * 86_400 })
    #expect(await load(later, .newest) == nil)
    #expect(names(later).isEmpty)
    let fresh = h.add(TestImages.solid(width: 8, height: 8, rgba: (1, 2, 3, 255)), scale: 1)
    _ = await load(h, .newest)
    later.prune()
    _ = await load(later, .neighbour(of: nil, older: false))
    #expect(!names(h).contains(fresh) && names(h).isEmpty)
}

@Test @MainActor func unreadableEntriesAreSkippedAndRemoved() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let ids = (0..<4).map { h.add(TestImages.solid(width: 10 + $0, height: 8, rgba: (0, 0, 0, 255)), scale: 1) }
    _ = await load(h, .newest)
    // The newest capture is truncated, the next one's meta is garbage.
    try? Data([0x89, 0x50]).write(to: h.directory.appending(path: ids[3]).appending(path: "capture.png"))
    try? Data("{".utf8).write(to: h.directory.appending(path: ids[2]).appending(path: "meta.json"))
    #expect(await load(h, .newest)?.id == ids[1])
    #expect(names(h) == [ids[0], ids[1]])
    // Stepping skips them too, in both directions.
    let more = h.add(TestImages.solid(width: 30, height: 8, rgba: (0, 0, 0, 255)), scale: 1)
    _ = await load(h, .newest)
    try? Data([0]).write(to: h.directory.appending(path: ids[1]).appending(path: "capture.png"))
    #expect(await load(h, .neighbour(of: more, older: true))?.id == ids[0])
    #expect(await load(h, .neighbour(of: ids[0], older: false))?.id == more)
    // A document that no longer decodes (an older version's, say) leaves the bare capture.
    try? Data("[]".utf8).write(to: h.directory.appending(path: more).appending(path: "document.json"))
    let bare = await load(h, .newest)
    #expect(bare?.id == more && bare?.document == nil)
}

@Test @MainActor func removeAndRemoveAllForgetCaptures() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let a = h.add(TestImages.solid(width: 8, height: 8, rgba: (1, 2, 3, 255)), scale: 1)
    let b = h.add(TestImages.solid(width: 9, height: 8, rgba: (1, 2, 3, 255)), scale: 1)
    h.remove(b)
    #expect(await load(h, .newest)?.id == a)
    h.removeAll()
    #expect(await load(h, .newest) == nil)
    #expect(!FileManager.default.fileExists(atPath: h.directory.path))
}

/// The encode for a large capture runs on the history's queue: `add` returns at once.
@Test @MainActor func addingALargeCaptureDoesNotBlockTheMainThread() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let image = TestImages.page(width: 3600, height: 2200)
    let start = ContinuousClock.now
    _ = h.add(image, scale: 2)
    #expect(ContinuousClock.now - start < .milliseconds(20))
    #expect(await load(h, .newest)?.image.width == 3600)
}

private extension EditorDocument.Snapshot {
    /// This document with the annotation ids of `other` (so two built alike compare equal).
    func withIDs(of other: Self?) -> Self {
        guard let other, other.annotations.count == annotations.count else { return self }
        var s = self
        for i in s.annotations.indices { s.annotations[i].id = other.annotations[i].id }
        return s
    }
}

@Test @MainActor func aCaptureSharedWithCopyIsEncodedOnceAndLinked() async throws {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let image = TestImages.solid(width: 40, height: 30, rgba: (0, 0, 255, 255))
    let renders = Mutex(0)
    let png = SharedPNG { renders.withLock { $0 += 1 }; return image }
    let id = h.add(image, scale: 1, png: png)
    #expect(h.drain(timeout: 5))
    // History made the PNG; Copy finds it made and gets the same file (one encode, one inode).
    let file = try #require(png.file())
    let kept = h.directory.appending(path: id).appending(path: "capture.png")
    func inode(_ u: URL) -> Int? { (try? FileManager.default.attributesOfItem(atPath: u.path))?[.systemFileNumber] as? Int }
    #expect(renders.withLock { $0 } == 1 && inode(file) != nil && inode(file) == inode(kept))
    #expect(await load(h, .newest)?.image.width == 40)
}

/// A Clear takes the captures written or queued before it, and its marker; ones after it stay.
@Test @MainActor func aClearTakesWhatCameBeforeItAndKeepsWhatComesAfter() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let release = h.hold()
    _ = h.add(TestImages.solid(width: 20, height: 8, rgba: (1, 2, 3, 255)), scale: 1)
    h.removeAll()
    let after = h.add(TestImages.solid(width: 21, height: 8, rgba: (1, 2, 3, 255)), scale: 1)
    release()
    #expect(h.drain(timeout: 5))
    #expect(names(h) == [after] && !FileManager.default.fileExists(atPath: h.clearMarker.path))
}

/// The app quits (or crashes) before the queue reaches a Clear: its marker is down at once, and the
/// next launch's store finishes deleting before it reads anything.
@Test @MainActor func aClearCutShortByQuitFinishesAtTheNextLaunch() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    _ = h.add(TestImages.solid(width: 20, height: 8, rgba: (1, 2, 3, 255)), scale: 1)
    #expect(h.drain(timeout: 5))
    let release = h.hold()
    h.removeAll()
    #expect(FileManager.default.fileExists(atPath: h.clearMarker.path) && names(h).count == 1)
    let relaunched = tempHistory(directory: h.directory)
    #expect(await load(relaunched, .newest) == nil)
    #expect(!FileManager.default.fileExists(atPath: h.directory.path) && !FileManager.default.fileExists(atPath: h.clearMarker.path))
    release()
    #expect(h.drain(timeout: 5))
}

// Review fix: the background photos kept captures use, for `BackgroundStore.references`.
@Test @MainActor func historyNamesThePhotosItsDocumentsUse() async {
    let h = tempHistory()
    defer { try? FileManager.default.removeItem(at: h.directory) }
    let id = h.add(TestImages.solid(width: 30, height: 20, rgba: (0, 0, 255, 255)), scale: 1)
    var snap = document(30, 20)
    var b = Backdrop.default
    b.fill = .photo(BackgroundPhoto(id: "abc123", width: 10, height: 10))
    snap.backdrop = b
    h.save(id: id, document: snap, images: [:], base: nil)
    _ = await load(h, .newest)   // waits for the queued writes
    #expect(h.photoIDs() == ["abc123"])
    h.save(id: id, document: document(30, 20), images: [:], base: nil)
    _ = await load(h, .newest)
    #expect(h.photoIDs().isEmpty)
}
