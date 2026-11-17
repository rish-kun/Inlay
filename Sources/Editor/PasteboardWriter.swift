import AppKit
import Imaging
import os

/// Puts an image on the pasteboard at once, its PNG promised to whoever pastes: another app can
/// paste the moment Copy is chosen. The PNG is encoded right away in the background (once, into a
/// file, see `SharedPNG`), so a paste rarely waits; one that comes first waits for it, on the main
/// thread but never encoding there. TIFF isn't promised: AppKit offers it for any PNG and converts
/// it in the app that asks for it (after Snapline has quit too), so it costs Snapline nothing.
/// Neither the image nor the encoded bytes stay in memory once encoded: the PNG is mapped from its
/// file when asked for. Extra types (a copied annotation) are made once, off the main thread too,
/// before the PNG, and kept until the pasteboard lets go of them.
@MainActor
public final class PasteboardWriter {
    public static let shared = PasteboardWriter()
    /// Copies still promised on a pasteboard (until it's done with them, or quit hands them over).
    private(set) var providers: [ObjectIdentifier: (provider: PromiseProvider, pasteboard: NSPasteboard, change: Int)] = [:]

    /// Puts `png` on `pb` with `extra` types, and starts making them all off the main thread (the
    /// extras first: they're small, and Snapline's own paste asks for them). Returns that work, true
    /// once the PNG is encoded, or nil when the pasteboard refused the item.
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
        return Task.detached(priority: .userInitiated) { [extras = provider.extras] in
            for data in extras.values { _ = data.value() }
            return png.file() != nil
        }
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

/// Serves the promised types on request: PNG mapped from the shared encode, and the extra types'
/// prepared bytes.
final class PromiseProvider: NSObject, NSPasteboardItemDataProvider, @unchecked Sendable {
    let png: SharedPNG
    let extras: [NSPasteboard.PasteboardType: PreparedData]
    private let onFinished: (PromiseProvider) -> Void
    var types: [NSPasteboard.PasteboardType] { [.png] + extras.keys }
    /// Whether every extra type's bytes are made (for tests).
    var isPrepared: Bool { extras.values.allSatisfy(\.isFinished) }
    /// How long a paste waits for the encode before it gets nothing: far longer than one takes, so
    /// only a stuck one fails.
    static let pasteWait: TimeInterval = 5

    init(png: SharedPNG, extra: [NSPasteboard.PasteboardType: @Sendable () -> Data?], onFinished: @escaping (PromiseProvider) -> Void) {
        self.png = png
        extras = extra.mapValues(PreparedData.init)
        self.onFinished = onFinished
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        let data = type == .png ? png.pngData(waitingAtMost: Self.pasteWait) : extras[type]?.value(waitingAtMost: Self.pasteWait)
        if let data { item.setData(data, forType: type) }
    }

    func pasteboardFinishedWithDataProvider(_ pasteboard: NSPasteboard) {
        onFinished(self)
    }
}

/// Bytes made once, by whoever asks first (off the main thread: see `PasteboardWriter.write`), then
/// kept: later asks read them.
final class PreparedData: Sendable {
    private enum State { case pending(@Sendable () -> Data?), done(Data?) }
    private let state: OSAllocatedUnfairLock<State>

    init(_ make: @escaping @Sendable () -> Data?) { state = OSAllocatedUnfairLock(initialState: .pending(make)) }

    /// The bytes, made on the first call; a caller that comes while they're being made waits.
    func value() -> Data? {
        state.withLockUnchecked { s in
            switch s {
            case .done(let data): return data
            case .pending(let make):
                let data = make()
                s = .done(data)
                return data
            }
        }
    }

    var isFinished: Bool { state.withLockIfAvailableUnchecked { if case .done = $0 { true } else { false } } ?? false }

    /// For a paste (on the main thread): the bytes, never made on this thread. Waits at most
    /// `timeout` for them to be made on a user-interactive one (nil after that).
    func value(waitingAtMost timeout: TimeInterval) -> Data? {
        if isFinished { return value() }
        let result = OSAllocatedUnfairLock<Data?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            let data = value()
            result.withLock { $0 = data }
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        return result.withLock { $0 }
    }
}
