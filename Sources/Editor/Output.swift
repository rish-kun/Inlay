import AppKit
import Imaging

/// Where and how to save; the app shell builds it from Settings.
public struct OutputConfig: Sendable {
    public var folder: URL
    public var template: String
    public var format: SaveFormat
    public var downscaleTo1x: Bool

    public init(folder: URL, template: String, format: SaveFormat, downscaleTo1x: Bool) {
        self.folder = folder
        self.template = template
        self.format = format
        self.downscaleTo1x = downscaleTo1x
    }
}

/// Copy and save with user feedback, shared by the editor, thumbnail and capture flows.
@MainActor
public enum Output {
    /// Copies `png`'s image (pasteable at once); true once it's encoded.
    @discardableResult
    public static func copy(_ png: SharedPNG, pasteboard: NSPasteboard = .general) async -> Bool {
        await PasteboardWriter.shared.write(png, to: pasteboard)?.value ?? false
    }

    @discardableResult
    public static func copy(_ image: CGImage, pasteboard: NSPasteboard = .general) async -> Bool {
        await copy(SharedPNG(image), pasteboard: pasteboard)
    }

    /// Saves and confirms with a toast. If the folder is unavailable (e.g. a cloud folder is
    /// offline) the image is copied instead so it's never lost. Returns the file URL. `png`: the
    /// image's PNG if it's already being made (for Copy or Restore Previous), reused.
    @discardableResult
    public static func save(_ image: CGImage, scale: CGFloat, config: OutputConfig, png: SharedPNG? = nil, pasteboard: NSPasteboard = .general,
                            notify: (String) -> Void = { Toast.show($0) }) async -> URL? {
        let service = SaveService(folder: config.folder, template: config.template, format: config.format, downscaleTo1x: config.downscaleTo1x)
        do {
            let url = try await service.save(image, scale: scale, date: .now, png: png)
            notify("Saved")
            return url
        } catch SaveError.folderUnavailable {
            await copy(png ?? SharedPNG(image), pasteboard: pasteboard)
            notify("Save folder unavailable — image copied instead")
            return nil
        } catch {
            notify("Couldn't save the image")
            return nil
        }
    }
}
