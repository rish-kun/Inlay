import AppKit
import Imaging

/// Puts an image on the pasteboard at once, as PNG and TIFF promised to whoever pastes: another
/// app can paste the moment Copy is chosen. The PNG is encoded right away in the background
/// (once, into a temporary file, see `SharedPNG`), so a paste rarely waits; one that comes first
/// waits for it. TIFF is built from that PNG only if a receiving app asks. Neither the image nor
/// the encoded bytes stay in memory once encoded: the PNG is mapped from its file when asked for.
@MainActor
public final class PasteboardWriter {
    public static let shared = PasteboardWriter()
    private var providers: [ObjectIdentifier: (provider: PromiseProvider, pasteboard: NSPasteboard, change: Int)] = [:]

    /// Puts `png` on `pb` with `extra` types (each made when first asked for, like the image), and
    /// starts encoding. Returns the encode, true once it's done, or nil when the pasteboard refused
    /// the item.
    @discardableResult
    public func write(_ png: SharedPNG, to pb: NSPasteboard = .general,
                      extra: [NSPasteboard.PasteboardType: @Sendable () -> Data?] = [:]) -> Task<Bool, Never>? {
        let provider = PromiseProvider(png: png, extra: extra) { [weak self] p in
            Task { @MainActor in self?.providers[ObjectIdentifier(p)] = nil }
        }
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.png, .tiff] + extra.keys)
        pb.clearContents()
        guard pb.writeObjects([item]) else { return nil }
        providers[ObjectIdentifier(provider)] = (provider, pb, pb.changeCount)
        return Task.detached(priority: .userInitiated) { png.file() != nil }
    }

    /// At quit: hands the pasteboard the PNG of every copy still on it, so it pastes after Snapline
    /// has gone. (TIFF stays a promise: apps that paste images take PNG.)
    public func fulfillForQuit() {
        for (_, entry) in providers where entry.pasteboard.changeCount == entry.change {
            _ = entry.pasteboard.data(forType: .png)
        }
    }
}

/// Serves the promised types on request: PNG mapped from the shared encode, TIFF built from it,
/// and any extra types.
final class PromiseProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    let png: SharedPNG
    private let extra: [NSPasteboard.PasteboardType: @Sendable () -> Data?]
    private let onFinished: (PromiseProvider) -> Void

    init(png: SharedPNG, extra: [NSPasteboard.PasteboardType: @Sendable () -> Data?], onFinished: @escaping (PromiseProvider) -> Void) {
        self.png = png
        self.extra = extra
        self.onFinished = onFinished
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        let data: Data? = switch type {
        case .png: png.data()
        case .tiff: png.data().flatMap { NSBitmapImageRep(data: $0)?.tiffRepresentation }
        default: extra[type]?()
        }
        if let data { item.setData(data, forType: type) }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        onFinished(self)
    }
}
