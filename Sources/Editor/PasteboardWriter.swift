import AppKit
import Imaging

/// Puts an image on the pasteboard at once, its PNG promised to whoever pastes: another app can
/// paste the moment Copy is chosen. The PNG is encoded right away in the background (once, into a
/// file, see `SharedPNG`), so a paste rarely waits; one that comes first waits for it, on the main
/// thread but never encoding there. TIFF isn't promised: AppKit offers it for any PNG and converts
/// it in the app that asks for it (after Snapline has quit too), so it costs Snapline nothing.
/// Neither the image nor the encoded bytes stay in memory once encoded: the PNG is mapped from its
/// file when asked for.
@MainActor
public final class PasteboardWriter {
    public static let shared = PasteboardWriter()
    /// Copies still promised on a pasteboard (until it's done with them, or quit hands them over).
    private(set) var providers: [ObjectIdentifier: (provider: PromiseProvider, pasteboard: NSPasteboard, change: Int)] = [:]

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
        item.setDataProvider(provider, forTypes: provider.types)
        pb.clearContents()
        guard pb.writeObjects([item]) else { return nil }
        providers[ObjectIdentifier(provider)] = (provider, pb, pb.changeCount)
        return Task.detached(priority: .userInitiated) { png.file() != nil }
    }

    /// At quit: hands the pasteboard every type still promised on it (the PNG and any extra, such
    /// as a copied annotation), so a paste works after Snapline has gone, then deletes the files
    /// behind them.
    public func fulfillForQuit() {
        for (_, entry) in providers {
            if entry.pasteboard.changeCount == entry.change {
                for type in entry.provider.types { _ = entry.pasteboard.data(forType: type) }
            }
            entry.provider.png.discard()
        }
        providers = [:]
    }
}

/// Serves the promised types on request: PNG mapped from the shared encode, and any extra types.
final class PromiseProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    let png: SharedPNG
    private let extra: [NSPasteboard.PasteboardType: @Sendable () -> Data?]
    private let onFinished: (PromiseProvider) -> Void
    var types: [NSPasteboard.PasteboardType] { [.png] + extra.keys }
    /// How long a paste waits for the encode before it gets nothing: far longer than one takes, so
    /// only a stuck one fails.
    static let pasteWait: TimeInterval = 5

    init(png: SharedPNG, extra: [NSPasteboard.PasteboardType: @Sendable () -> Data?], onFinished: @escaping (PromiseProvider) -> Void) {
        self.png = png
        self.extra = extra
        self.onFinished = onFinished
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        let data = type == .png ? png.pngData(waitingAtMost: Self.pasteWait) : extra[type]?()
        if let data { item.setData(data, forType: type) }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        onFinished(self)
    }
}
