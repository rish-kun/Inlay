import Foundation
import ImageIO
import Testing
import TestSupport
@testable import Imaging

@Test func autoPicksPNGForFlatUIAndHEICForPhoto() {
    #expect(ImageEncoder.resolvedFormat(.auto, for: TestImages.flatUI(width: 400, height: 300)) == .png)
    #expect(ImageEncoder.resolvedFormat(.auto, for: TestImages.noise(width: 400, height: 300)) == .heic)
    #expect(ImageEncoder.resolvedFormat(.jpeg, for: TestImages.flatUI(width: 10, height: 10)) == .jpeg)
}

@Test func saveToMissingFolderThrows() async {
    let s = SaveService(folder: URL(fileURLWithPath: "/nonexistent-\(UUID())"), template: "x", format: .png, downscaleTo1x: false)
    await #expect(throws: SaveError.self) { try await s.save(TestImages.flatUI(width: 10, height: 10), scale: 2, date: .now) }
}

@Test func saveAddsSuffixOnCollision() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let s = SaveService(folder: dir, template: "shot", format: .png, downscaleTo1x: false)
    let u1 = try await s.save(TestImages.flatUI(width: 10, height: 10), scale: 1, date: .now)
    let u2 = try await s.save(TestImages.flatUI(width: 10, height: 10), scale: 1, date: .now)
    #expect(u1.lastPathComponent == "shot.png" && u2.lastPathComponent == "shot-2.png")
}

@Test func downscaleHalvesRetina() throws {
    let data = try ImageEncoder.encode(TestImages.flatUI(width: 400, height: 200), as: .png, downscaleTo1x: true, scale: 2)
    let src = CGImageSourceCreateWithData(data as CFData, nil)!
    #expect(CGImageSourceCreateImageAtIndex(src, 0, nil)!.width == 200)
}

@Test func encodesEachConcreteFormat() throws {
    for f in [SaveFormat.png, .jpeg, .heic] {
        let data = try ImageEncoder.encode(TestImages.flatUI(width: 64, height: 64), as: f, downscaleTo1x: false, scale: 1)
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        #expect(CGImageSourceGetType(src) as String? == f.utType.identifier)
    }
}

@Test func writeEncodesStraightIntoTheFileAndReplacesAtomically() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "x.jpg")
    try Data("old".utf8).write(to: url)
    #expect(try ImageEncoder.write(TestImages.flatUI(width: 64, height: 32), as: .jpeg, downscaleTo1x: true, scale: 2, to: url) == .jpeg)
    let src = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    #expect(CGImageSourceGetType(src) as String? == "public.jpeg" && CGImageSourceCreateImageAtIndex(src, 0, nil)?.width == 32)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["x.jpg"])
}

@Test func aSharedPNGIsEncodedOnceForEveryoneAndGoesWithItsLastUser() async throws {
    final class Count: @unchecked Sendable {
        let lock = NSLock()
        var n = 0
        func bump() { lock.withLock { n += 1 } }
    }
    let renders = Count()
    // Many asking at once: one encode, one file, every caller gets it.
    func encodeShared() async throws -> URL {
        let shared = SharedPNG { renders.bump(); return TestImages.flatUI(width: 300, height: 200) }
        let urls = await withTaskGroup(of: URL?.self) { group in
            for _ in 0..<8 { group.addTask { shared.file() } }
            return await group.reduce(into: [URL?]()) { $0.append($1) }
        }
        let file = try #require(urls.compactMap { $0 }.first)
        #expect(renders.n == 1 && Set(urls) == [file] && shared.isFinished)
        #expect(CGImageSourceCreateWithData(try #require(shared.pngData(waitingAtMost: 5)) as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.width == 300)
        return file
    }
    // Gone once nobody holds it.
    let file = try await encodeShared()
    #expect(!FileManager.default.fileExists(atPath: file.path))
    // An image that can't be made: nil, and asked again, still nil without trying again.
    let failing = SharedPNG { renders.bump(); return nil }
    #expect(failing.file() == nil && failing.file() == nil && renders.n == 2)
}

@Test func jpegFillsTransparencyWithWhiteAndPNGKeepsIt() throws {
    // An extended canvas: transparent past the image.
    let clear = TestImages.solid(width: 40, height: 20, rgba: (0, 0, 0, 0))
    for (format, downscale) in [(SaveFormat.jpeg, false), (.jpeg, true), (.png, false)] {
        let data = try ImageEncoder.encode(clear, as: format, downscaleTo1x: downscale, scale: 2)
        let img = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
        #expect(img.width == (downscale ? 20 : 40))
        let p = PixelReader.color(img, at: CGPoint(x: 5, y: 5))
        if format == .png {
            #expect(p?.a == 0)
        } else {
            #expect((p?.r ?? 0) > 250 && (p?.g ?? 0) > 250 && (p?.b ?? 0) > 250 && p?.a == 255)
        }
    }
}

@Test func anExclusiveCommitNeverReplacesAFileThatAppearedMeanwhile() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let url = dir.appending(path: "out.png")
    let temp = ImageEncoder.temporaryURL(beside: url)
    try Data("new".utf8).write(to: temp)
    try Data("theirs".utf8).write(to: url)   // made after the existence check, before the rename
    #expect {
        try ImageEncoder.commit(temp, to: url, replace: false)
    } throws: { ($0 as? CocoaError)?.code == .fileWriteFileExists }
    #expect(try Data(contentsOf: url) == Data("theirs".utf8))
    // With --force it's replaced; placeAtomically cleans up its hidden file either way.
    try ImageEncoder.commit(temp, to: url, replace: true)
    #expect(try Data(contentsOf: url) == Data("new".utf8))
    #expect(throws: CocoaError.self) { try ImageEncoder.placeAtomically(at: url, replace: false) { try Data("x".utf8).write(to: $0) } }
    #expect(try fm.contentsOfDirectory(atPath: dir.path) == ["out.png"])
}
