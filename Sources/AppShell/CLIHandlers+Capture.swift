import AppKit
import Annotations
import Capture
import Imaging
import InlayProtocol
import Overlay
import Recognition
import ScrollCapture

// capture.* (spec §3.3). Every capture gives {capture, doc, path, width, height, scale, display,
// rect}; area adds `clipped`, window adds `window`, pick adds `mode` (and OCR for a Text pick).

extension CLIHandlers {
    static var capture: [String: CLIHandler] {
        func handler(_ kind: CLICaptureRequest.Kind) -> CLIHandler {
            { req, ctx throws(CLIError) in try await runCapture(kind, req, ctx) }
        }
        return [
            "capture.area": handler(.area),
            "capture.window": handler(.window),
            "capture.fullscreen": handler(.fullscreen),
            "capture.previous": handler(.previous),
            "capture.scroll": handler(.scroll),
            "capture.pick": handler(.pick),
        ]
    }

    /// The request a command's args describe.
    static func captureRequest(_ kind: CLICaptureRequest.Kind, _ req: Request) throws(CLIError) -> CLICaptureRequest {
        var r = CLICaptureRequest(kind: kind)
        r.interactive = req.argBool("interactive") ?? false
        r.rect = req.argRect("rect")
        // A from/to corner pair is the same rect, whichever way it was dragged.
        if r.rect == nil, let a = req.argPoint("from"), let b = req.argPoint("to") {
            r.rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        }
        r.display = try displayTarget(req["display"])
        r.delay = req.argDouble("delay") ?? 0
        r.cursor = req.argBool("cursor")
        r.history = req.argBool("history") ?? true
        r.showCountdown = req.argBool("show") ?? false
        switch kind {
        case .window:
            if let id = req.argInt("window_id") {
                r.window = .id(CGWindowID(clamping: id))
            } else if req.argString("app") != nil || req.argString("title") != nil {
                r.window = .match(app: req.argString("app"), title: req.argString("title"))
            } else if req.argBool("active") == true {
                r.window = .active
            } else if !r.interactive {
                throw .usage("Give --window-id, --app, --title, --active or --interactive.")
            }
            r.shadow = req.argBool("shadow")
            r.padding = req.argInt("padding")
            if let bg = req.argString("background") {
                guard let value = WindowBackground(rawValue: bg == "trim-shadow" ? "trimShadow" : bg) else {
                    throw .usage("Unknown background \(bg).")
                }
                r.background = value
            }
        case .scroll:
            r.direction = req.argString("direction") == "up" ? .up : .down
            r.manual = req.argBool("manual") ?? false
            r.maxHeight = req.argInt("max_height")
            r.speed = req.argInt("speed")
        case .pick:
            if let mode = req.argString("mode") {
                guard let m = CaptureMode(rawValue: mode) else { throw .usage("Unknown mode \(mode).") }
                r.mode = m
            }
        case .area:
            if !r.interactive, r.rect == nil { throw .usage("Give --rect x,y,w,h or --interactive.") }
        case .fullscreen, .previous:
            break
        }
        if kind == .scroll, !r.interactive, r.rect == nil { throw .usage("Give --rect x,y,w,h or --interactive.") }
        return r
    }

    /// `main`, `mouse`, an index from 1 or a display id.
    static func displayTarget(_ value: JSON?) throws(CLIError) -> CLICaptureRequest.DisplayTarget? {
        switch value {
        case nil, .null?: return nil
        case .string("main")?: return .main
        case .string("mouse")?: return .mouse
        case .string(let s)?:
            guard let n = Int(s) else { throw .usage("--display takes main, mouse, an index from 1 or a display id.") }
            return .number(n)
        case let v?:
            guard let n = v.int else { throw .usage("--display takes main, mouse, an index from 1 or a display id.") }
            return .number(n)
        }
    }

    /// Internal: Capture After (CLIHandlers+Diff.swift) runs its second capture through here too.
    @MainActor static func runCapture(_ kind: CLICaptureRequest.Kind, _ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let request = try captureRequest(kind, req)
        let captured = try await ctx.coordinator.cliCapture(request)
        var result: [(String, JSON)] = []
        if captured.mode == .text {
            // A Text pick: the words, not an image.
            let found = await OCRProcess.recognize(captured.image, language: ctx.settings.ocrLanguage)
            result = [("mode", "text"), ("text", .string(Recognizer.joined(found.lines, removeLineBreaks: ctx.settings.ocrRemoveLineBreaks))),
                      ("lines", .array(found.lines.map { ["text": .string($0.text), "box": CLIGeometry.json($0.box)] })),
                      ("codes", .array(found.codes.map { .string($0) })),
                      ("capture", .null), ("doc", .null), ("path", .null),
                      ("width", JSON(captured.image.width)), ("height", JSON(captured.image.height)),
                      ("scale", .number(Double(captured.scale))), ("display", displayIndex(id: captured.display).map { JSON($0) } ?? .null), ("display_id", JSON(Int(captured.display))),
                      ("rect", CLIGeometry.json(captured.rect))]
            return JSON(result)
        }

        let then = req.argStrings("then")
        let show = (req.argBool("show") ?? false) || then.contains("edit")
        let doc = ctx.sessions.register(image: captured.image, scale: captured.scale, historyID: captured.historyID, source: "capture",
                                        restoring: nil, show: show)
        // Remembered so `capture after` can take the same area or window again (CaptureAreas.swift).
        CaptureAreas.of(ctx.coordinator).record(kind: kind, request: request, req: req, captured: captured, doc: doc)
        let format = req.argString("format") ?? "png"
        var file: CLIImageFile.Written?
        if req.argBool("file") ?? true {
            file = try await CLIImageFile.write(captured.image, doc: doc, out: req.argString("out"), format: format,
                                                force: req.argBool("force") ?? false)
        }
        result = [("capture", captured.historyID.map { .string($0) } ?? .null), ("doc", .string(doc)),
                  ("path", file.map { .string($0.path) } ?? .null),
                  ("width", JSON(captured.image.width)), ("height", JSON(captured.image.height)),
                  ("scale", .number(Double(captured.scale))), ("display", displayIndex(id: captured.display).map { JSON($0) } ?? .null), ("display_id", JSON(Int(captured.display))),
                  ("rect", CLIGeometry.json(captured.rect))]
        if let file { result += [("bytes", JSON(file.bytes)), ("format", .string(file.format))] }
        if kind == .area { result.append(("clipped", .bool(captured.clipped))) }
        if let w = captured.window { result.append(("window", JSON(CLIWindowList.json(w)))) }
        // Per-app styles: the window's app, else the app under the middle of what was captured.
        let source = captured.window.map { SourceApp(bundleID: $0.bundleID, name: $0.app) } ?? ctx.coordinator.sourceAppIn(captured.rect)
        result += PrefsHandlers.styleCapture(doc: doc, source: source, apply: req.argBool("style") ?? true, ctx).map { ($0.key, $0.value) }
        if let mode = captured.mode { result.append(("mode", .string(mode.rawValue))) }
        if req.argBool("base64") == true {
            result.append(("data", .string(try await CLIImageFile.base64(captured.image, file: file, format: format))))
        }
        if !then.isEmpty {
            // Cancelled meanwhile (a timeout, a hang-up): no clipboard, file, pin or card.
            try CLIFileWrite.checkCancelled()
            let done = await ctx.coordinator.cliRunThen(then, image: captured.image, scale: captured.scale, historyID: captured.historyID)
            result.append(("then", .array(then.map { .string($0) })))
            if let copied = done.copied { result.append(("copied", .bool(copied))) }
            if then.contains("save") { result.append(("saved", done.saved.map { .string($0.path) } ?? .null)) }
        }
        return JSON(result)
    }
}

/// Writing a capture's image where the command line asked (spec §1.6): `--out`, else
/// `<doc>-<n>.<ext>` in the output directory. Never over an existing file unless `--force`.
enum CLIImageFile {
    struct Written: Sendable {
        var path: String
        var bytes: Int
        var format: String
    }

    static func format(_ name: String) throws(CLIError) -> SaveFormat {
        switch name {
        case "png": .png
        case "jpeg", "jpg": .jpeg
        case "heic": .heic
        default: throw .usage("Unknown format \(name): png, jpeg or heic.")
        }
    }

    /// Where the image goes: `out` (a file, or a folder to put the default name in), else the
    /// output directory. Pure apart from looking at what exists. `fresh`: a default name, chosen
    /// because nothing had it (another is picked if something takes it before the write ends).
    static func destination(out: String?, doc: String, ext: String, force: Bool,
                            outDirectory: String = WirePaths.outDirectory()) throws(CLIError) -> (url: URL, fresh: Bool) {
        let fm = FileManager.default
        func fresh(in dir: String) -> URL {
            let base = URL(fileURLWithPath: dir, isDirectory: true)
            var n = 1
            while fm.fileExists(atPath: base.appending(path: "\(doc)-\(n).\(ext)").path) { n += 1 }
            return base.appending(path: "\(doc)-\(n).\(ext)")
        }
        guard let out, !out.isEmpty else {
            if !fm.fileExists(atPath: outDirectory) {
                do {
                    try fm.createDirectory(atPath: outDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                } catch {
                    throw .io("Couldn't make the output folder \(outDirectory).")
                }
            }
            return (fresh(in: outDirectory), true)
        }
        var isDir: ObjCBool = false
        if out.hasSuffix("/") || (fm.fileExists(atPath: out, isDirectory: &isDir) && isDir.boolValue) {
            guard fm.fileExists(atPath: out) else { throw .notFound("No folder \(out).") }
            return (fresh(in: out), true)
        }
        let url = URL(fileURLWithPath: out)
        guard fm.fileExists(atPath: url.deletingLastPathComponent().path) else {
            throw .notFound("No folder \(url.deletingLastPathComponent().path).")
        }
        if fm.fileExists(atPath: out), !force { throw exists(url) }
        return (url, false)
    }

    static func exists(_ url: URL) -> CLIError { CLIError(.ioError, "\(url.path) already exists.", hint: "Add --force to replace it") }

    static func write(_ image: CGImage, doc: String, out: String?, format name: String, force: Bool) async throws(CLIError) -> Written {
        let format = try format(name)
        let (url, fresh) = try destination(out: out, doc: doc, ext: format.fileExtension, force: force)
        // Encoding takes 10–80 ms: off the main thread.
        let written = try await CLIFileWrite.write(to: url, replace: force && !fresh,
                                                   nextName: fresh ? { try? destination(out: out, doc: doc, ext: format.fileExtension, force: false).url } : nil) { temp in
            try ImageEncoder.write(image, as: format, downscaleTo1x: false, scale: 1, to: temp)
        }
        return Written(path: written.url.path, bytes: written.bytes, format: format == .jpeg ? "jpeg" : format.rawValue)
    }

    /// The image as base64: the file written, or encoded now when there's none. At most 8 MB.
    static func base64(_ image: CGImage, file: Written?, format name: String) async throws(CLIError) -> String {
        let format = try format(name)
        let data = await Task.detached(priority: .userInitiated) { () -> Data? in
            if let file { return try? Data(contentsOf: URL(fileURLWithPath: file.path)) }
            return try? ImageEncoder.encode(image, as: format, downscaleTo1x: false, scale: 1)
        }.value
        guard let data else { throw .io("Couldn't encode the image.") }
        guard data.count <= WireLimits.maxBase64Bytes else {
            throw CLIError(.tooLarge, "The image is \(data.count / 1_000_000) MB; --base64 takes at most 8 MB.", hint: "Use --out PATH instead")
        }
        return data.base64EncodedString()
    }
}

/// Writing a command's output file so that nothing is clobbered or left behind by mistake: encoded
/// off the main thread into a hidden file beside the target, then put in place in one rename only
/// if the command wasn't cancelled meanwhile (a timeout, the client hanging up, `inlay cancel`).
/// Without `replace` the rename is exclusive, so a file that appeared at the target while encoding
/// is never replaced.
enum CLIFileWrite {
    /// `encode` writes the file it's given (a hidden temp name) and returns the concrete format.
    /// `nextName`: for a name picked because it was free, another to try if it's taken by the time
    /// of the rename; without one that's the `already exists` error.
    @MainActor
    static func write(to url: URL, replace: Bool, nextName: (() -> URL?)? = nil,
                      encode: @escaping @Sendable (URL) throws -> SaveFormat) async throws(CLIError) -> (url: URL, bytes: Int, format: SaveFormat) {
        try checkCancelled()
        let temp = ImageEncoder.temporaryURL(beside: url)
        let encoded: Result<SaveFormat, any Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try encode(temp)) } catch {
                try? FileManager.default.removeItem(at: temp)
                return .failure(error)
            }
        }.value
        let format: SaveFormat
        switch encoded {
        case .success(let f): format = f
        case .failure(let e): throw .io("Couldn't write \(url.path): \(e.localizedDescription)")
        }
        var target = url
        do throws(CLIError) {
            // Cancelled while encoding: nothing appears at the target.
            try checkCancelled()
            for _ in 0..<64 {
                do {
                    try ImageEncoder.commit(temp, to: target, replace: replace)
                    let bytes = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int) ?? 0
                    return (target, bytes, format)
                } catch let e as CocoaError where e.code == .fileWriteFileExists {
                    guard let next = nextName?(), next != target else { throw CLIImageFile.exists(target) }
                    target = next
                } catch {
                    throw CLIError.io("Couldn't write \(target.path): \(error.localizedDescription)")
                }
            }
            throw CLIImageFile.exists(target)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// Throws `cancelled` once the command's task has been cancelled: checked before every side effect.
    static func checkCancelled() throws(CLIError) {
        if Task.isCancelled { throw .cancelled }
    }
}
