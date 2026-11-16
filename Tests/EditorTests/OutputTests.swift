import AppKit
import Testing
import TestSupport
import Imaging
@testable import Editor

@Test @MainActor func pasteboardHasPNGAndLazyTIFF() async throws {
    let pb = NSPasteboard(name: .init("snapline-test-\(UUID())"))
    #expect(await Output.copy(TestImages.solid(width: 8, height: 8, rgba: (1, 2, 3, 255)), pasteboard: pb))
    #expect(pb.types?.contains(.png) == true && pb.types?.contains(.tiff) == true)
    let data = try #require(pb.data(forType: .png))
    #expect(NSBitmapImageRep(data: data)?.pixelsWide == 8)
    #expect(NSBitmapImageRep(data: try #require(pb.data(forType: .tiff)))?.pixelsWide == 8)
    pb.releaseGlobally()
}

@Test @MainActor func saveWritesFileAndSaysSaved() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var messages: [String] = []
    let pb = NSPasteboard(name: .init("snapline-test-\(UUID())"))
    let url = await Output.save(TestImages.flatUI(width: 20, height: 20), scale: 1,
                                config: OutputConfig(folder: dir, template: "shot", format: .png, downscaleTo1x: false),
                                pasteboard: pb, notify: { messages.append($0) })
    #expect(url?.lastPathComponent == "shot.png" && FileManager.default.fileExists(atPath: url!.path))
    #expect(messages == ["Saved"])
    pb.releaseGlobally()
}

@Test @MainActor func saveToMissingFolderCopiesInstead() async {
    var messages: [String] = []
    let pb = NSPasteboard(name: .init("snapline-test-\(UUID())"))
    let url = await Output.save(TestImages.flatUI(width: 20, height: 20), scale: 1,
                                config: OutputConfig(folder: URL(fileURLWithPath: "/nonexistent-\(UUID())"), template: "x", format: .png, downscaleTo1x: false),
                                pasteboard: pb, notify: { messages.append($0) })
    #expect(url == nil)
    #expect(messages == ["Save folder unavailable — image copied instead"])
    #expect(pb.data(forType: .png) != nil)
    pb.releaseGlobally()
}

@Test @MainActor func aLargeCopyPastesAtOnceAndSaveReusesItsEncode() async throws {
    let pb = NSPasteboard(name: .init("snapline-test-\(UUID())"))
    defer { pb.releaseGlobally() }
    final class Count: @unchecked Sendable { var n = 0 }
    let renders = Count()
    let image = TestImages.noise(width: 3600, height: 2200)
    let png = SharedPNG { renders.n += 1; return image }
    // On the pasteboard before it's encoded; a paste right away waits for the encode and gets it whole.
    let written = try #require(PasteboardWriter.shared.write(png, to: pb))
    #expect(pb.types?.contains(.png) == true && pb.types?.contains(.tiff) == true)
    let pasted = try #require(pb.data(forType: .png))
    #expect(NSBitmapImageRep(data: pasted)?.pixelsWide == 3600)
    #expect(await written.value)
    // Save as PNG copies that encode instead of making another.
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = await Output.save(image, scale: 1, config: OutputConfig(folder: dir, template: "shot", format: .png, downscaleTo1x: false),
                                png: png, pasteboard: pb, notify: { _ in })
    #expect(renders.n == 1 && url.flatMap { try? Data(contentsOf: $0) } == pasted)
    // Nothing but the file is left in the folder (no half-written temporaries).
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["shot.png"])
}
