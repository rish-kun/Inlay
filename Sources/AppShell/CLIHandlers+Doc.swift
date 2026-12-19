import AppKit
import Annotations
import Editor
import Foundation
import ImageIO
import Imaging
import InlayProtocol
import Pin
import Recognition
import UniformTypeIdentifiers

// WP3: every `doc.*` command, `open` and `ocr` (spec §3.3–3.5). Edits go through the editor's
// own paths (`EditorWindowController+Scripting`), so undo, history and export match the human's.
// Documents stay hidden and silent unless shown: no activation, no toasts.

extension CLIHandlers {
    static var doc: [String: CLIHandler] {
        [
            "doc.list": DocHandlers.list,
            "doc.info": DocHandlers.info,
            "doc.annotations": DocHandlers.annotations,
            "doc.add": DocHandlers.add,
            "doc.update": DocHandlers.update,
            "doc.delete": DocHandlers.delete,
            "doc.move": DocHandlers.move,
            "doc.reorder": DocHandlers.reorder,
            "doc.select": DocHandlers.select,
            "doc.undo": DocHandlers.undo,
            "doc.redo": DocHandlers.redo,
            "doc.crop": DocHandlers.crop,
            "doc.erase": DocHandlers.erase,
            "doc.rotate": DocHandlers.rotate,
            "doc.rasterize": DocHandlers.rasterize,
            "doc.resize": DocHandlers.resize,
            "doc.spotlight": DocHandlers.spotlight,
            "doc.canvas": DocHandlers.canvas,
            "doc.backdrop": DocHandlers.backdrop,
            "doc.export": DocHandlers.export,
            "animate": DocHandlers.animate,
            "doc.preview": DocHandlers.preview,
            "doc.copy": DocHandlers.copy,
            "doc.save": DocHandlers.save,
            "doc.pin": DocHandlers.pin,
            "doc.show": DocHandlers.show,
            "doc.hide": DocHandlers.hide,
            "doc.close": DocHandlers.close,
            "open": DocHandlers.open,
            "ocr": DocHandlers.ocr,
        ]
    }
}

typealias Pairs = [(key: String, value: JSON)]

@MainActor
enum DocHandlers {
    // MARK: Plumbing

    static func sessions(_ ctx: CLIContext) -> CLISessions {
        if ctx.sessions.coordinator == nil { ctx.sessions.coordinator = ctx.coordinator }
        return ctx.sessions
    }

    static func docRef(_ a: DocArgs) throws(CLIError) -> String {
        guard let ref = try a.string("doc") else { throw .usage("A document id is required", hint: "inlay doc list") }
        return ref
    }

    static func error(_ e: ScriptError) -> CLIError {
        switch e {
        case .noText: CLIError(.noText, "No text found in the rect", hint: "Use --mode blur (or pixelate, erase) to cover the whole rect")
        case .invalid(let m): .invalidState(m)
        case .failed(let m): .internal(m)
        case .cancelled: .cancelled
        }
    }

    /// The annotation `a<N>` names in `doc`.
    static func annotation(_ ref: String, in doc: CLIDocument, _ e: EditorWindowController) throws(CLIError) -> Annotation {
        guard let uuid = doc.uuid(ref), let a = e.editorDocument.annotations.first(where: { $0.id == uuid }) else {
            throw .notFound("No annotation \(ref) in \(doc.id)", hint: "inlay doc annotations \(doc.id)")
        }
        return a
    }

    static func annotationJSON(_ a: Annotation, _ doc: CLIDocument, _ e: EditorWindowController) -> JSON {
        doc.numberAnnotations()
        return CLIAnnotationCodec.json(a, id: doc.annotationID(a.id), scale: e.scriptScale)
    }

    /// A doc command's result, with `export` when `--export [PATH]` asked for one.
    static func finish(_ pairs: Pairs, _ a: DocArgs, _ doc: CLIDocument, _ e: EditorWindowController) async throws(CLIError) -> JSON {
        guard let ex = a.value("export"), ex.bool != false else { return .object(pairs) }
        try CLIFileWrite.checkCancelled()
        let out = ex.string
        let file = try await exportFile(doc, e, out: out, format: nil, quality: nil, force: true, base64: false)
        return .object(pairs + [("export", file)])
    }

    static func opName(_ op: EditOp) -> String {
        switch op {
        case .add: "add"
        case .remove: "remove"
        case .update: "update"
        case .crop: "crop"
        case .spotlightDarkness: "spotlight"
        case .backdrop: "backdrop"
        case .resize: "resize"
        case .rotate: "rotate"
        case .reorder: "reorder"
        case .effects: "effects"
        }
    }

    /// A note for output that drew a picture backdrop with its plain fill instead, because the
    /// picture couldn't be read (a hidden document never toasts; the reply says it instead).
    static func pictureWarnings(_ e: EditorWindowController) -> Pairs {
        guard e.scriptBackdropPictureUnreadable else { return [] }
        return [("warnings", .array(["The backdrop picture couldn't be read; its plain fill was used instead."]))]
    }

    /// `doc update` flags must apply to the annotation's own type (the CLI can't know it).
    static func checkScope(_ wire: String, _ req: Request, type: String) throws(CLIError) {
        guard let cmd = Commands.byWire[wire] else { return }
        for (key, value) in req.args.object ?? [] where !value.isNull {
            guard let arg = cmd.args.first(where: { $0.wireName == key }), let scope = arg.scope, !scope.contains(type) else { continue }
            throw .usage("--\(arg.name) doesn't apply to \(type) annotations", hint: "inlay describe \(cmd.name)")
        }
    }

    // MARK: Files

    /// The default output directory, created 0700. (Its old files are swept by the server when it
    /// starts, `CLIServer.sweepOutputDirectory`: only names Inlay made, only in the app's own folder.)
    static func outDirectory() throws(CLIError) -> URL {
        let dir = URL(fileURLWithPath: WirePaths.outDirectory(), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            throw .io("Couldn't create \(dir.path): \(error.localizedDescription)")
        }
        return dir
    }

    /// Where an image goes: `out` (a file, or a folder for the default name), else the output
    /// directory, as `<doc>-<n>.<ext>`. An existing file is only replaced with `force`. `next`:
    /// for a default name, the next free one (if something takes this one before the write ends).
    static func destination(_ out: String?, doc: CLIDocument, stem: String = "", ext: String,
                            force: Bool) throws(CLIError) -> (url: URL, next: (() -> URL?)?) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        func defaultName(in dir: URL) -> URL {
            var url: URL
            repeat {
                doc.exports += 1
                url = dir.appending(path: "\(doc.id)\(stem)-\(doc.exports).\(ext)")
            } while fm.fileExists(atPath: url.path)
            return url
        }
        guard let out else {
            let dir = try outDirectory()
            return (defaultName(in: dir), { defaultName(in: dir) })
        }
        let url = URL(fileURLWithPath: out)
        if fm.fileExists(atPath: url.path, isDirectory: &isDir) {
            if isDir.boolValue { return (defaultName(in: url), { defaultName(in: url) }) }
            guard force else { throw CLIImageFile.exists(url) }
        }
        guard fm.fileExists(atPath: url.deletingLastPathComponent().path, isDirectory: &isDir), isDir.boolValue else {
            throw .notFound("No folder \(url.deletingLastPathComponent().path)")
        }
        return (url, nil)
    }

    static func format(named name: String?, path: String?) -> SaveFormat {
        if let name, let f = SaveFormat(rawValue: name) { return f }
        switch path.map({ URL(fileURLWithPath: $0).pathExtension.lowercased() }) {
        case "jpg", "jpeg": return .jpeg
        case "heic": return .heic
        default: return .png
        }
    }

    /// Encodes `image` into `place.url` off the main thread (atomically; replacing a file there only
    /// with `force`, and never if the command was cancelled meanwhile); returns where it went, the
    /// bytes written and the concrete format.
    static func write(_ image: CGImage, format: SaveFormat, quality: Double?, downscale: Bool = false, scale: CGFloat = 1,
                      to place: (url: URL, next: (() -> URL?)?), force: Bool) async throws(CLIError) -> (url: URL, bytes: Int, format: SaveFormat) {
        try await CLIFileWrite.write(to: place.url, replace: force && place.next == nil, nextName: place.next) { temp in
            guard let quality else {
                return try ImageEncoder.write(image, as: format, downscaleTo1x: downscale, scale: scale, to: temp)
            }
            let concrete = ImageEncoder.resolvedFormat(format, for: image)
            guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, concrete.utType.identifier as CFString, 1, nil) else {
                throw ImageEncoderError.encodeFailed
            }
            CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: min(max(quality, 0), 1)] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw ImageEncoderError.encodeFailed }
            return concrete
        }
    }

    /// `doc export`'s work: the full-resolution image into a file.
    static func exportFile(_ doc: CLIDocument, _ e: EditorWindowController, out: String?, format name: String?, quality: Double?,
                           force: Bool, base64: Bool) async throws(CLIError) -> JSON {
        guard e.editorDocument.fitsOutputLimit else { throw CLIError(.tooLarge, "The image is too large to export", hint: "inlay doc resize \(doc.id) --scale 50%") }
        guard let image = await e.scriptExport() else {
            throw .invalidState("Couldn't export the image (a backdrop picture may still be loading)")
        }
        let fmt = format(named: name, path: out)
        let place = try destination(out, doc: doc, ext: fmt.fileExtension, force: force)
        let written = try await write(image, format: fmt, quality: quality, to: place, force: force)
        var pairs: Pairs = [("path", .string(written.url.path)), ("width", JSON(image.width)), ("height", JSON(image.height)),
                            ("bytes", JSON(written.bytes)), ("format", .string(written.format.rawValue))]
        if base64 { pairs.append(("data", try base64Data(written.url, bytes: written.bytes))) }
        pairs += pictureWarnings(e)
        return .object(pairs)
    }

    static func base64Data(_ url: URL, bytes: Int) throws(CLIError) -> JSON {
        guard bytes <= WireLimits.maxBase64Bytes else {
            throw CLIError(.tooLarge, "The image is over 8 MB, too large for --base64", hint: "Read the file at --out instead")
        }
        guard let data = try? Data(contentsOf: url) else { throw .io("Couldn't read back \(url.path)") }
        return .string(data.base64EncodedString())
    }

    static func loadImage(_ path: String) throws(CLIError) -> CGImage {
        guard FileManager.default.fileExists(atPath: path) else { throw .notFound("No file at \(path)") }
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw .io("\(path) isn't an image Inlay can read") }
        return img
    }

    static func clipboardImage() throws(CLIError) -> (CGImage, CGFloat) {
        guard let ns = NSImage(pasteboard: .general), let img = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw .notFound("There's no image on the clipboard")
        }
        // As Paste Image guesses: NSImage's size against its pixels.
        return (img, max(1, (CGFloat(img.width) / max(ns.size.width, 1)).rounded()))
    }

    // MARK: Reading

    static func docSummary(_ d: CLIDocument) -> JSON {
        let s = d.size
        let doc = d.editor?.editorDocument
        return ["id": .string(d.id), "source": .string(d.source), "width": JSON(Int(s.width)), "height": JSON(Int(s.height)),
                "annotations": JSON(doc?.annotations.count ?? d.pendingAnnotations), "shown": .bool(d.isShown),
                "can_undo": .bool(doc?.canUndo ?? false), "can_redo": .bool(doc?.canRedo ?? false)]
    }

    static func list(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        ["docs": .array(sessions(ctx).all.map(docSummary))]
    }

    static func info(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        let d = e.editorDocument
        return .object([
            ("doc", .string(doc.id)), ("source", .string(doc.source)),
            ("width", JSON(Int(d.imageSize.width))), ("height", JSON(Int(d.imageSize.height))), ("scale", CLIAnnotationCodec.num(d.scale)),
            ("crop", CLIAnnotationCodec.rect(d.cropRect)), ("canvas", CLIAnnotationCodec.rect(d.canvasRect)),
            ("output_scale", CLIAnnotationCodec.num(d.outputScale)), ("output_size", CLIAnnotationCodec.size(d.outputSize)),
            ("spotlight_darkness", JSON(d.spotlightDarkness)), ("backdrop", CLIAnnotationCodec.json(d.backdrop)),
            ("effects", EffectHandlers.json(d.effects)),
            ("extended_canvas", .string(e.scriptExtendedCanvas == .transparent ? "transparent" : "image-background")),
            ("annotations", JSON(d.annotations.count)), ("selected", e.scriptSelectedID.map { .string(doc.annotationID($0)) } ?? .null),
            ("shown", .bool(doc.isShown)), ("can_undo", .bool(d.canUndo)), ("can_redo", .bool(d.canRedo)),
        ])
    }

    static func annotations(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        let type = try a.string("type")
        doc.numberAnnotations()
        let items = e.editorDocument.annotations
            .filter { type == nil || CLIAnnotationCodec.typeName($0.shape) == type }
            .map { annotationJSON($0, doc, e) }
        return ["doc": .string(doc.id), "annotations": .array(items)]
    }

    // MARK: Annotations

    static func add(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let type = try a.string("type") else { throw .usage("An annotation type is required") }
        let key = try a.string("key")
        if let key, let uuid = doc.keys[key], let existing = e.editorDocument.annotations.first(where: { $0.id == uuid }) {
            return .object([("doc", .string(doc.id)), ("annotation", annotationJSON(existing, doc, e)), ("existing", true)])
        }
        let select = try a.flag("select")
        let added: Annotation
        if type == "image" {
            let image: CGImage, sourceScale: CGFloat
            if try a.flag("clipboard") {
                (image, sourceScale) = try clipboardImage()
            } else if let path = try a.string("file") {
                image = try loadImage(path)
                sourceScale = 1
            } else {
                throw .usage("image needs --file or --clipboard")
            }
            let scale = try a.double("source-scale").map { CGFloat($0) } ?? sourceScale
            let rect = try a.rect("rect"), at = try a.point("at")
            added = e.scriptInsertImage(image, sourceScale: scale, rect: rect, center: at, select: select)
        } else {
            let made = try CLIAnnotationCodec.make(type: type, a, scale: e.scriptScale, nextCounter: e.editorDocument.nextCounterNumber,
                                                   canvas: e.editorDocument.canvasRect,
                                                   map: type == "magnifier" && a.has("source") && !a.has("at") ? e.calloutMap : nil,
                                                   image: type == "magnifier" ? e.baseImage : nil)
            do throws(ScriptError) { added = try await e.scriptAdd(made, select: select) } catch { throw DocHandlers.error(error) }
        }
        if let key { doc.keys[key] = added.id }
        return try await finish([("doc", .string(doc.id)), ("annotation", annotationJSON(added, doc, e)), ("existing", false)], a, doc, e)
    }

    static func update(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let ref = try a.string("annotation") else { throw .usage("An annotation id is required") }
        let old = try annotation(ref, in: doc, e)
        try checkScope("doc.update", req, type: CLIAnnotationCodec.typeName(old.shape))
        let new = try CLIAnnotationCodec.updated(old, a, scale: e.scriptScale)
        let done: Annotation
        do throws(ScriptError) { done = try await e.scriptUpdate(new) } catch { throw DocHandlers.error(error) }
        return try await finish([("doc", .string(doc.id)), ("annotation", annotationJSON(done, doc, e))], a, doc, e)
    }

    static func delete(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        doc.numberAnnotations()
        let uuids: [UUID]
        if try a.flag("all") {
            uuids = e.editorDocument.annotations.map(\.id)
        } else {
            uuids = (try a.strings("annotation") ?? []).compactMap { doc.uuid($0) }
        }
        let removed = e.scriptRemove(uuids)
        return try await finish([("deleted", .array(removed.map { .string(doc.annotationID($0)) }))], a, doc, e)
    }

    static func move(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        var items: [Annotation] = []
        for ref in try a.strings("annotation") ?? [] { items.append(try annotation(ref, in: doc, e)) }
        guard !items.isEmpty else { throw .usage("Name one or more annotations") }
        let delta: CGPoint
        if let by = try a.point("by") {
            delta = by
        } else if let to = try a.point("to") {
            let bounds = items.map { AnnotationGeometry.bounds($0, scale: e.scriptScale) }.reduce(CGRect.null) { $0.union($1) }
            delta = CGPoint(x: to.x - bounds.minX, y: to.y - bounds.minY)
        } else {
            throw .usage("Give --by dx,dy or --to x,y")
        }
        var moved: [JSON] = []
        for item in items {
            let m = AnnotationEditing.moved(item, dx: delta.x, dy: delta.y)
            do throws(ScriptError) { moved.append(annotationJSON(try await e.scriptUpdate(m), doc, e)) } catch { throw DocHandlers.error(error) }
        }
        return try await finish([("annotations", .array(moved))], a, doc, e)
    }

    static func reorder(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let ref = try a.string("annotation") else { throw .usage("An annotation id is required") }
        let item = try annotation(ref, in: doc, e)
        let list = e.editorDocument.annotations
        let current = list.firstIndex { $0.id == item.id } ?? 0
        let target: Int
        switch try a.string("position") {
        case "front": target = list.count - 1
        case "back": target = 0
        case "forward": target = current + 1
        case "backward": target = current - 1
        case nil:
            guard let i = try a.int("index") else { throw .usage("Give front, back, forward, backward or --index N") }
            guard i >= 0 else { throw .usage("--index must be 0 or more") }
            target = i
        case let other?: throw .usage("Unknown position \(other)")
        }
        let index = e.scriptReorder(item.id, to: target) ?? current
        doc.numberAnnotations()
        let order = e.editorDocument.annotations.map { JSON.string(doc.annotationID($0.id)) }
        return try await finish([("annotation", .string(ref)), ("index", JSON(index)), ("order", .array(order))], a, doc, e)
    }

    static func select(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let ref = try a.string("annotation") else { throw .usage("An annotation id or none is required") }
        if ref == "none" {
            e.scriptSelect(nil)
            return ["selected": .null]
        }
        let item = try annotation(ref, in: doc, e)
        e.scriptSelect(item.id)
        return ["selected": .string(ref)]
    }

    static func undo(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        let ops = e.scriptUndo(steps: try a.int("steps") ?? 1)
        let d = e.editorDocument
        return try await finish([("undone", .array(ops.map { .string(opName($0)) })), ("can_undo", .bool(d.canUndo)),
                                 ("can_redo", .bool(d.canRedo))], a, doc, e)
    }

    static func redo(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        let ops = e.scriptRedo(steps: try a.int("steps") ?? 1)
        let d = e.editorDocument
        return try await finish([("redone", .array(ops.map { .string(opName($0)) })), ("can_undo", .bool(d.canUndo)),
                                 ("can_redo", .bool(d.canRedo))], a, doc, e)
    }

    // MARK: Document edits

    static func crop(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        let rect = try a.flag("reset") ? nil : try a.rect("rect")
        do throws(ScriptError) { try e.scriptCrop(rect) } catch { throw DocHandlers.error(error) }
        let d = e.editorDocument
        return try await finish([("crop", CLIAnnotationCodec.rect(d.cropRect)), ("width", JSON(Int(d.outputSize.width))),
                                 ("height", JSON(Int(d.outputSize.height)))], a, doc, e)
    }

    static func erase(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let rect = try a.rect("rect") else { throw .usage("--rect is required") }
        let made: Annotation
        do throws(ScriptError) { made = try e.scriptErase(rect) } catch { throw DocHandlers.error(error) }
        return try await finish([("annotation", annotationJSON(made, doc, e))], a, doc, e)
    }

    static func rotate(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let dir = try a.string("direction"), dir == "cw" || dir == "ccw" else { throw .usage("Give cw or ccw") }
        do throws(ScriptError) { try e.scriptRotate(clockwise: dir == "cw") } catch { throw DocHandlers.error(error) }
        let s = e.editorDocument.imageSize
        return try await finish([("width", JSON(Int(s.width))), ("height", JSON(Int(s.height)))], a, doc, e)
    }

    static func rasterize(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        do throws(ScriptError) { try e.scriptRasterize() } catch { throw DocHandlers.error(error) }
        doc.keys = [:]
        let s = e.editorDocument.imageSize
        return try await finish([("width", JSON(Int(s.width))), ("height", JSON(Int(s.height))), ("undo_cleared", true)], a, doc, e)
    }

    static func resize(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let percent = try a.double("scale"), percent > 0 else { throw .usage("--scale is required (25%…400%)") }
        // 33% is Resize's ⅓, as the menu has it.
        let k = percent == 33 ? 1.0 / 3 : CGFloat(percent) / 100
        do { try e.scriptSetOutputScale(k) } catch {
            throw CLIError(.tooLarge, "That size is too large to export", hint: "Use a smaller --scale")
        }
        let d = e.editorDocument
        return try await finish([("output_scale", CLIAnnotationCodec.num(d.outputScale)), ("output_size", CLIAnnotationCodec.size(d.outputSize))],
                                a, doc, e)
    }

    static func spotlight(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let n = try a.int("darkness"), (1...9).contains(n) else { throw .usage("--darkness must be 1…9") }
        e.scriptSetSpotlightDarkness(n)
        return try await finish([("darkness", JSON(e.editorDocument.spotlightDarkness))], a, doc, e)
    }

    static func canvas(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let fill = try a.choice("fill", ["image-background", "transparent"], [ExtendedCanvas.imageBackground, .transparent]) else {
            throw .usage("--fill is required")
        }
        e.scriptSetExtendedCanvas(fill)
        return try await finish([("fill", .string(fill == .transparent ? "transparent" : "image-background"))], a, doc, e)
    }

    static func backdrop(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        if try a.flag("off") {
            e.scriptSetBackdrop(nil)
        } else {
            // The first one starts from the human's last backdrop, as picking the tool does.
            let base = e.editorDocument.backdrop ?? ctx.settings.lastBackdrop ?? .default
            // Photos are read (or downloaded) first: nothing changes if that fails.
            let bg = try await BackgroundArgs.resolve(a, builtin: true, current: base.backgroundFinish)
            var b = try CLIAnnotationCodec.backdrop(base, a)
            if let fill = bg.fill { b.fill = fill }
            if let finish = bg.finish { b.backgroundFinish = finish }
            e.scriptSetBackdrop(b)
        }
        return try await finish([("backdrop", CLIAnnotationCodec.json(e.editorDocument.backdrop))], a, doc, e)
    }

    // MARK: Output

    static func export(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        let file = try await exportFile(doc, e, out: try a.string("out"), format: try a.string("format"), quality: try a.double("quality"),
                                        force: try a.flag("force"), base64: try a.flag("base64"))
        e.onFinish?()   // an agent's finished picture teaches its app's style, as the human's does
        return file
    }

    static func preview(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard let image = await e.scriptExport() else { throw .invalidState("Couldn't render the document") }
        var labels: [(id: String, bounds: CGRect)] = []
        if try a.flag("labels") {
            doc.numberAnnotations()
            labels = e.editorDocument.annotations.map { (doc.annotationID($0.id), AnnotationGeometry.bounds($0, scale: e.scriptScale)) }
        }
        let grid = try a.int("grid").map { CGFloat($0) }
        guard let p = ScriptPreview.render(image, maxSide: try a.int("max-side") ?? 1600, toExport: e.scriptExportTransform,
                                           labels: labels, grid: grid) else { throw .internal("Couldn't draw the preview") }
        let force = try a.flag("force")
        let place = try destination(try a.string("out"), doc: doc, stem: "-preview", ext: "png", force: force)
        let written = try await write(p.image, format: .png, quality: nil, to: place, force: force)
        return .object([("path", .string(written.url.path)), ("width", JSON(p.image.width)), ("height", JSON(p.image.height)),
                        ("preview_scale", .number((Double(p.scale) * 1_000_000).rounded() / 1_000_000)),
                        ("origin", CLIAnnotationCodec.point(p.origin)), ("bytes", JSON(written.bytes))] + pictureWarnings(e))
    }

    static func copy(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (_, e) = try sessions(ctx).editor(try docRef(a))
        // Silent: the clipboard gets the image, with no toast and no closing.
        try CLIFileWrite.checkCancelled()
        guard let task = e.scriptCopy() else { throw CLIError(.tooLarge, "The image is too large to copy") }
        guard await task.value else { throw .internal("Couldn't copy the image") }
        return ["copied": true]
    }

    static func save(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try sessions(ctx).editor(try docRef(a))
        guard e.editorDocument.fitsOutputLimit else { throw CLIError(.tooLarge, "The image is too large to export") }
        guard let image = await e.scriptExport() else { throw .invalidState("Couldn't export the image") }
        let settings = ctx.settings
        let path = try a.string("path")
        let fmtName = try a.string("format")
        let force = try a.flag("force")
        if let path {
            let fmt = fmtName.flatMap(SaveFormat.init(rawValue:)).flatMap { $0 == .auto ? nil : $0 } ?? format(named: nil, path: path)
            let resolved = fmtName == "auto" ? ImageEncoder.resolvedFormat(.auto, for: image) : fmt
            let place = try destination(path, doc: doc, ext: resolved.fileExtension, force: force)
            let w = try await write(image, format: resolved, quality: nil, downscale: settings.downscaleRetina, scale: e.scriptScale,
                                    to: place, force: force)
            e.onFinish?()
            return .object([("path", .string(w.url.path)), ("bytes", JSON(w.bytes)), ("format", .string(w.format.rawValue))] + pictureWarnings(e))
        }
        let folder = try a.string("dir").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? settings.saveFolder
        let fmt = fmtName.flatMap(SaveFormat.init(rawValue:)) ?? settings.saveFormat
        let service = SaveService(folder: folder, template: settings.fileNameTemplate, format: fmt, downscaleTo1x: settings.downscaleRetina)
        let url: URL
        try CLIFileWrite.checkCancelled()
        do { url = try await service.save(image, scale: e.scriptScale, date: .now, cancellable: true) } catch {
            if error is CancellationError { throw CLIError.cancelled }
            if case SaveError.folderUnavailable = error { throw CLIError.notFound("The save folder \(folder.path) isn't available") }
            throw CLIError.io("Couldn't save the image: \(error)")
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        e.onFinish?()
        return .object([("path", .string(url.path)), ("bytes", JSON(bytes ?? 0)),
                        ("format", .string(url.pathExtension.lowercased() == "jpg" ? "jpeg" : url.pathExtension.lowercased()))]
                       + pictureWarnings(e))
    }

    static func pin(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (_, e) = try sessions(ctx).editor(try docRef(a))
        guard let image = await e.scriptExport() else { throw .invalidState("Couldn't export the image") }
        try CLIFileWrite.checkCancelled()
        let options = try PinHandlers.options(a, ctx.settings)
        let before = PinManager.shared.pins.last
        PinManager.shared.with(options) { e.scriptPin(image) }
        let made = PinManager.shared.pins.last.flatMap { $0 === before ? nil : $0 }
        return ["pinned": .bool(made != nil), "pin": made.map { .string($0.id) } ?? .null]
    }

    // MARK: Window

    static func show(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let s = sessions(ctx)
        let doc = try s.document(try docRef(DocArgs(req)))
        s.show(doc)
        return ["shown": .bool(doc.isShown)]
    }

    static func hide(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let s = sessions(ctx)
        let doc = try s.document(try docRef(DocArgs(req)))
        s.hide(doc)
        return ["shown": .bool(doc.isShown)]
    }

    static func close(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let s = sessions(ctx)
        let doc = try s.document(try docRef(a))
        let kept = s.close(doc, discard: try a.flag("discard"))
        return ["closed": true, "capture": kept.map { .string($0) } ?? .null]
    }

    // MARK: open, ocr

    static func open(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let image: CGImage, guessed: CGFloat, source: String
        if try a.flag("clipboard") {
            (image, guessed) = try clipboardImage()
            source = "clipboard"
        } else if let path = try a.string("file") {
            image = try loadImage(path)
            guessed = 1
            source = "file"
        } else {
            throw .usage("Give a FILE or --clipboard")
        }
        let scale = try a.double("scale").map { CGFloat($0) } ?? guessed
        let id = sessions(ctx).register(image: image, scale: scale, historyID: nil, source: source, show: try a.flag("show"))
        return ["doc": .string(id), "width": JSON(image.width), "height": JSON(image.height), "scale": CLIAnnotationCodec.num(scale)]
    }

    static func ocr(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let image: CGImage
        if let ref = try a.string("doc") {
            // The document's image, so boxes are in document pixels.
            guard let base = try sessions(ctx).document(ref).baseImage else { throw .internal("The document has no image") }
            image = base
        } else if let path = try a.string("file") {
            image = try loadImage(path)
        } else if let rect = try a.rect("rect") {
            image = try await ctx.coordinator.cliCapture(CLICaptureRequest(kind: .area, rect: rect, history: false)).image
        } else if try a.flag("interactive") {
            image = try await ctx.coordinator.cliCapture(CLICaptureRequest(kind: .area, interactive: true, history: false)).image
        } else {
            throw .usage("Give --doc, --file, --rect or --interactive")
        }
        let lang = try a.string("lang") ?? ctx.settings.ocrLanguage
        let result = await OCRProcess.recognize(image, language: lang == "auto" ? nil : lang)
        // Cancelled while recognizing (a timeout, a hang-up): the clipboard is left alone.
        try CLIFileWrite.checkCancelled()
        let join = try a.bool("join") ?? ctx.settings.ocrRemoveLineBreaks
        let text = Recognizer.joined(result.lines, removeLineBreaks: join)
        if try a.flag("copy"), let copy = text.isEmpty ? result.codes.first : text {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(copy, forType: .string)
        }
        let lines = result.lines.map { JSON.object([("text", .string($0.text)), ("box", CLIAnnotationCodec.rect($0.box))]) }
        return .object([("text", .string(text)), ("lines", .array(lines)), ("codes", .array(result.codes.map { .string($0) }))])
    }
}
