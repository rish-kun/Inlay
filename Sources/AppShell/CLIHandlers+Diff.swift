import CoreGraphics
import Editor
import Foundation
import ImageIO
import Imaging
import InlayProtocol
import Layouts

// `diff` and `capture after`: before and after for agents. The diff runs off the main thread;
// a comparison picture (--mode) becomes a new hidden document like `layout`'s, so `doc preview`,
// `doc export` and backdrops work on it. Quiet unless --open or --show.

extension CLIHandlers {
    static var diff: [String: CLIHandler] {
        ["diff": DiffHandlers.diff]
    }

    static var captureAfter: [String: CLIHandler] {
        ["capture.after": DiffHandlers.captureAfter]
    }
}

/// One side of a comparison.
struct CompareSide {
    var ref: String
    var image: CGImage
    var scale: CGFloat
}

@MainActor
enum DiffHandlers {
    // MARK: diff

    static func diff(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        // Positionals first, then --file paths fill whatever is left.
        var refs = [try a.string("before"), try a.string("after")].compactMap { $0 }.map { (ref: $0, file: false) }
        refs += (try a.strings("file") ?? []).map { (ref: $0, file: true) }
        guard refs.count == 2 else {
            throw .usage(refs.count < 2 ? "Give a before and an after: two of d<N>, last, a capture id, or --file PATH"
                                        : "Give exactly two images (positionals and --file together)",
                         hint: "inlay diff d1 d2, or inlay diff --file before.png --file after.png")
        }
        var sides: [CompareSide] = []
        for r in refs { sides.append(r.file ? try fileSide(r.ref) : try await side(r.ref, ctx)) }
        let options = try compareOptions(a, scale: max(sides[0].scale, sides[1].scale),
                                         defaultMode: try a.string("out") != nil ? .side : nil)
        var pairs: Pairs = [("before", .string(refs[0].ref)), ("after", .string(refs[1].ref))]
        pairs += try await compare(sides[0], sides[1], options: options, a: a, outName: "out", ctx)
        return .object(pairs)
    }

    // MARK: capture after

    static func captureAfter(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (entry, before) = try await earlier(try a.string("of"), ctx)

        // The second capture runs through the ordinary capture path (file, history, style, the
        // area remembered), aimed at the same window or rect.
        var args: [(String, JSON)] = []
        for name in ["out", "file", "delay", "cursor", "history", "force", "show"] {
            if let v = a.value(name) { args.append((Arg.wireName(name), v)) }
        }
        let kind: CLICaptureRequest.Kind
        if let id = entry.area.windowID {
            kind = .window
            args.append(("window_id", JSON(Int(id))))
            args += entry.area.windowArgs.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
        } else {
            kind = .area
            let r = entry.area.rect
            args.append(("rect", .array([.number(r.minX), .number(r.minY), .number(r.width), .number(r.height)])))
        }
        let captured = try await CLIHandlers.runCapture(kind, Request(id: req.id, cmd: "capture.\(kind.rawValue)", args: JSON(args)), ctx)
        guard let docID = captured["doc"]?.string, let doc = try? ctx.sessions.document(docID), let image = doc.baseImage else {
            throw .internal("The new capture didn't open as a document")
        }
        let after = CompareSide(ref: docID, image: image, scale: doc.scale)
        let options = try compareOptions(a, scale: max(before.scale, after.scale), defaultMode: try a.string("compare-out") != nil ? .difference : nil)
        let summary = try await compare(before, after, options: options, a: a, outName: "compare-out", ctx)

        var pairs: Pairs = []
        for key in ["capture", "doc", "path", "width", "height", "scale", "rect", "window", "bytes", "format", "style_applied"] {
            if let v = captured[key] { pairs.append((key, v)) }
        }
        pairs.append(("before", .object([("doc", entry.doc.map { .string($0) } ?? .null), ("capture", entry.history.map { .string($0) } ?? .null)])))
        // The diff's own numbers nest under `diff`; the picture's fields sit beside them, as diff gives them.
        let pictureKeys: Set = ["compare_doc", "compare_size", "export", "gif", "opened"]
        pairs.append(("diff", .object(summary.filter { !pictureKeys.contains($0.key) })))
        pairs += summary.filter { pictureKeys.contains($0.key) }
        return .object(pairs)
    }

    /// The capture `of` names (else the latest this run), with its pixels.
    static func earlier(_ of: String?, _ ctx: CLIContext) async throws(CLIError) -> (CaptureAreas.Entry, CompareSide) {
        let areas = CaptureAreas.of(ctx.coordinator)
        let noArea = CLIError(.invalidState, "There's no area to capture again for \(of ?? "the latest capture").",
                              hint: "Capture after works on captures taken while Inlay runs: inlay capture area --rect x,y,w,h first")
        guard let of else {
            guard let entry = areas.latest else {
                throw CLIError(.notFound, "There's no earlier capture to compare with.", hint: "inlay capture area --rect x,y,w,h first, then inlay capture after")
            }
            return (entry, try await pixels(of: entry, ref: entry.doc ?? entry.history ?? "latest", ctx))
        }
        if isDocID(of) {
            let doc = try ctx.sessions.document(of)
            var entry = areas.entry(doc: doc.id)
            if entry == nil, let h = historyID(of: doc, ctx) { entry = areas.entry(history: h) }
            guard let entry else { throw noArea }
            guard let image = doc.baseImage else { throw .internal("Couldn't read \(doc.id)") }
            return (entry, CompareSide(ref: doc.id, image: image, scale: doc.scale))
        }
        guard isHistoryID(of) else { throw .usage("--of takes d<N>, last, latest, latest~N or a capture id, not \(of)") }
        let kept = try await ctx.coordinator.cliLoadHistory(of)
        guard let entry = areas.entry(history: kept.id) else { throw noArea }
        return (entry, CompareSide(ref: kept.id, image: kept.image, scale: kept.scale))
    }

    /// An entry's pixels: its document while open, else its kept capture.
    private static func pixels(of entry: CaptureAreas.Entry, ref: String, _ ctx: CLIContext) async throws(CLIError) -> CompareSide {
        if let id = entry.doc, let doc = try? ctx.sessions.document(id), let image = doc.baseImage {
            return CompareSide(ref: id, image: image, scale: doc.scale)
        }
        if let id = entry.history {
            let kept = try await ctx.coordinator.cliLoadHistory(id)
            return CompareSide(ref: id, image: kept.image, scale: kept.scale)
        }
        throw CLIError(.notFound, "The earlier capture has gone (its document closed and it wasn't kept in history).",
                       hint: "Keep the before document open, or turn on capture history")
    }

    static func historyID(of doc: CLIDocument, _ ctx: CLIContext) -> String? {
        guard let e = ctx.sessions.editor(for: doc) else { return nil }
        return ctx.coordinator.cliOpenEditors.first { $0.editor === e }?.historyID
    }

    // MARK: Sides

    /// `d<N>` or `last` (the command table's doc id form).
    static func isDocID(_ s: String) -> Bool {
        s == "last" || (s.count >= 2 && s.first == "d" && s.dropFirst().allSatisfy(\.isASCII) && s.dropFirst().allSatisfy(\.isNumber))
    }

    /// `latest`, `latest~N`, or a history id (digits, hex and dashes), as `history restore` takes.
    static func isHistoryID(_ s: String) -> Bool {
        if s == "latest" { return true }
        if s.hasPrefix("latest~") { let n = s.dropFirst(7); return !n.isEmpty && n.allSatisfy { $0.isASCII && $0.isNumber } }
        return s.count >= 19 && s.allSatisfy { $0.isHexDigit || $0 == "-" }
    }

    /// A document (its pixels as captured or opened, crop in; annotations and backdrop out) or a kept capture.
    static func side(_ ref: String, _ ctx: CLIContext) async throws(CLIError) -> CompareSide {
        if isDocID(ref) {
            let doc = try ctx.sessions.document(ref)
            guard let image = doc.baseImage else { throw .internal("Couldn't read \(doc.id)") }
            return CompareSide(ref: doc.id, image: image, scale: doc.scale)
        }
        if isHistoryID(ref) {
            let kept = try await ctx.coordinator.cliLoadHistory(ref)
            return CompareSide(ref: kept.id, image: kept.image, scale: kept.scale)
        }
        throw .usage("\(ref) isn't a document or capture id", hint: "For an image file use --file \(ref)")
    }

    static func fileSide(_ path: String) throws(CLIError) -> CompareSide {
        CompareSide(ref: path, image: try DocHandlers.loadImage(path), scale: LayoutFiles.scale(of: URL(fileURLWithPath: path)))
    }

    // MARK: Options

    /// The flags as compare options; `mode` stays nil-able through `defaultMode` (no picture unless asked).
    static func compareOptions(_ a: DocArgs, scale: CGFloat, defaultMode: CompareMode?) throws(CLIError) -> (options: CompareOptions, picture: Bool) {
        var o = CompareOptions(scale: scale)
        o.diff.threshold = try a.int("threshold") ?? 24
        o.diff.minArea = try a.int("min-area") ?? 8
        o.diff.mergeDistance = try a.int("merge") ?? 8
        if let s = try a.string("align") {
            guard let al = DiffAlignment(rawValue: s) else { throw .usage("--align must be top-left, center or scale") }
            o.diff.alignment = al
        }
        let mode = try a.string("mode").map { s throws(CLIError) -> CompareMode in
            guard let m = CompareMode(rawValue: s) else { throw .usage("--mode must be \(Commands.compareModes.joined(separator: ", "))") }
            return m
        } ?? defaultMode
        o.mode = mode ?? .slider
        o.labels = try a.bool("labels") ?? true
        if let p = try a.double("position") { o.position = min(max(p, 0), 1) }
        if let v = try a.double("opacity") { o.opacity = min(max(v, 0), 1) }
        if let b = try a.string("background") {
            guard let bg = CompareBackground(rawValue: b) else { throw .usage("--background must be light, dark or transparent") }
            o.background = bg
        }
        return (o, mode != nil)
    }

    // MARK: Comparing

    /// The diff's fields, then (as asked) the comparison document, its export, a sweep GIF and the window.
    static func compare(_ before: CompareSide, _ after: CompareSide, options: (options: CompareOptions, picture: Bool), a: DocArgs,
                        outName: String, _ ctx: CLIContext) async throws(CLIError) -> Pairs {
        let o = options.options
        let (b, af) = (before.image, after.image)
        let work = await Task.detached(priority: .userInitiated) { () -> (DiffResult, CompareResult?)? in
            guard let p = ImageDiff.prepare(b, af, alignment: o.diff.alignment) else { return nil }
            let diff = ImageDiff.regions(p, options: o.diff)
            return (diff, options.picture ? CompareRenderer.render(before: b, after: af, options: o, prepared: p) : nil)
        }.value
        guard let (diff, picture) = work else {
            throw CLIError(.tooLarge, "These images are too large to compare (\(ImageDiff.maxPixels / 1_000_000) MP at most)")
        }
        try CLIFileWrite.checkCancelled()   // timed out or hung up while comparing: open nothing
        var pairs = summary(diff)

        if options.picture {
            guard let picture else { throw .internal("Couldn't draw the comparison") }
            let id = ctx.sessions.register(image: picture.image, scale: o.scale, historyID: nil, source: "compare", show: try a.flag("show") && outName == "out")
            pairs.append(("compare_doc", .string(id)))
            pairs.append(("compare_size", .array([JSON(picture.image.width), JSON(picture.image.height)])))
            if let out = try a.string(outName) {
                let (doc, e) = try ctx.sessions.editor(id)
                pairs.append(("export", try await DocHandlers.exportFile(doc, e, out: out, format: nil, quality: nil,
                                                                        force: try a.flag("force"), base64: false)))
            }
        }
        if let gif = try a.string("gif") {
            pairs.append(("gif", try await writeGIF(before: b, after: af, options: o, to: gif, force: try a.flag("force"))))
        }
        if try a.flag("open") {
            ctx.coordinator.openCompare(before: CompareInput(image: b, scale: before.scale, name: before.ref),
                                        after: CompareInput(image: af, scale: after.scale, name: after.ref),
                                        mode: try a.string("mode").flatMap { CompareMode(rawValue: $0) } ?? .slider)
            pairs.append(("opened", .bool(true)))
        }
        return pairs
    }

    static func summary(_ d: DiffResult) -> Pairs {
        [("width", JSON(d.width)), ("height", JSON(d.height)),
         ("before_size", .array([JSON(Int(d.beforeSize.width)), JSON(Int(d.beforeSize.height))])),
         ("after_size", .array([JSON(Int(d.afterSize.width)), JSON(Int(d.afterSize.height))])),
         ("changed_percent", .number(d.changedPercent)), ("changed_pixels", JSON(d.changedPixels)),
         ("regions", .array(d.regions.map { r in
             .object([("x", JSON(Int(r.rect.minX))), ("y", JSON(Int(r.rect.minY))), ("w", JSON(Int(r.rect.width))),
                      ("h", JSON(Int(r.rect.height))), ("pixels", JSON(r.pixels))])
         })),
         ("identical", .bool(d.identical)), ("size_mismatch", .bool(d.sizeMismatch)),
         ("threshold", JSON(d.options.threshold)), ("min_area", JSON(d.options.minArea)), ("merge", JSON(d.options.mergeDistance)),
         ("align", .string(d.options.alignment.rawValue))]
    }

    /// The slider sweep as a GIF, written like any output file (never over one without --force).
    static func writeGIF(before: CGImage, after: CGImage, options: CompareOptions, to path: String, force: Bool) async throws(CLIError) -> JSON {
        let (url, _) = try CLIImageFile.destination(out: path, doc: "sweep", ext: "gif", force: force)
        let written = try await CLIFileWrite.write(to: url, replace: force) { temp in
            guard CompareSweep.writeGIF(before: before, after: after, options: options, to: temp) != nil else {
                throw CocoaError(.fileWriteUnknown)
            }
            return .png   // only names the format for the caller; the bytes are a GIF
        }
        // The frame size, read back from the file rather than carried out of the encoding task.
        let frame = CGImageSourceCreateWithURL(written.url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        return .object([("path", .string(written.url.path)), ("width", JSON(frame?.width ?? 0)), ("height", JSON(frame?.height ?? 0)),
                        ("frames", JSON(CompareSweep.positions().count)), ("bytes", JSON(written.bytes))])
    }
}
