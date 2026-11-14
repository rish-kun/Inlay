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
