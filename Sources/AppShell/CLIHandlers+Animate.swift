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
        // Settings ▸ Privacy's "Redact before Copy or Save" covers animations too: what it finds is
        // hidden before the first frame. An image that can't be checked isn't animated.
        let redaction = ctx.settings.redaction
        let redacts = redaction.beforeOutput && !redaction.kinds.isEmpty
        var redacted = 0
        if let path = try a.string("file") {
            guard !a.has("doc") else { throw .usage("Give either --file or --doc") }
            var image = try loadImage(path)
            let size = CGSize(width: image.width, height: image.height)
            let scale = LayoutFiles.scale(of: URL(fileURLWithPath: path))
            if redacts, let check = ctx.coordinator.outputRedaction(image, scale: scale) {
                switch await check.outcome() {
                case .unchanged: break
                case .redacted(let covered, let count):
                    image = covered
                    redacted = count
                case .unreadable:
                    throw .invalidState("Couldn't check the image for sensitive info, so it wasn't animated",
                                        hint: "Turn off Settings ▸ Privacy ▸ Redact before Copy or Save to animate it as it is")
                }
            }
            source = AnimationSource(base: image, document: EditorDocument(imageSize: size, scale: scale))
            stem = "animation"
        } else {
            let (doc, editor) = try sessions(ctx).editor(a.string("doc") ?? "last")
            if redacts {
                do throws(ScriptError) {
                    let results = try await editor.scriptRedact(kinds: redaction.kinds, style: redaction.style, dryRun: false)
                    redacted = results.filter { $0.annotation != nil }.count
                } catch { throw DocHandlers.error(error) }
                doc.numberAnnotations()
            }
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
                        ("duration", .number(result.duration))] + (redacts ? [("redacted", JSON(redacted))] : []) + warnings)
    }
}
