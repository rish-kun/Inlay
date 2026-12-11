import AppKit
import Capture
import Foundation
import InlayProtocol
import Recording

// `record start`, `record stop`, `record status`, `record cancel` (Commands+Record.swift), through
// the app's RecordingController. An agent's recording is quiet (no pill, sound or focus change
// unless --show) and capped by --max-seconds; the menu-bar icon shows it either way. The files go
// where captures do: --out, else the CLI's output directory.

extension CLIHandlers {
    static var record: [String: CLIHandler] {
        [
            "record.start": RecordHandlers.start,
            "record.stop": RecordHandlers.stop,
            "record.status": RecordHandlers.status,
            "record.cancel": RecordHandlers.cancel,
        ]
    }
}

@MainActor
enum RecordHandlers {
    static func start(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let recorder = ctx.coordinator.recorder
        let display = try CLIHandlers.displayTarget(a.value("display"))
        var rect = try a.rect("rect")
        if rect == nil, let p = try a.point("from"), let q = try a.point("to") {
            rect = CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x - p.x), height: abs(q.y - p.y))
        }
        let target: RecordingTarget
        if let wid = try a.int("window-id") {
            let w = try CaptureCoordinator.cliFindWindow(.id(CGWindowID(clamping: wid)), in: CLIWindowList.windows(allLayers: true), frontmostPID: nil)
            // ScreenCaptureKit records a covered window whole, but not one that isn't drawn at all.
            guard w.state == .visible || w.state == .occluded else {
                throw CaptureCoordinator.cliUnusableWindow(w.state, detail: "a recording needs the window on screen")
            }
            target = .window(w.id)
        } else if rect != nil {
            let (region, d, _) = try CaptureCoordinator.cliRegion(rect, display: display, displays: DisplayInfo.all(), mouse: DisplayInfo.containingMouse)
            target = .area(region, display: d.id)
        } else {
            let d = try CaptureCoordinator.cliDisplay(display ?? .mouse, displays: DisplayInfo.all(), mouse: DisplayInfo.containingMouse)
            target = .display(d.id)
        }
        let audio = try a.string("audio").map { name throws(CLIError) -> RecordingAudio in
            guard let v = RecordingAudio(rawValue: name) else { throw .usage("--audio takes none, mic, system or both.") }
            return v
        } ?? .none
        let options = RecordingOptions(fps: min(max(try a.int("fps") ?? 30, 5), 60), codec: try a.string("codec") == "hevc" ? .hevc : .h264,
                                       showsCursor: try a.bool("cursor") ?? true, clickHighlights: try a.flag("clicks"),
                                       keystrokes: try a.flag("keys"), audio: audio,
                                       maxSeconds: min(max(try a.double("max-seconds") ?? 120, 1), 3600))
        let started: (id: String, options: RecordingOptions, geometry: RecordingGeometry, warnings: [String])
        let show = try a.flag("show")
        do throws(RecordingController.StartError) {
            started = try await recorder.start(target, options: options, origin: .agent, show: show)
        } catch {
            switch error {
            case .busy(let why): throw .busy(why, hint: "inlay record status")
            case .permission: throw .permissionDenied(.screenRecording)
            case .failed(let why): throw .internal("The recording didn't start: \(why)")
            }
        }
        let o = started.options
        return .object([
            ("id", .string(started.id)), ("target", targetJSON(target, region: started.geometry.region)),
            ("width", JSON(started.geometry.pixelWidth)), ("height", JSON(started.geometry.pixelHeight)), ("fps", JSON(o.fps)),
            ("audio", .string(o.audio.rawValue)), ("keys", .bool(o.keystrokes)), ("clicks", .bool(o.clickHighlights)),
            ("max_seconds", .number(o.maxSeconds ?? 120)), ("warnings", .array(started.warnings.map { .string($0) })),
        ])
    }

    static func stop(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let force = try a.flag("force")
        let wantsGIF = try a.flag("gif")
        let out = try a.string("out")
        let f = try await ctx.coordinator.recorder.collect(try a.string("id"))
        let r: RecordingResult
        switch f.result {
        case .failure(let e): throw .invalidState("Recording \(f.id) has no file: \(e.message)")
        case .success(let ok): r = ok
        }
        // The MP4 goes to --out (a .gif --out names the GIF instead, and the MP4 goes beside it).
        let gifOut = wantsGIF && (out?.lowercased().hasSuffix(".gif") ?? false)
        let mp4Out = gifOut ? out.map { String($0.dropLast(4)) + ".mp4" } : out
        let dest: URL
        do {
            dest = try CLIImageFile.destination(out: mp4Out, doc: f.id, ext: "mp4", force: force).url
        } catch {
            // Not lost: it waits again for another `record stop` with a different --out.
            ctx.coordinator.recorder.putBack(f)
            throw error
        }
        // Checked before anything is written, so a refused GIF path leaves the recording waiting, not half-delivered.
        let gifURL = gifOut ? URL(fileURLWithPath: out!) : dest.deletingPathExtension().appendingPathExtension("gif")
        if wantsGIF, FileManager.default.fileExists(atPath: gifURL.path), !force {
            ctx.coordinator.recorder.putBack(f)
            throw CLIImageFile.exists(gifURL)
        }
        do {
            if force, FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.moveItem(at: r.url, to: dest)
        } catch {
            ctx.coordinator.recorder.putBack(f)
            throw .io("Couldn't write \(dest.path): \(error.localizedDescription)")
        }
        var gif: JSON = .null
        if wantsGIF {
            let fps = min(max(try a.int("gif-fps") ?? 15, 10), 30), width = try a.int("gif-width") ?? 640
            do {
                let g = try await GIFEncoder.encode(video: dest, to: gifURL, options: GIFOptions(fps: fps, width: width))
                gif = .object([("path", .string(gifURL.path)), ("bytes", JSON(g.bytes)), ("frames", JSON(g.frames)),
                               ("width", JSON(g.width)), ("height", JSON(g.height)), ("fps", JSON(fps))])
            } catch {
                throw .io("The MP4 is at \(dest.path), but the GIF couldn't be written: \(error.localizedDescription)")
            }
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int) ?? r.bytes
        return .object([
            ("id", .string(f.id)), ("path", .string(dest.path)), ("duration", .number((r.duration * 1000).rounded() / 1000)),
            ("bytes", JSON(bytes)), ("width", JSON(r.pixelWidth)), ("height", JSON(r.pixelHeight)), ("has_audio", .bool(r.hasAudio)),
            ("stopped_by", .string(f.reason.rawValue)), ("gif", gif),
        ])
    }

    static func status(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let recorder = ctx.coordinator.recorder
        var current: JSON = .null
        if let a = recorder.active {
            current = .object([
                ("id", .string(a.id)), ("state", .string(a.session.isPaused ? "paused" : "recording")), ("origin", .string(a.origin.rawValue)),
                ("elapsed", .number((a.session.elapsed * 10).rounded() / 10)), ("max_seconds", a.options.maxSeconds.map { .number($0) } ?? .null),
                ("target", targetJSON(a.target, region: a.session.source.geometry.region)),
            ])
        }
        return .object([("recording", .bool(recorder.active != nil)), ("current", current),
                        ("waiting", .array(recorder.waitingIDs.map { .string($0) }))])
    }

    static func cancel(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let id = try await ctx.coordinator.recorder.cancelForAgent(try DocArgs(req).string("id"))
        return .object([("cancelled", .bool(id != nil)), ("id", id.map { .string($0) } ?? .null)])
    }

    static func targetJSON(_ target: RecordingTarget, region: CGRect) -> JSON {
        let kind: String, display: CGDirectDisplayID?, window: JSON
        switch target {
        case .display(let d): (kind, display, window) = ("display", d, .null)
        case .area(_, let d): (kind, display, window) = ("area", d, .null)
        case .window(let id):
            kind = "window"
            window = JSON(Int(id))
            display = DisplayInfo.all().first { $0.cgBounds.contains(CGPoint(x: region.midX, y: region.midY)) }?.id
        }
        return .object([("kind", .string(kind)), ("rect", CLIAnnotationCodec.rect(region)),
                        ("display", display.flatMap { CLIHandlers.displayIndex(id: $0) }.map { JSON($0) } ?? .null), ("window_id", window)])
    }
}
