import AppKit
import Testing
import TestSupport
@testable import Editor
import SnaplineUI

/// The title bar's drag region (moved by the window server) leaves out only what views report
/// through this private hook; the drag handle and the bar's other controls must report their
/// bounds, or a drag on them moves the window. Labels that move the window still report nothing.
@Test @MainActor func titleBarControlsAreLeftOutOfTheWindowDragRegion() {
    typealias Rect = @convention(c) (AnyObject, Selector) -> NSRect
    let sel = NSSelectorFromString("_opaqueRectForWindowMoveWhenInTitlebar")
    func opaqueRect(_ v: NSView) -> NSRect? {
        guard v.responds(to: sel), let imp = v.method(for: sel) else { return nil }
        return unsafeBitCast(imp, to: Rect.self)(v, sel)
    }
    let handle = DragHandleView()
    handle.frame = NSRect(origin: .zero, size: DragHandleView.size)
    #expect(opaqueRect(handle) == handle.bounds && !handle.mouseDownCanMoveWindow)
    final class Draggable: SLControl { override var mouseDownCanMoveWindow: Bool { true } }
    #expect(opaqueRect(Draggable(frame: NSRect(x: 0, y: 0, width: 20, height: 20))) == .zero)
}

/// What a drop gets: a file promise named from the template (Finder, Mail), and, for apps that
/// don't take promises, the URL of `<name>.png` (and the file names AppKit adds for it), both the
/// same image.
@Test @MainActor func dragOutOffersAPromiseAndAFile() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-dragout-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let image = TestImages.solid(width: 64, height: 40, rgba: (200, 30, 30, 255))
    let source = DragOutSource(image: image, fileName: "SCR-2026/12/09", directory: dir)
    let provider = DragOutProvider(fileType: "public.png", delegate: source)

    let pb = NSPasteboard(name: NSPasteboard.Name("dev.snapline.tests.\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    let types = provider.writableTypes(for: pb)
    #expect(types.contains(.fileURL) && types.contains(NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")))
    #expect(source.filePromiseProvider(provider, fileNameForType: "public.png") == "SCR-2026-12-09.png")

    // Written as a drag writes it, then read as a drop would: the URL, and the file it names once
    // the encode (begun with the drag) is done.
    pb.clearContents()
    #expect(pb.writeObjects([provider]))
    let url = try #require(pb.string(forType: .fileURL).flatMap(URL.init(string:)))
    #expect(url.lastPathComponent == "SCR-2026-12-09.png" && url.path.hasPrefix(dir.path))
    #expect(source.file.file() == url)
    let file = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)))
    #expect(file.pixelsWide == 64 && file.pixelsHigh == 40)
    #expect(pb.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] == [url.path])

    // The promise, kept where the receiver asks (Finder's folder).
    let target = dir.appending(path: "dropped.png")
    let error: Error? = await withCheckedContinuation { done in
        source.filePromiseProvider(provider, writePromiseTo: target) { done.resume(returning: $0) }
    }
    #expect(error == nil)
    #expect(NSBitmapImageRep(data: try Data(contentsOf: target))?.pixelsHigh == 40)

    // The drag image: a thumbnail with the image's shape, centred on the pointer.
    let frame = DragOutSession.previewFrame(for: CGSize(width: 2115, height: 1579), at: NSPoint(x: 100, y: 50))
    #expect(frame.width == DragOutSession.previewSide && abs(frame.height - 96) <= 1 && frame.midX == 100 && abs(frame.midY - 50) <= 0.5)
}
