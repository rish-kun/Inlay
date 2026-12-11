import Foundation
import Publish

/// The brand kit store images use (`store-image --brand`, the Store Images window's Brand): kept
/// with the other settings; the logo itself is a copy in Inlay's own folder, so moving or
/// deleting the original never breaks it.
extension Settings {
    public var brandKit: BrandKit {
        get {
            guard let data = store.data(forKey: "brandKit"), let kit = try? JSONDecoder().decode(BrandKit.self, from: data) else { return BrandKit() }
            return kit
        }
        set { store(try? JSONEncoder().encode(newValue), forKey: "brandKit") }
    }

    /// The last Store Images look (size, words' style, device, background), so the window opens as it was left.
    public var storeTemplate: StoreTemplate? {
        get { store.data(forKey: "storeTemplate").flatMap { try? JSONDecoder().decode(StoreTemplate.self, from: $0) } }
        set { store(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "storeTemplate") }
    }

    /// Where brand logos are kept: Application Support for the app's own settings, a temporary
    /// folder for any other store (tests), so tests never touch the user's files.
    var brandFolder: URL {
        if store == UserDefaults.standard {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            return support.appending(path: Bundle.main.bundleIdentifier ?? "dev.snapline.Snapline").appending(path: "Brand")
        }
        return FileManager.default.temporaryDirectory.appending(path: "inlay-brand-\(ObjectIdentifier(store).hashValue)")
    }

    /// Copies the logo at `url` into the brand folder (replacing the last one) and returns its path.
    func keepBrandLogo(_ url: URL) throws -> String {
        let dir = brandFolder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
        let target = dir.appending(path: "logo-\(UUID().uuidString.prefix(8)).\(ext)")
        try FileManager.default.copyItem(at: url, to: target)
        // The old copy goes once the new one is in place.
        if let old = brandKit.logoPath, old.hasPrefix(dir.path), old != target.path { try? FileManager.default.removeItem(atPath: old) }
        return target.path
    }
}
