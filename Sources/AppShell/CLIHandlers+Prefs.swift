import AppKit
import Annotations
import Editor
import Foundation
import InlayProtocol

// `prefs list|get|pin|forget` and `doc style apply|get` (Commands+Prefs.swift): per-app styles
// (AppStyles.swift) for agents, so they read what the human likes for each app instead of being
// told again. Captures get the same auto-apply as the human's, reported as `style_applied`.

extension CLIHandlers {
    static var prefs: [String: CLIHandler] {
        [
            "prefs.list": PrefsHandlers.list,
            "prefs.get": PrefsHandlers.get,
            "prefs.pin": PrefsHandlers.pin,
            "prefs.forget": PrefsHandlers.forget,
        ]
    }

    static var docStyle: [String: CLIHandler] {
        ["doc.style": PrefsHandlers.docStyle]
    }
}

@MainActor
enum PrefsHandlers {
    static func list(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let records = ctx.coordinator.styles?.sorted ?? []
        return .object([("learning", .bool(ctx.settings.learnAppStyles)), ("apps", .array(records.map { json($0, ctx) }))])
    }

    static func get(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let styles = try store(ctx)
        let query = try DocArgs(req).string("app") ?? ""
        guard let r = styles.find(query) else { throw notKnown(query) }
        return .object([("app", json(r, ctx))])
    }

    static func pin(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let styles = try store(ctx)
        guard let ref = try a.string("from-doc") else { throw .usage("--from-doc is required", hint: "inlay doc list") }
        let (_, e) = try DocHandlers.sessions(ctx).editor(ref)
        let app = try resolve(try a.string("app"), editor: e, styles: styles)
        styles.pin(e.appStyle, for: app)
        return .object([("app", json(styles.record(for: app)!, ctx))])
    }

    static func forget(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let styles = try store(ctx)
        let query = try DocArgs(req).string("app") ?? ""
        guard let r = styles.find(query) else {
            return .object([("app", .string(query)), ("forgot", .bool(false))])
        }
        styles.forget(r.app)
        return .object([("app", .string(r.app.name)), ("forgot", .bool(true))])
    }

    /// `doc style apply|get`.
    static func docStyle(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try DocHandlers.sessions(ctx).editor(try DocHandlers.docRef(a))
        let styles = try store(ctx)
        var pairs: Pairs = [("doc", .string(doc.id)), ("source_app", app(e.sourceApp))]
        if try a.string("action") == "get" {
            let next = e.sourceApp.flatMap { app in styles.style(for: app, learning: ctx.settings.learnAppStyles).map { (app, $0.source) } }
            return .object(pairs + [("style", json(e.appStyle)), ("app_style", next.map { applied($0.0, $0.1) } ?? .null)])
        }
        let app = try resolve(try a.string("app"), editor: e, styles: styles)
        // Asked for by name: the app's rule, else what was learned, even with learning switched off.
        guard let record = styles.record(for: app), let (style, source) = record.style(learning: true) else {
            throw .notFound("Inlay has no style for \(app.name) yet.",
                            hint: "Finish two captures from it the same way, or pin one: inlay prefs pin --app \"\(app.name)\" --from-doc \(doc.id)")
        }
        e.applyAppStyle(style)
        styles.editors[ObjectIdentifier(e), default: AppStyles.EditorState()].applied = e.appStyle
        pairs += [("style", json(e.appStyle)), ("style_applied", applied(app, source))]
        return try await DocHandlers.finish(pairs, a, doc, e)
    }

    // MARK: Captures

    /// A new capture's document: notes the app it came from and, unless `apply` is false (--no-style),
    /// gives it that app's style as the human's captures get it. Returns the result's
    /// `source_app` and `style_applied`. The editor is made only when there's a style to apply.
    static func styleCapture(doc id: String, source: SourceApp?, apply: Bool, _ ctx: CLIContext) -> Pairs {
        let sessions = DocHandlers.sessions(ctx)
        guard let source, let doc = try? sessions.document(id) else { return [("source_app", .null), ("style_applied", .null)] }
        doc.sourceApp = source
        var styled: JSON = .null
        if apply, ctx.coordinator.styles?.style(for: source, learning: ctx.settings.learnAppStyles) != nil, let e = sessions.editor(for: doc),
           let done = ctx.coordinator.autoApplyStyle(to: e, announce: e.scriptIsShown) {
            styled = applied(done.app, done.source)
        }
        return [("source_app", app(source)), ("style_applied", styled)]
    }

    // MARK: Helpers

    private static func store(_ ctx: CLIContext) throws(CLIError) -> AppStyles {
        guard let s = ctx.coordinator.styles else { throw .invalidState("Per-app styles aren't available in this build.") }
        return s
    }

    private static func notKnown(_ query: String) -> CLIError {
        .notFound("Inlay has no styles for \(query.isEmpty ? "that app" : query).", hint: "inlay prefs list")
    }

    /// The app `query` names (one Inlay knows, the document's own, a running or installed app), or
    /// the document's source app when there's no query.
    static func resolve(_ query: String?, editor e: EditorWindowController, styles: AppStyles) throws(CLIError) -> SourceApp {
        guard let query, !query.isEmpty else {
            guard let source = e.sourceApp else {
                throw .usage("This document has no source app (it wasn't captured from one); give --app.", hint: "inlay prefs list")
            }
            return source
        }
        if let r = styles.find(query) { return r.app }
        let q = query.lowercased()
        if let s = e.sourceApp, s.name.lowercased() == q || s.bundleID?.lowercased() == q { return s }
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier?.lowercased() == q || $0.localizedName?.lowercased() == q
        }), let name = running.localizedName {
            return SourceApp(bundleID: running.bundleIdentifier, name: name)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: query) {
            return SourceApp(bundleID: Bundle(url: url)?.bundleIdentifier ?? query, name: FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: ""))
        }
        throw .notFound("No app called \(query).", hint: "Give its bundle id (com.apple.Safari) or its name as it shows in the Dock.")
    }

    static func app(_ a: SourceApp?) -> JSON {
        guard let a else { return .null }
        return .object([("app", .string(a.name)), ("bundle_id", a.bundleID.map { .string($0) } ?? .null)])
    }

    static func applied(_ a: SourceApp, _ source: StyleSource) -> JSON {
        .object([("app", .string(a.name)), ("bundle_id", a.bundleID.map { .string($0) } ?? .null), ("source", .string(source.rawValue))])
    }

    static func json(_ s: AppStyle?) -> JSON {
        guard let s else { return .null }
        return .object([("backdrop", CLIAnnotationCodec.json(s.backdrop)), ("effects", EffectHandlers.json(s.effects))])
    }

    static func status(_ r: AppStyleRecord) -> String {
        if r.pinned != nil { return "pinned" }
        if !r.learns { return "off" }
        return r.learned != nil ? "learned" : "learning"
    }

    static func json(_ r: AppStyleRecord, _ ctx: CLIContext) -> JSON {
        .object([("app", .string(r.app.name)), ("bundle_id", r.app.bundleID.map { .string($0) } ?? .null),
                 ("status", .string(status(r))), ("style", json(r.style(learning: ctx.settings.learnAppStyles)?.style)),
                 ("pinned", json(r.pinned)), ("learned", json(r.learned)), ("finishes", JSON(r.finishes.count)),
                 ("learns", .bool(r.learns)), ("updated", .string(ISO8601DateFormatter().string(from: r.updated)))])
    }
}
