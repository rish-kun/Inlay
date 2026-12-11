import Annotations
import CoreGraphics
import Foundation
import InlayProtocol
import Publish

// `guide …`: guides through the CLI. Quiet like the rest: no window, no toast; the guide that's on
// is the same one the human's menu-bar menu shows, so an agent and a human can build one together.

extension CLIHandlers {
    static var guide: [String: CLIHandler] {
        ["guide.start": GuideHandlers.start, "guide.add": GuideHandlers.add, "guide.list": GuideHandlers.list,
         "guide.caption": GuideHandlers.caption, "guide.export": GuideHandlers.export, "guide.end": GuideHandlers.end]
    }
}

@MainActor
enum GuideHandlers {
    static func start(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let center = ctx.coordinator.guides
        if let on = center.active {
            throw .invalidState("A guide is already on: \(on.id) (\(on.title))", hint: "inlay guide end")
        }
        let g = center.start(title: try DocArgs(req).string("title"))
        return .object([("guide", summary(g, center: center))])
    }

    static func add(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let center = ctx.coordinator.guides
        let g = try target(a, center, needsActive: true)
        let image: CGImage, scale: CGFloat
        if let path = try a.string("file") {
            image = try DocHandlers.loadImage(path)
            scale = 1
        } else {
            let s = DocHandlers.sessions(ctx)
            let doc: CLIDocument
            if let ref = try a.string("doc") {
                doc = try s.document(ref)
            } else {
                // The last capture: the newest document a capture made.
                guard let last = s.all.last(where: { $0.source == "capture" }) else {
                    throw .notFound("No capture to add", hint: "Capture first (inlay capture area --rect …), or give --doc or --file")
                }
                doc = last
            }
            guard let e = s.editor(for: doc) else { throw .internal("Couldn't open \(doc.id)") }
            guard let img = await e.scriptExport() else {
                throw .invalidState("Couldn't export \(doc.id) (a backdrop picture may still be loading)")
            }
            image = img
            scale = e.scriptScale * e.editorDocument.outputScale
        }
        try CLIFileWrite.checkCancelled()
        guard let step = center.add(image, scale: scale, caption: try a.string("caption") ?? "", to: g.id),
              let updated = center.guide(g.id) else { throw .internal("Couldn't add the step") }
        return .object([("guide", .string(g.id)), ("step", stepJSON(step, number: updated.steps.count)), ("steps", JSON(updated.steps.count))])
    }

    static func list(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let center = ctx.coordinator.guides
        let id = try DocArgs(req).string("guide")
        if let id, center.guide(id) == nil { throw .notFound("No guide \(id)", hint: "inlay guide list") }
        let shown = center.resolve(id)
        let all = center.all.map { g -> JSON in
            .object([("id", .string(g.id)), ("title", .string(g.title)), ("steps", JSON(g.steps.count)),
                     ("active", .bool(g.id == center.activeID)), ("updated", .string(iso(g.updated)))])
        }
        return .object([("guide", shown.map { summary($0, center: center) } ?? .null), ("guides", .array(all))])
    }

    static func caption(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let center = ctx.coordinator.guides
        let g = try target(a, center)
        guard let n = try a.int("step") else { throw .usage("Give the step's number") }
        guard let step = g.step(number: n) else {
            throw .notFound("\(g.id) has no step \(n) (it has \(g.steps.count))", hint: "inlay guide list")
        }
        let text = try a.string("caption") ?? ""
        center.setCaption(g.id, step: step.id, text)
        var changed = step
        changed.caption = text
        return .object([("guide", .string(g.id)), ("step", stepJSON(changed, number: n))])
    }

    static func export(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let center = ctx.coordinator.guides
        let g = try target(a, center)
        guard !g.steps.isEmpty else { throw .invalidState("\(g.id) has no steps yet", hint: "inlay guide add --doc d1") }
        guard let name = try a.string("format"), let format = GuideFiles.Format(rawValue: name) else {
            throw .usage("--format must be image, markdown or pdf")
        }
        guard let out = try a.string("out") else { throw .usage("Give --out") }
        let url = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
        var isDir: ObjCBool = false
        let parent = url.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDir), isDir.boolValue else {
            throw .notFound("No folder \(parent.path)")
        }
        if format != .markdown, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            throw .usage("--out is a folder; give a file name for \(format.rawValue)", hint: "e.g. --out \(url.appending(path: "guide.\(format == .pdf ? "pdf" : "png")").path)")
        }
        var backdrop: Backdrop?
        if let bg = try a.string("background") {
            guard format == .image else { throw .usage("--background is for --format image") }
            switch try LayoutHandlers.background(bg) {
            case .fill(let fill): backdrop = Backdrop(fill: fill)
            case .backdrop(let b): backdrop = b
            case .transparent: backdrop = nil
            }
        }
        let layout = GuideExporter.PDFLayout(rawValue: try a.string("pdf-layout") ?? "pages") ?? .pages
        try CLIFileWrite.checkCancelled()
        let written: GuideFiles.Written, force = try a.flag("force")
        do throws(GuideFiles.Failure) {
            written = try await GuideFiles.export(center, guide: g, format: format, to: url, replace: force,
                                                  pdfLayout: layout, backdrop: backdrop)
        } catch {
            switch error {
            case .empty: throw .invalidState("\(g.id) has no steps whose pictures could be read")
            case .exists(let u): throw CLIImageFile.exists(u)
            case .write(let why): throw .io(why)
            case .draw: throw .internal("Couldn't draw the guide")
            }
        }
        var pairs: Pairs = [("guide", .string(g.id)), ("format", .string(format.rawValue)), ("path", .string(written.url.path)),
                            ("steps", JSON(g.steps.count))]
        if let s = written.size { pairs += [("width", JSON(Int(s.width))), ("height", JSON(Int(s.height)))] }
        if let p = written.pages { pairs.append(("pages", JSON(p))) }
        if format == .markdown { pairs.append(("files", .array(written.files.map { .string($0.path) }))) }
        return .object(pairs)
    }

    static func end(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let center = ctx.coordinator.guides
        guard let g = center.end() else { return .object([("guide", .null)]) }
        return .object([("guide", summary(g, center: center, active: false))])
    }

    // MARK: Helpers

    /// `--guide`, else the guide that's on, else (when not adding) the most recent.
    static func target(_ a: DocArgs, _ center: GuideCenter, needsActive: Bool = false) throws(CLIError) -> Guide {
        if let id = try a.string("guide") {
            guard let g = center.guide(id) else { throw .notFound("No guide \(id)", hint: "inlay guide list") }
            return g
        }
        if let g = center.active { return g }
        if !needsActive, let g = center.all.first { return g }
        throw .invalidState(needsActive ? "No guide is on" : "There are no guides", hint: "inlay guide start --title \"…\"")
    }

    static func summary(_ g: Guide, center: GuideCenter, active: Bool? = nil) -> JSON {
        .object([("id", .string(g.id)), ("title", .string(g.title)), ("active", .bool(active ?? (g.id == center.activeID))),
                 ("steps", .array(g.steps.enumerated().map { stepJSON($1, number: $0 + 1) })), ("updated", .string(iso(g.updated)))])
    }

    static func stepJSON(_ s: GuideStep, number: Int) -> JSON {
        .object([("number", JSON(number)), ("caption", .string(s.caption)), ("width", JSON(s.width)), ("height", JSON(s.height))])
    }

    static func iso(_ d: Date) -> String { d.formatted(.iso8601) }
}
