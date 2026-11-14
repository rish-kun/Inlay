import AppKit
import Imaging

/// Puts an image on the pasteboard: PNG encoded off the main thread, TIFF built from that
/// PNG only if a receiving app asks. The full-size CGImage isn't kept after encoding.
@MainActor
public final class PasteboardWriter {
    public static let shared = PasteboardWriter()
    private var providers: [ObjectIdentifier: TIFFProvider] = [:]

    public func write(_ image: CGImage, to pb: NSPasteboard = .general) async {
        let png = await Task.detached(priority: .userInitiated) {
            try? ImageEncoder.encode(image, as: .png, downscaleTo1x: false, scale: 1)
        }.value
        guard let png else { return }
        let provider = TIFFProvider(png: png) { [weak self] p in
            Task { @MainActor in self?.providers[ObjectIdentifier(p)] = nil }
        }
        providers[ObjectIdentifier(provider)] = provider
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setDataProvider(provider, forTypes: [.tiff])
        pb.clearContents()
        pb.writeObjects([item])
    }
}

/// Serves TIFF on request, built from the already-encoded PNG.
final class TIFFProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    let png: Data
    private let onFinished: (TIFFProvider) -> Void

    init(png: Data, onFinished: @escaping (TIFFProvider) -> Void) {
        self.png = png
        self.onFinished = onFinished
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff, let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation else { return }
        item.setData(tiff, forType: .tiff)
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        onFinished(self)
    }
}
