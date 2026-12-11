import Annotations
import CoreGraphics
import ImageIO
import Foundation
import InlayProtocol
import Publish

// `store-image` and `brand get|set`. Files only: no document, window or toast. The background flags
// are the ones `mockup` reads (MockupHandlers.background and BackgroundArgs), so a look an agent
// found for a mockup carries over as it is.

extension CLIHandlers {
    static var storeImage: [String: CLIHandler] {
        ["store-image": StoreImageHandlers.storeImage]
    }

    static var brand: [String: CLIHandler] {
        ["brand.get": StoreImageHandlers.brandGet, "brand.set": StoreImageHandlers.brandSet]
    }
}

@MainActor
enum StoreImageHandlers {
    /// More than this in one call is a job for several calls.
    static let maxImages = 10

    static func storeImage(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let s = DocHandlers.sessions(ctx)
        let docRefs = try a.strings("doc") ?? [], files = try a.strings("file") ?? []
        guard !docRefs.isEmpty || !files.isEmpty else { throw .usage("Give at least one --doc or --file") }
        guard docRefs.count + files.count <= maxImages else { throw .usage("store-image takes at most \(maxImages) images per call") }
        guard let presetName = try a.string("preset"), let preset = StorePreset.named(presetName) else {
            throw .usage("Unknown --preset: use \(Commands.storePresets.joined(separator: ", ")) or WxH (200 to 8000 each)")
        }

        // Documents first (their crop, annotations kept apart to draw over the device), then files.
        var inputs: [(source: String, image: CGImage, overlay: DeviceScene.Overlay?)] = []
        for ref in docRefs {
            let (doc, e) = try s.editor(ref)
            guard let shot = e.scriptDeviceShot() else {
                throw .invalidState("\(doc.id) shows nothing of its image", hint: "inlay doc crop \(doc.id) --reset")
            }
            inputs.append((doc.id, shot.screen, shot.overlay))
        }
        for path in files { inputs.append((path, try DocHandlers.loadImage(path), nil)) }

        var t = try template(a, preset: preset)
        let kit = ctx.settings.brandKit
        if try a.flag("brand") {
            let explicit = Set(["background", "font", "weight", "align"].filter { a.has($0) }
                + (a.has("caption-color") ? ["color"] : []) + (a.has("caption-position") ? ["position"] : [])
                + (a.has("background-image") || a.has("unsplash") ? ["background"] : []))
            t = kit.applied(to: t, explicit: explicit)
        }
        let bg = try await BackgroundArgs.resolve(a, builtin: false)
        if let fill = bg.fill {
            t.background = Backdrop(fill: fill, backgroundFinish: bg.finish ?? nil)
        } else if let finish = bg.finish {
            // A finish on whatever background the image would have.
            var b = StoreRenderer.backdrop(t, brand: t.brand ? kit : nil)
            b.backgroundFinish = finish
            t.background = b
        }

        // Where the files go: a folder (ends in / or is one), a file, or the output folder.
        let outArg = try a.string("out")
        let out: URL, isFolder: Bool
        if let outArg {
            out = URL(fileURLWithPath: (outArg as NSString).expandingTildeInPath)
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: out.path, isDirectory: &isDir)
            isFolder = outArg.hasSuffix("/") || (exists && isDir.boolValue)
            if isFolder, !exists {
                do { try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) } catch {
                    throw .io("Couldn't make \(out.path): \(error.localizedDescription)")
                }
            }
            let parent = isFolder ? out : out.deletingLastPathComponent()
            guard FileManager.default.fileExists(atPath: parent.path) else { throw .notFound("No folder \(parent.path)") }
        } else {
            out = try DocHandlers.outDirectory()
            isFolder = true
        }
        let force = try a.flag("force")
        let targets = inputs.indices.map { StoreFiles.destination(out, isFolder: isFolder, index: $0, count: inputs.count, preset: preset.id) }
        if !force, let taken = targets.first(where: { FileManager.default.fileExists(atPath: $0.path) }) { throw CLIImageFile.exists(taken) }

        let template = t, brand: BrandKit? = t.brand ? kit : nil
        let logo = StoreFiles.logo(brand)
        var images: [JSON] = []
        for (i, input) in inputs.enumerated() {
            try CLIFileWrite.checkCancelled()
            let shot = StoreShot(image: input.image, caption: try a.string("caption") ?? "", subcaption: try a.string("subcaption") ?? "")
            let job = StoreRenderer.Inputs(shot: shot, template: template, brand: brand, logo: logo, overlay: input.overlay)
            let target = targets[i]
            let done = await Task.detached(priority: .userInitiated) { () -> Result<(Int, StoreRenderer.Layout), CLIError> in
                guard let r = StoreFiles.render(job) else { return .failure(.internal("Couldn't draw the store image")) }
                do { try StoreFiles.write(r.image, to: target) } catch { return .failure(.io("Couldn't write \(target.path): \(error.localizedDescription)")) }
                let bytes = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int) ?? 0
                return .success((bytes, r.layout))
            }.value
            let (bytes, layout) = try done.get()
            images.append(.object([("source", .string(input.source)), ("path", .string(target.path)), ("bytes", JSON(bytes)),
                                   ("device", .string(layout.deviceKind.rawValue)),
                                   ("headline", layout.headline.map { CLIAnnotationCodec.rect($0.integral) } ?? .null),
                                   ("device_frame", CLIAnnotationCodec.rect(layout.device.integral))]))
        }
        var pairs: Pairs = [("preset", .string(preset.id)), ("width", JSON(preset.width)), ("height", JSON(preset.height)), ("images", .array(images))]
        if let credit = bg.credit { pairs.append(("attribution", CLIAnnotationCodec.attribution(credit))) }
        return .object(pairs)
    }

    /// The flags as a template (the brand kit is applied after, where a flag doesn't say otherwise).
    static func template(_ a: DocArgs, preset: StorePreset) throws(CLIError) -> StoreTemplate {
        var t = StoreTemplate(width: preset.width, height: preset.height)
        if let p = try a.string("caption-position") { t.position = StoreTemplate.Position(rawValue: p) ?? .top }
        if let v = try a.string("align") { t.align = PublishText.Align(rawValue: v) ?? .center }
        if let v = try a.string("weight") { t.weight = PublishText.Weight(rawValue: v) ?? .bold }
        if let px = try a.double("caption-size") { t.captionScale = px / Double(min(preset.width, preset.height)) }
        if let c = try a.string("caption-color"), c.lowercased() != "auto" { t.captionColor = try CLIAnnotationCodec.color(c) }
        if let f = try a.string("font"), !f.isEmpty { t.font = f }
        if let d = try a.string("device") {
            guard let device = StoreTemplate.Device(rawValue: d) else { throw .usage("Unknown --device \(d)") }
            t.device = device
        }
        t.darkDevice = try a.string("finish") == "dark"
        if let b = try a.string("background") {
            switch try MockupHandlers.background(b) {
            case .fill(let fill): t.background = Backdrop(fill: fill)
            case .transparent: throw .usage("Store images need a background (stores refuse transparency)", hint: "e.g. --background \"#F2F2F7\"")
            default: break
            }
        }
        return t
    }

    // MARK: Brand kit

    static func brandGet(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        .object([("brand", brandJSON(ctx.settings.brandKit))])
    }

    static func brandSet(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        var kit = try a.flag("reset") ? BrandKit() : ctx.settings.brandKit
        if let c = try a.string("colors") {
            let parts = c.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard parts.count <= 5 else { throw .usage("--colors takes at most five colours") }
            var colors: [RGBAColor] = []
            for p in parts { colors.append(try CLIAnnotationCodec.color(p)) }
            kit.colors = colors
        }
        if let logo = try a.string("logo") {
            if logo.lowercased() == "none" || logo.isEmpty {
                kit.logoPath = nil
            } else {
                let url = URL(fileURLWithPath: (logo as NSString).expandingTildeInPath)
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceCreateImageAtIndex(src, 0, nil) != nil else {
                    throw .notFound("No readable image at \(logo)")
                }
                do { kit.logoPath = try ctx.settings.keepBrandLogo(url) } catch { throw .io("Couldn't keep the logo: \(error.localizedDescription)") }
                // A logo with nowhere to go would never show: top-left until told otherwise.
                if kit.logoCorner == .none, !a.has("logo-corner") { kit.logoCorner = .topLeft }
            }
        }
        if let v = try a.string("logo-corner") { kit.logoCorner = BrandKit.Corner(rawValue: v) ?? .none }
        if let v = try a.string("font") { kit.font = v.isEmpty ? nil : v }
        if let v = try a.string("weight") { kit.weight = PublishText.Weight(rawValue: v) }
        if let v = try a.string("caption-color") { kit.captionColor = v.lowercased() == "auto" || v.isEmpty ? nil : try CLIAnnotationCodec.color(v) }
        if let v = try a.string("align") { kit.align = PublishText.Align(rawValue: v) }
        if let v = try a.string("caption-position") { kit.position = StoreTemplate.Position(rawValue: v) }
        if let v = try a.string("watermark") { kit.watermark = v.isEmpty ? nil : v }
        if let v = try a.double("watermark-opacity") { kit.watermarkOpacity = min(max(v, 0), 1) }
        ctx.settings.brandKit = kit
        return .object([("brand", brandJSON(kit))])
    }

    static func brandJSON(_ k: BrandKit) -> JSON {
        .object([("colors", .array(k.colors.map { .string(hex($0)) })), ("logo", k.logoPath.map { .string($0) } ?? .null),
                 ("logo_corner", .string(k.logoCorner.rawValue)), ("font", k.font.map { .string($0) } ?? .null),
                 ("weight", k.weight.map { .string($0.rawValue) } ?? .null), ("caption_color", k.captionColor.map { .string(hex($0)) } ?? .null),
                 ("align", k.align.map { .string($0.rawValue) } ?? .null), ("caption_position", k.position.map { .string($0.rawValue) } ?? .null),
                 ("watermark", k.watermark.map { .string($0) } ?? .null), ("watermark_opacity", CLIAnnotationCodec.num(k.watermarkOpacity))])
    }

    static func hex(_ c: RGBAColor) -> String {
        func b(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.r), b(c.g), b(c.b))
    }
}
