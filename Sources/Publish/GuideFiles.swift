import Annotations
import CoreGraphics
import Foundation
import ImageIO
import Imaging
import UniformTypeIdentifiers

/// Draws a backdrop's background into a y-down context: plain fills straight from their colours,
/// scenes, photos and finishes from the prepared picture, scaled to cover. Shared by guide
/// exports and store images (the editor and `layout` have their own paths to the same pixels).
public enum PublishBackground {
    public static func draw(_ b: Backdrop, in ctx: CGContext, size: CGSize) {
        let rect = CGRect(origin: .zero, size: size)
        if b.needsPicture {
            let picture = BackgroundPicture.render(b, canvas: size, quality: .full) {
                if case .photo(let p) = b.fill { return BackgroundStore.standard.load(p) }
                return nil
            }
            if let picture {
                ctx.interpolationQuality = .high
                PublishColor.drawUpright(picture, in: BackdropRenderer.aspectFill(CGSize(width: picture.width, height: picture.height), in: rect), ctx: ctx)
                return
            }
        }
        BackdropRenderer.drawFill(b, layout: BackdropLayout(canvas: size, content: rect), scale: 1, wallpaper: nil, in: ctx)
    }
}

/// A guide written out: the three formats, read from the center and drawn off the main thread.
public enum GuideFiles {
    public enum Format: String, Sendable, CaseIterable {
        case image, markdown, pdf
        public var title: String {
            switch self {
            case .image: "Image"
            case .markdown: "Markdown"
            case .pdf: "PDF"
            }
        }
    }

    public struct Written: Sendable {
        public var url: URL
        public var files: [URL]
        public var size: CGSize?
        public var pages: Int?
    }

    public enum Failure: Error, Equatable {
        case empty
        case exists(URL)
        case write(String)
        case draw
    }

    /// The steps as the exporter wants them, read from disk (pictures being written are waited for).
    @MainActor
    public static func steps(_ center: GuideCenter, _ guide: Guide) async -> [GuideExporter.Step] {
        await center.flush()
        return guide.steps.compactMap { s in
            center.image(guide.id, step: s.id).map { GuideExporter.Step(image: $0, scale: CGFloat(s.scale), caption: s.caption) }
        }
    }

    /// Writes `guide` as `format` to `url` (a folder for Markdown). `replace` overwrites a file there
    /// (Markdown: rewrites guide.md and images/ in the folder, leaving anything else).
    @MainActor
    public static func export(_ center: GuideCenter, guide: Guide, format: Format, to url: URL, replace: Bool,
                              pdfLayout: GuideExporter.PDFLayout = .pages, backdrop: Backdrop? = nil) async throws(Failure) -> Written {
        let steps = await steps(center, guide)
        guard !steps.isEmpty else { throw .empty }
        let title = guide.title
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Written, Failure> in
            do throws(Failure) {
                return .success(try write(title: title, steps: steps, format: format, to: url, replace: replace, pdfLayout: pdfLayout, backdrop: backdrop))
            } catch { return .failure(error) }
        }.value
        return try result.get()
    }

    nonisolated static func write(title: String, steps: [GuideExporter.Step], format: Format, to url: URL, replace: Bool,
                                  pdfLayout: GuideExporter.PDFLayout, backdrop: Backdrop?) throws(Failure) -> Written {
        let fm = FileManager.default
        switch format {
        case .image:
            if fm.fileExists(atPath: url.path), !replace { throw .exists(url) }
            var options = GuideExporter.ImageOptions()
            if let backdrop {
                options.backdrop = { @Sendable (ctx: CGContext, size: CGSize) in PublishBackground.draw(backdrop, in: ctx, size: size) }
            }
            guard let image = GuideExporter.tallImage(title: title, steps: steps, options: options) else { throw .draw }
            let jpeg = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
            try encode(image, to: url, type: jpeg ? .jpeg : .png)
            return Written(url: url, files: [url], size: CGSize(width: image.width, height: image.height))
        case .pdf:
            if fm.fileExists(atPath: url.path), !replace { throw .exists(url) }
            guard let data = GuideExporter.pdf(title: title, steps: steps, layout: pdfLayout) else { throw .draw }
            do { try data.write(to: url, options: .atomic) } catch { throw .write(error.localizedDescription) }
            let pages = CGDataProvider(data: data as CFData).flatMap { CGPDFDocument($0) }?.numberOfPages
            return Written(url: url, files: [url], pages: pages)
        case .markdown:
            let md = url.appending(path: "guide.md")
            let files = steps.indices.map { url.appending(path: GuideExporter.imageName($0 + 1)) }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
                guard isDir.boolValue else { throw .exists(url) }
                // Every file about to be written is checked first, so nothing is replaced unless asked.
                if !replace, let taken = ([md] + files).first(where: { fm.fileExists(atPath: $0.path) }) { throw .exists(taken) }
            }
            do {
                try fm.createDirectory(at: url.appending(path: "images"), withIntermediateDirectories: true)
            } catch { throw .write(error.localizedDescription) }
            for (s, f) in zip(steps, files) { try encode(s.image, to: f, type: .png) }
            let text = GuideExporter.markdown(title: title, captions: steps.map(\.caption))
            do { try text.write(to: md, atomically: true, encoding: .utf8) } catch { throw .write(error.localizedDescription) }
            return Written(url: url, files: [md] + files)
        }
    }

    nonisolated static func encode(_ image: CGImage, to url: URL, type: UTType) throws(Failure) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw .write("Couldn't write \(url.path)")
        }
        CGImageDestinationAddImage(dest, image, type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary : nil)
        guard CGImageDestinationFinalize(dest) else { throw .write("Couldn't write \(url.path)") }
    }
}
