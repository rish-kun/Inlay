import Annotations
import CoreGraphics
import Foundation
import Imaging
import InlayProtocol

// `mockup`: documents and image files shown on devices, arranged in one new hidden document, like
// any other the CLI opens. Quiet: no window, no activation, no toast, unless `--show`.

extension CLIHandlers {
    static var mockup: [String: CLIHandler] {
        ["mockup": MockupHandlers.mockup]
    }
}

@MainActor
enum MockupHandlers {
    /// More than this many devices make a crowd, not a picture.
    static let maxShots = 6

    static func mockup(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let s = DocHandlers.sessions(ctx)
        let docRefs = try a.strings("doc") ?? [], files = try a.strings("file") ?? []
        guard !docRefs.isEmpty || !files.isEmpty else { throw .usage("Give at least one --doc or --file") }
        let n = docRefs.count + files.count
        guard n <= maxShots else { throw .usage("A mockup takes at most \(maxShots) images") }

        // Documents first, in the order given, then files: each its screen picture, any annotations
        // to draw over the device, and its pixels per point.
        var inputs: [(source: String, screen: CGImage, overlay: DeviceScene.Overlay?, scale: CGFloat?)] = []
        for ref in docRefs {
            let (doc, e) = try s.editor(ref)
            guard let shot = e.scriptDeviceShot() else {
                throw .invalidState("\(doc.id) shows nothing of its image", hint: "inlay doc crop \(doc.id) --reset")
            }
            inputs.append((doc.id, shot.screen, shot.overlay, e.scriptScale))
        }
        for path in files { inputs.append((path, try DocHandlers.loadImage(path), nil, nil)) }

        let devices = try perImage(try a.strings("device") ?? ["auto"], n, "device")
        let finishes = try perImage(try a.strings("finish") ?? ["light"], n, "finish")
        let tilts = try perImage(try doubles(a, "tilt") ?? [0], n, "tilt")
        let perspectives = try perImage(try a.strings("perspective") ?? ["none"], n, "perspective")
        let scales = try perImage(try doubles(a, "scale") ?? [1], n, "scale")
        let fits = try perImage(try a.strings("fit") ?? ["fill"], n, "fit")
        let offsets = try perImage(try points(a, "offset") ?? [.zero], n, "offset")

        var shots: [DeviceScene.Shot] = []
        for (i, input) in inputs.enumerated() {
            let size = CGSize(width: input.screen.width, height: input.screen.height)
            let kind = devices[i] == "auto" ? autoDevice(size) : DeviceFrame.Kind(rawValue: devices[i]) ?? .laptop
            let pose = DeviceScene.Pose(tilt: CGFloat(tilts[i]), perspective: DeviceScene.Perspective(rawValue: perspectives[i]) ?? .none,
                                        scale: CGFloat(scales[i]), offset: offsets[i])
            shots.append(DeviceScene.Shot(image: input.screen, device: DeviceFrame(kind, finish: finishes[i] == "dark" ? .black : .silver),
                                          fit: fits[i] == "fit" ? .fit : .fill, pose: pose, overlay: input.overlay, pointScale: input.scale))
        }
        var scene = DeviceScene(shots: shots)
        if let p = try a.string("preset") {
            guard let preset = DeviceScene.Preset(rawValue: p) else { throw .usage("Unknown preset \(p)") }
            scene.preset = preset
        }
        // A photo (a file of the user's or an Unsplash one), a scene or a finish: drawn from a picture
        // prepared in the scene's shape, behind the devices only.
        let bg = try await BackgroundArgs.resolve(a, builtin: false)
        let finish = bg.finish ?? nil
        var styled: Backdrop?
        if let fill = bg.fill {
            styled = Backdrop(fill: fill, backgroundFinish: finish)
        } else {
            scene.background = try background(try a.string("background") ?? "sky")
            if case .fill(let fill) = scene.background, finish != nil || { if case .builtin = fill { true } else { false } }() {
                styled = Backdrop(fill: fill, backgroundFinish: finish)
            } else if finish != nil {
                throw .usage("--background-finish needs a background", hint: "Add --background builtin:dunes (or a preset)")
            }
        }
        if let styled {
            scene.background = .custom { ctx, size in
                guard let picture = BackgroundArgs.picture(styled, canvas: size) else { return }
                ctx.interpolationQuality = .high
                SoftShadow.drawUpright(picture, in: BackdropRenderer.aspectFill(CGSize(width: picture.width, height: picture.height),
                                                                                in: CGRect(origin: .zero, size: size)), ctx: ctx)
            }
        }
        if let name = try a.string("aspect"), name != "auto" {
            guard let i = Commands.backdropAspects.firstIndex(of: name) else { throw .usage("Unknown aspect \(name)") }
            scene.aspect = Backdrop.Aspect.allCases[i].ratio
        }
        if let v = try a.double("padding") { scene.padding = CGFloat(v) / 100 }
        if let v = try a.double("shadow") { scene.shadow = v }
        scene.width = try a.int("width")

        let finished = scene
        let rendered = await Task.detached(priority: .userInitiated) { finished.render() }.value
        guard let (image, layout) = rendered else { throw .internal("Couldn't draw the mockup") }
        try CLIFileWrite.checkCancelled()   // timed out or hung up while drawing: open nothing

        // The new document's pixels per point: the largest of the documents' (files count as 1).
        let scale = max(1, inputs.compactMap(\.scale).max() ?? 1)
        let id = s.register(image: image, scale: scale, historyID: nil, source: "mockup", show: try a.flag("show"))
        let placed = layout.placements.sorted { $0.shot < $1.shot }.map { p -> JSON in
            .object([("source", .string(inputs[p.shot].source)), ("device", .string(p.device.kind.rawValue)),
                     ("finish", .string(p.device.finish == .black ? "dark" : "light")),
                     ("frame", CLIAnnotationCodec.rect(p.frame.integral)), ("screen", CLIAnnotationCodec.rect(p.screenBounds.integral)),
                     ("screen_corners", .array(p.screenCorners.map { CLIAnnotationCodec.point(CGPoint(x: $0.x.rounded(), y: $0.y.rounded())) }))])
        }
        let preset = DeviceScene.resolved(scene.preset, kinds: shots.map(\.device.kind))
        var pairs: Pairs = [("doc", .string(id)), ("width", JSON(image.width)), ("height", JSON(image.height)),
                            ("preset", .string(preset.rawValue)), ("devices", .array(placed))]
        if let credit = bg.credit { pairs.append(("attribution", CLIAnnotationCodec.attribution(credit))) }
        if let out = try a.string("out") {
            let (doc, e) = try s.editor(id)
            pairs.append(("export", try await DocHandlers.exportFile(doc, e, out: out, format: nil, quality: nil,
                                                                    force: try a.flag("force"), base64: false)))
        }
        return .object(pairs)
    }

    /// The device a picture of `size` looks like: a tall one a phone, a 3:4 one a tablet, else a laptop.
    static func autoDevice(_ size: CGSize) -> DeviceFrame.Kind {
        let a = size.width / max(size.height, 1)
        if a < 0.62 { return .phone }
        if a < 0.85 { return .tablet }
        return .laptop
    }

    /// One value for every image, or one per image.
    static func perImage<T>(_ values: [T], _ n: Int, _ flag: String) throws(CLIError) -> [T] {
        if values.count == n { return values }
        if values.count == 1, let v = values.first { return Array(repeating: v, count: n) }
        throw .usage("--\(flag) takes one value, or one per image (\(n))", hint: "inlay describe mockup")
    }

    static func doubles(_ a: DocArgs, _ name: String) throws(CLIError) -> [Double]? {
        guard let v = a.value(name), !v.isNull else { return nil }
        if case .array(let items) = v {
            var out: [Double] = []
            for item in items {
                guard case .number(let x) = item else { throw .usage("--\(name) takes numbers") }
                out.append(x)
            }
            return out
        }
        if case .number(let x) = v { return [x] }
        throw .usage("--\(name) takes numbers")
    }

    static func points(_ a: DocArgs, _ name: String) throws(CLIError) -> [CGPoint]? {
        guard let v = a.value(name), !v.isNull else { return nil }
        guard case .array(let items) = v else { throw .usage("--\(name) takes points \"dx,dy dx,dy …\"") }
        var out: [CGPoint] = []
        for item in items {
            guard case .array(let xy) = item, xy.count == 2, case .number(let x) = xy[0], case .number(let y) = xy[1] else {
                throw .usage("--\(name) takes points \"dx,dy dx,dy …\"")
            }
            out.append(CGPoint(x: x, y: y))
        }
        return out
    }

    /// `transparent`, a backdrop preset, a colour, or two colours for a diagonal gradient.
    static func background(_ s: String) throws(CLIError) -> DeviceScene.Background {
        let lower = s.lowercased().trimmingCharacters(in: .whitespaces)
        if lower == "transparent" || lower == "none" { return .transparent }
        if lower.hasPrefix("builtin:") { return .fill(.builtin(try BackgroundArgs.scene(lower).rawValue)) }
        if let i = Commands.backdropPresets.firstIndex(of: lower) {
            let fill = Backdrop.presets[i]
            guard !fill.isPicture else { throw .usage("A mockup can't use the desktop picture", hint: "Use --background-image PATH") }
            return .fill(fill)
        }
        let parts = lower.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
        if parts.count == 2 { return .fill(.gradient(.diagonal, try CLIAnnotationCodec.color(parts[0]), try CLIAnnotationCodec.color(parts[1]))) }
        guard parts.count == 1 else { throw .usage("--background takes transparent, a preset, #RRGGBB or #RRGGBB,#RRGGBB", hint: "inlay describe mockup") }
        do throws(CLIError) {
            return .fill(.solid(try CLIAnnotationCodec.color(parts[0])))
        } catch {
            throw .usage("\(s) isn't a background: use transparent, a preset (\(Commands.backdropPresets.dropLast().joined(separator: " "))), #RRGGBB or #RRGGBB,#RRGGBB")
        }
    }
}
