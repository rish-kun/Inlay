import Annotations
import CoreGraphics
import Foundation
import InlayProtocol
import Layouts

// `layout`: documents (as `doc export` gives them) and image files composed into one new hidden
// document, like any other the CLI opens. Quiet: no window, no activation, no toast, unless `--show`.

extension CLIHandlers {
    static var layout: [String: CLIHandler] {
        ["layout": LayoutHandlers.layout]
    }
}

@MainActor
enum LayoutHandlers {
    static func layout(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let s = DocHandlers.sessions(ctx)
        let docRefs = try a.strings("doc") ?? [], files = try a.strings("file") ?? []
        guard !docRefs.isEmpty || !files.isEmpty else { throw .usage("Give at least one --doc or --file") }
        guard docRefs.count + files.count <= LayoutEngine.maxImages else {
            throw .usage("A layout takes at most \(LayoutEngine.maxImages) images")
        }
        var options = try self.options(a)
        // A photo, a scene or a finish: the background drawn from a prepared picture.
        let bg = try await BackgroundArgs.resolve(a, builtin: false)
        let finish = bg.finish ?? nil
        if let fill = bg.fill {
            options.background = .backdrop(Backdrop(fill: fill, backgroundFinish: finish))
        } else if finish != nil || { if case .fill(.builtin) = options.background { true } else { false } }() {
            guard case .fill(let fill) = options.background else {
                throw .usage("--background-finish needs a background", hint: "Add --background builtin:paper (or a preset)")
            }
            options.background = .backdrop(Backdrop(fill: fill, backgroundFinish: finish))
        }

        // Documents first, in the order given, then files.
        var inputs: [(source: String, image: LayoutImage)] = []
        for ref in docRefs {
            let (doc, e) = try s.editor(ref)
            guard e.editorDocument.fitsOutputLimit else {
                throw CLIError(.tooLarge, "\(doc.id) is too large to export", hint: "inlay doc resize \(doc.id) --scale 50%")
            }
            guard let image = await e.scriptExport() else {
                throw .invalidState("Couldn't export \(doc.id) (a backdrop picture may still be loading)")
            }
            // The export's own pixels per point: the capture's, times any Resize.
            inputs.append((doc.id, LayoutImage(image: image, scale: e.scriptScale * e.editorDocument.outputScale)))
        }
        for path in files {
            inputs.append((path, LayoutImage(image: try DocHandlers.loadImage(path), scale: LayoutFiles.scale(of: URL(fileURLWithPath: path)))))
        }

        let images = inputs.map(\.image), laidOut = options
        let result = await Task.detached(priority: .userInitiated) { LayoutRenderer.render(images, options: laidOut) }.value
        guard let result else { throw .internal("Couldn't draw the layout") }
        try CLIFileWrite.checkCancelled()   // timed out or hung up while drawing: open nothing

        let id = s.register(image: result.image, scale: result.plan.scale, historyID: nil, source: "layout", show: try a.flag("show"))
        let tiles = zip(inputs, result.plan.tiles).map { input, t -> JSON in
            .object([("source", .string(input.source)), ("rect", CLIAnnotationCodec.rect(t.frame)), ("rotation", CLIAnnotationCodec.num(t.rotation))])
        }
        var pairs: Pairs = [("doc", .string(id)), ("width", JSON(result.image.width)), ("height", JSON(result.image.height)),
                            ("scale", CLIAnnotationCodec.num(result.plan.scale)), ("kind", .string(options.kind.rawValue)),
                            ("columns", result.plan.columns.map { JSON($0) } ?? .null), ("tiles", .array(tiles))]
        if let credit = bg.credit { pairs.append(("attribution", CLIAnnotationCodec.attribution(credit))) }
        if let out = try a.string("out") {
            let (doc, e) = try s.editor(id)
            pairs.append(("export", try await DocHandlers.exportFile(doc, e, out: out, format: nil, quality: nil,
                                                                    force: try a.flag("force"), base64: false)))
        }
        return .object(pairs)
    }

    /// The flags as layout options (the CLI has checked their types and ranges).
    static func options(_ a: DocArgs) throws(CLIError) -> LayoutOptions {
        var o = LayoutOptions()
        if let k = try a.string("kind") {
            guard let kind = LayoutKind(rawValue: k) else { throw .usage("Unknown kind \(k)") }
            o.kind = kind
        }
        o.columns = try a.int("columns")
        if let v = try a.double("gap") { o.gap = CGFloat(v) }
        if let v = try a.double("padding") { o.padding = CGFloat(v) }
        if let v = try a.double("radius") { o.cornerRadius = CGFloat(v) }
        if let v = try a.double("shadow") { o.shadow = v }
        if let v = try a.double("rotation") { o.rotation = CGFloat(v) }
        o.maxWidth = try a.double("max-width").map { CGFloat($0) }
        if let align = try a.string("align") {
            guard let al = LayoutAlignment(rawValue: align) else { throw .usage("--align must be top, center or bottom") }
            o.alignment = al
        }
        if let name = try a.string("aspect") {
            guard let i = Commands.backdropAspects.firstIndex(of: name) else { throw .usage("Unknown aspect \(name)") }
            o.aspect = Backdrop.Aspect.allCases[i]
        }
        o.background = try background(try a.string("background") ?? "transparent")
        return o
    }

    /// `transparent`, a backdrop preset, a colour, or two colours for a diagonal gradient.
    static func background(_ s: String) throws(CLIError) -> LayoutBackground {
        let lower = s.lowercased().trimmingCharacters(in: .whitespaces)
        if lower == "transparent" || lower == "none" { return .transparent }
        if lower.hasPrefix("builtin:") { return .fill(.builtin(try BackgroundArgs.scene(lower).rawValue)) }
        if let i = Commands.backdropPresets.firstIndex(of: lower) {
            let fill = Backdrop.presets[i]
            guard !fill.isPicture else {
                throw .usage("A layout can't use the desktop picture as its background", hint: "Lay out, then: inlay doc backdrop DOC --desktop")
            }
            return .fill(fill)
        }
        let parts = lower.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        if parts.count == 2 { return .fill(.gradient(.diagonal, try CLIAnnotationCodec.color(parts[0]), try CLIAnnotationCodec.color(parts[1]))) }
        guard parts.count == 1 else {
            throw .usage("--background takes transparent, a preset, #RRGGBB or #RRGGBB,#RRGGBB", hint: "inlay describe layout")
        }
        do throws(CLIError) {
            return .fill(.solid(try CLIAnnotationCodec.color(parts[0])))
        } catch {
            throw .usage("\(s) isn't a background: use transparent, a preset (\(Commands.backdropPresets.dropLast().joined(separator: " "))), #RRGGBB or #RRGGBB,#RRGGBB")
        }
    }
}
