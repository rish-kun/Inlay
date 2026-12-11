import Editor
import Foundation
import InlayProtocol
import Recognition

// `doc redact` (Commands+Redact.swift): the editor's own redaction (`scriptRedact`), so the
// conceals, the one undo step, history and export behave as for the human's Redact. Quiet like
// every doc command: no toast, no popover. Only masked previews leave the app.

extension CLIHandlers {
    static var redact: [String: CLIHandler] {
        ["doc.redact": RedactHandlers.redact]
    }
}

@MainActor
enum RedactHandlers {
    static func redact(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try DocHandlers.sessions(ctx).editor(try DocHandlers.docRef(a))
        let kinds = try kinds(a, default: ctx.settings.redactKinds)
        guard !kinds.isEmpty else {
            throw .usage("Nothing to look for: Settings ▸ Privacy has every kind off", hint: "Pass --kinds, e.g. --kinds all")
        }
        var style: RedactionStyle?
        if let s = try a.string("style") {
            guard let v = RedactionStyle(rawValue: s) else { throw .usage("--style must be one of \(Commands.redactStyles.joined(separator: ", "))") }
            style = v
        }
        let dryRun = try a.flag("dry-run")
        let results: [RedactionFinding]
        do throws(ScriptError) {
            results = try await e.scriptRedact(kinds: kinds, style: style ?? ctx.settings.redactStyle, dryRun: dryRun)
        } catch { throw DocHandlers.error(error) }
        doc.numberAnnotations()
        let findings: [JSON] = results.map { r in
            .object([("kind", .string(r.finding.kind.rawValue)), ("text_preview", .string(r.finding.preview)),
                     ("rect", CLIAnnotationCodec.rect(r.finding.box)),
                     ("annotation", r.annotation.map { .string(doc.annotationID($0.id)) } ?? .null),
                     ("already_hidden", .bool(r.alreadyHidden))])
        }
        let added = results.compactMap(\.annotation).map { JSON.string(doc.annotationID($0.id)) }
        return try await DocHandlers.finish([("findings", .array(findings)), ("added", .array(added)), ("count", JSON(results.count)),
                                             ("dry_run", .bool(dryRun))], a, doc, e)
    }

    /// `--kinds` (or `all`), else Settings ▸ Privacy's.
    static func kinds(_ a: DocArgs, default fallback: Set<SensitiveKind>) throws(CLIError) -> Set<SensitiveKind> {
        guard let names = try a.strings("kinds") else { return fallback }
        var out = Set<SensitiveKind>()
        for n in names.flatMap({ $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }) where !n.isEmpty {
            if n == "all" { out.formUnion(SensitiveKind.allCases); continue }
            guard let k = SensitiveKind(rawValue: n) else {
                throw .usage("Unknown kind \(n): use \(Commands.redactKinds.joined(separator: ", ")) or all")
            }
            out.insert(k)
        }
        return out
    }
}
