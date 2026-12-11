import Annotations
import Editor
import Foundation
import InlayProtocol

// `doc effect` and `doc effects` (Commands+Effects.swift): the effects stack, through the editor's
// own `scriptSetEffects`, so undo, history, the canvas and export behave as for the human's
// edits. Quiet like every doc command: a hidden document stays hidden, nothing animates or toasts.

extension CLIHandlers {
    static var effects: [String: CLIHandler] {
        [
            "doc.effect": EffectHandlers.effect,
            "doc.effects": EffectHandlers.list,
        ]
    }
}

@MainActor
enum EffectHandlers {
    static func effect(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try DocHandlers.sessions(ctx).editor(try DocHandlers.docRef(a))
        var list = e.editorDocument.effects
        let removing = try a.flag("clear") ? "--clear" : try a.flag("remove") ? "--remove" : nil
        if let removing, let given = Commands.effectEdits.first(where: { a.has($0) }) {
            throw .usage("\(removing) can't be combined with --\(given)", hint: "inlay describe doc effect")
        }
        if try a.flag("clear") {
            e.scriptSetEffects([])
            return try await DocHandlers.finish([("effect", .null), ("effects", .array([])), ("existed", .bool(!list.isEmpty))], a, doc, e)
        }
        guard let name = try a.string("type"), let kind = ImageEffect.Kind(rawValue: name) else {
            throw .usage("An effect type is required: \(Commands.effectTypes.joined(separator: ", "))", hint: "inlay describe doc effect")
        }
        let index = list.firstIndex { $0.kind == kind }
        if try a.flag("remove") {
            if let index { list.remove(at: index) }
            e.scriptSetEffects(list)
            return try await DocHandlers.finish([("effect", .null), ("effects", json(e.editorDocument.effects)), ("existed", .bool(index != nil))], a, doc, e)
        }
        var effect = index.map { list[$0] } ?? ImageEffect(kind)
        try set(&effect, from: a)
        if let index { list[index] = effect } else { list.append(effect) }
        if let to = try a.int("index") {
            let moved = list.remove(at: list.firstIndex { $0.id == effect.id }!)
            list.insert(moved, at: min(max(to, 0), list.count))
        }
        e.scriptSetEffects(list)
        let stack = e.editorDocument.effects
        let placed = stack.firstIndex { $0.id == effect.id } ?? 0
        return try await DocHandlers.finish([("effect", json(stack[placed], index: placed)), ("effects", json(stack)), ("existed", .bool(index != nil))], a, doc, e)
    }

    static func list(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let (doc, e) = try DocHandlers.sessions(ctx).editor(try DocHandlers.docRef(a))
        return .object([("doc", .string(doc.id)), ("effects", json(e.editorDocument.effects))])
    }

    /// The flags given, onto `effect`. A value outside the type's own range is refused (with the
    /// range), not clamped: an agent asking for more than there is should hear so.
    static func set(_ effect: inout ImageEffect, from a: DocArgs) throws(CLIError) {
        for spec in effect.kind.parameters {
            guard let v = try a.double(spec.parameter.rawValue) else { continue }
            guard spec.range.contains(v) else {
                throw .usage("--\(spec.parameter.rawValue) for \(effect.kind.rawValue) must be \(format(spec.range.lowerBound))–\(format(spec.range.upperBound))")
            }
            effect.set(spec.parameter, v)
        }
        // Scoping in the command table keeps other types' flags out; this catches what it can't (none today).
        for p in ImageEffect.Parameter.allCases where a.has(p.rawValue) && !effect.kind.parameters.contains(where: { $0.parameter == p }) {
            throw .usage("--\(p.rawValue) doesn't apply to \(effect.kind.rawValue)", hint: "inlay describe doc effect")
        }
        if let p = try a.string("palette") {
            guard let palette = ImageEffect.Palette(rawValue: p) else { throw .usage("--palette must be one of \(Commands.ditherPalettes.joined(separator: ", "))") }
            effect.palette = palette
        }
        if let m = try a.string("method") {
            guard let method = ImageEffect.DitherMethod(rawValue: m) else { throw .usage("--method must be one of \(Commands.ditherMethods.joined(separator: ", "))") }
            effect.method = method
        }
        if let r = try a.rect("rect") {
            guard effect.kind == .focus else { throw .usage("--rect applies to focus", hint: "inlay describe doc effect") }
            guard r.width >= 1, r.height >= 1 else { throw .usage("--rect needs a width and height of at least 1") }
            effect.rect = r
        }
        if let c = try a.string("color") {
            guard effect.kind == .fade else { throw .usage("--color applies to fade", hint: "inlay describe doc effect") }
            effect.color = try fadeColor(c)
        }
        if let on = try a.bool("enabled") { effect.enabled = on }
    }

    /// `background` (nil: transparent), `dark`, or a colour.
    static func fadeColor(_ s: String) throws(CLIError) -> RGBAColor? {
        switch s.lowercased() {
        case "background", "transparent", "none": return nil
        case "dark": return RGBAColor(r: 0.06, g: 0.065, b: 0.09, a: 1)
        default: return try CLIAnnotationCodec.color(s)
        }
    }

    private static func format(_ v: Double) -> String { v.rounded() == v ? String(Int(v)) : String(v) }

    /// An effect as the command line shows it: its type, place and state, and only the settings its type has.
    static func json(_ e: ImageEffect, index: Int) -> JSON {
        var pairs: [(key: String, value: JSON)] = [("type", .string(e.kind.rawValue)), ("index", JSON(index)), ("enabled", .bool(e.enabled))]
        for spec in e.kind.parameters { pairs.append((spec.parameter.rawValue, .number(e[spec.parameter]))) }
        if e.kind == .dither { pairs += [("palette", .string(e.palette.rawValue)), ("method", .string(e.method.rawValue))] }
        if e.kind == .focus { pairs.append(("rect", e.rect.map { CLIAnnotationCodec.rect($0) } ?? .null)) }
        if e.kind == .fade { pairs.append(("color", e.color.map { .string(CLIAnnotationCodec.hex($0)) } ?? .string("background"))) }
        return .object(pairs)
    }

    static func json(_ list: [ImageEffect]) -> JSON {
        .array(list.enumerated().map { json($1, index: $0) })
    }
}
