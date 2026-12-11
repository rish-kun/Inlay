import Annotations
import CoreGraphics
import Editor
import Foundation
import Imaging
import InlayProtocol

// The background flags `doc backdrop`, `layout` and `mockup` share (Commands+Backgrounds.swift):
// a built-in scene, a photo of the user's, an Unsplash photo, and a finish for the background.
// Only `--unsplash` reaches the network, and only for that request.

@MainActor
enum BackgroundArgs {
    /// What the flags asked for: a background (nil: keep what's there), a finish (nil: not given;
    /// `.some(nil)`: none), and the credit to show when the photo came from Unsplash.
    struct Resolved {
        var fill: Backdrop.Fill?
        var finish: BackgroundFinish??
        var credit: PhotoCredit?
    }

    /// Reads the flags. `builtin` reads `--background` as a scene (doc backdrop's meaning; layout
    /// and mockup read their own `--background` and pass false). A photo file or download is
    /// copied into the background store; an Unsplash photo is counted as used (its download
    /// location) and comes back with its credit.
    static func resolve(_ a: DocArgs, builtin: Bool, current: BackgroundFinish? = nil) async throws(CLIError) -> Resolved {
        var r = Resolved()
        if builtin, let s = try a.string("background") { r.fill = .builtin(try scene(s).rawValue) }
        if let path = try a.string("background-image") { r.fill = .photo(try await importPhoto(path)) }
        if let ref = try a.string("unsplash") {
            let photo = try await unsplash(ref)
            r.fill = .photo(photo)
            r.credit = photo.credit
        }
        r.finish = try finish(a, current: current)
        return r
    }

    /// `builtin:NAME` or a bare scene name.
    static func scene(_ s: String) throws(CLIError) -> BuiltinBackground {
        let name = s.lowercased().hasPrefix("builtin:") ? String(s.dropFirst(8)) : s.lowercased()
        guard let scene = BuiltinBackground(rawValue: name) else {
            throw .usage("Unknown built-in background \(name): use builtin:\(Commands.backgroundScenes.joined(separator: ", builtin:"))")
        }
        return scene
    }

    /// `--background-finish` and `--finish-amount` onto `current`: nil if neither was given.
    static func finish(_ a: DocArgs, current: BackgroundFinish?) throws(CLIError) -> BackgroundFinish?? {
        let amount = try a.double("finish-amount")
        if let name = try a.string("background-finish") {
            if name == "none" { return .some(nil) }
            guard let kind = BackgroundFinish.Kind(rawValue: name) else {
                throw .usage("Unknown background finish \(name): use \(Commands.backgroundFinishes.joined(separator: ", ")) or none")
            }
            // Changing kind starts from that kind's own strength unless one is given.
            let keep = current?.kind == kind ? current?.amount : nil
            return .some(BackgroundFinish(kind, amount: amount ?? keep))
        }
        if let amount {
            guard var f = current else { throw .usage("--finish-amount needs a finish", hint: "Add --background-finish risograph (or another)") }
            f.amount = min(max(amount, 0), 100)
            return .some(f)
        }
        return nil
    }

    static func importPhoto(_ path: String) async throws(CLIError) -> BackgroundPhoto {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw .notFound("No readable file at \(path)") }
        let result = await Task.detached(priority: .userInitiated) { () -> Result<BackgroundPhoto, BackgroundStore.Failure> in
            do throws(BackgroundStore.Failure) { return .success(try BackgroundStore.standard.add(fileAt: url)) } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let p): return p
        case .failure(.unreadable): throw .io("\(path) isn't an image Inlay can read")
        case .failure(.write(let why)): throw .io("Couldn't keep the photo: \(why)")
        }
    }

    /// The Unsplash photo `ref` names (a search's top result, `id:…`, or a link), downloaded and kept.
    static func unsplash(_ ref: String) async throws(CLIError) -> BackgroundPhoto {
        guard let client = Unsplash.makeClient() else {
            throw .invalidState("Unsplash isn't set up in this build", hint: "Use --background-image PATH or --background builtin:dunes")
        }
        func failure(_ e: UnsplashError) -> CLIError { e == .http(404) ? .notFound(e.message) : .io(e.message) }
        let found: UnsplashPhoto?
        do throws(UnsplashError) { found = try await client.resolve(UnsplashClient.Reference(ref)) } catch { throw failure(error) }
        guard let photo = found else { throw .notFound("No Unsplash photos for \"\(ref)\"", hint: "Try a broader search") }
        do throws(UnsplashError) { return try await client.backgroundPhoto(photo) } catch { throw failure(error) }
    }

    /// The prepared picture for a background drawn somewhere other than an editor (a layout, a
    /// mockup): a photo read from the store, a scene drawn, a finish applied. `canvas` sets a
    /// finished plain fill's shape.
    nonisolated static func picture(_ b: Backdrop, canvas: CGSize) -> CGImage? {
        BackgroundPicture.render(b, canvas: canvas, quality: .full) {
            if case .photo(let p) = b.fill { return BackgroundStore.standard.load(p) }
            return nil
        }
    }
}
