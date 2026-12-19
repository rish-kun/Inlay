import Annotations
import Editor
import Foundation
import Imaging
import InlayProtocol
import Layouts
import Recording

extension DocHandlers {
    static func animate(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let out = try a.string("out"), force = try a.flag("force"), zoom = try a.bool("zoom") ?? true
        let name = try a.string("format") ?? (out?.lowercased().hasSuffix(".gif") == true ? "gif" : "mp4")
        guard let format = AnimationExporter.Format(rawValue: name) else { throw .usage("Choose mp4 or gif") }
        let source: AnimationSource, stem: String
        var warnings: Pairs = []
        if let path = try a.string("file") {
            guard !a.has("doc") else { throw .usage("Give either --file or --doc") }
            let image = try loadImage(path)
            let size = CGSize(width: image.width, height: image.height)
            let scale = LayoutFiles.scale(of: URL(fileURLWithPath: path))
            source = AnimationSource(base: image, document: EditorDocument(imageSize: size, scale: scale))
            stem = "animation"
        } else {
            let (doc, editor) = try sessions(ctx).editor(a.string("doc") ?? "last")
            guard let snapshot = await editor.animationSource() else { throw .invalidState("The backdrop picture is still loading") }
            source = snapshot
            stem = doc.id
            warnings = pictureWarnings(editor)
        }
        let (url, fresh) = try CLIImageFile.destination(out: out, doc: stem, ext: name, force: force)
        let temp = ImageEncoder.temporaryURL(beside: url)
        defer { try? FileManager.default.removeItem(at: temp) }
        let result: AnimationExporter.Result
        do {
            result = try await AnimationExporter.export(source, to: temp, format: format, zoom: zoom)
            try Task.checkCancellation()
            try ImageEncoder.commit(temp, to: url, replace: force && !fresh)
        } catch is CancellationError {
            throw .cancelled
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            throw CLIImageFile.exists(url)
        } catch {
            throw .io("Couldn't write \(url.path): \(error.localizedDescription)")
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return .object([("path", .string(url.path)), ("format", .string(name)), ("bytes", JSON(bytes)),
                        ("width", JSON(result.width)), ("height", JSON(result.height)), ("fps", JSON(format.fps)),
                        ("duration", .number(result.duration))] + warnings)
    }
}
