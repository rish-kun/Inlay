import Annotations
import CoreGraphics
import Foundation
import ImageIO
import Imaging
import InlayProtocol

// JSON ↔ Annotation and Backdrop for the CLI (spec §3.4, §3.5): type, flag and palette names,
// size tables. The JSON form mirrors `doc add`'s flags, so what `doc annotations` prints can be
// fed back as args.

/// Typed reads of a request's args (wire names), failing with `usage` on a wrong type.
struct DocArgs {
    let args: JSON

    init(_ request: Request) { args = request.args }
    init(json: JSON) { args = json }

    func value(_ name: String) -> JSON? {
        guard let v = args[Arg.wireName(name)], !v.isNull else { return nil }
        return v
    }

    func has(_ name: String) -> Bool { value(name) != nil }

    func string(_ name: String) throws(CLIError) -> String? {
        guard let v = value(name) else { return nil }
        guard let s = v.string else { throw .usage("--\(name) must be a string") }
        return s
    }

    func double(_ name: String) throws(CLIError) -> Double? {
        guard let v = value(name) else { return nil }
        guard let d = v.double, d.isFinite else { throw .usage("--\(name) must be a number") }
        return d
    }

    func int(_ name: String) throws(CLIError) -> Int? {
        guard let v = value(name) else { return nil }
        guard let i = v.int else { throw .usage("--\(name) must be a whole number") }
        return i
    }

    func bool(_ name: String) throws(CLIError) -> Bool? {
        guard let v = value(name) else { return nil }
        guard let b = v.bool else { throw .usage("--\(name) must be true or false") }
        return b
    }

    func flag(_ name: String) throws(CLIError) -> Bool { try bool(name) ?? false }

    func point(_ name: String) throws(CLIError) -> CGPoint? {
        guard let v = value(name) else { return nil }
        guard let d = v.doubles, d.count == 2, d.allSatisfy(\.isFinite) else { throw .usage("--\(name) must be a point x,y") }
        return CGPoint(x: d[0], y: d[1])
    }

    func rect(_ name: String) throws(CLIError) -> CGRect? {
        guard let v = value(name) else { return nil }
        guard let d = v.doubles, d.count == 4, d.allSatisfy(\.isFinite), d[2] > 0, d[3] > 0 else {
            throw .usage("--\(name) must be a rect x,y,w,h with a positive size")
        }
        return CGRect(x: d[0], y: d[1], width: d[2], height: d[3])
    }

    func points(_ name: String) throws(CLIError) -> [CGPoint]? {
        guard let v = value(name) else { return nil }
        guard let items = v.array else { throw .usage("--\(name) must be a list of points") }
        var out: [CGPoint] = []
        for item in items {
            guard let d = item.doubles, d.count == 2, d.allSatisfy(\.isFinite) else { throw .usage("--\(name) must be points \"x,y x,y …\"") }
            out.append(CGPoint(x: d[0], y: d[1]))
        }
        return out
    }

    func strings(_ name: String) throws(CLIError) -> [String]? {
        guard let v = value(name) else { return nil }
        if let s = v.string { return [s] }
        guard let items = v.array else { throw .usage("--\(name) must be a list") }
        var out: [String] = []
        for item in items {
            guard let s = item.string else { throw .usage("--\(name) must be a list of strings") }
            out.append(s)
        }
        return out
    }

    /// `value` as one of `names`, mapped to the matching case.
    func choice<T>(_ name: String, _ names: [String], _ cases: [T]) throws(CLIError) -> T? {
        guard let s = try string(name) else { return nil }
        guard let i = names.firstIndex(of: s) else { throw .usage("--\(name) must be one of \(names.joined(separator: ", "))") }
        return cases[i]
    }
}

enum CLIAnnotationCodec {
    // MARK: Names

    static let arrowKinds = ["straight", "curved", "double", "hand-drawn"]
    static let arrowCases: [ArrowKind] = [.straight, .curved, .double, .handDrawn]
    static let lineNames = ["solid", "dashed"]
    static let lineCases: [LineStyle] = [.solid, .dashed]
    static let fillNames = ["none", "hand-drawn", "translucent", "opaque"]
    static let fillCases: [FillMode] = [.none, .handDrawn, .translucent, .opaque]
    static let textStyles = ["plain", "background", "outline"]
    static let textCases: [TextStyle] = [.plain, .background, .outline]
    static let concealNames = ["blur", "blur-text", "pixelate", "pixelate-text", "erase", "erase-text"]
    static let concealCases: [ConcealMode] = [.blur, .blurText, .pixelate, .pixelateText, .erase, .eraseText]
    static let aspectCases = Backdrop.Aspect.allCases
    static let gradientKinds = Backdrop.GradientKind.allCases.map(\.rawValue)

    static func name<T: Equatable>(_ value: T, _ cases: [T], _ names: [String]) -> String {
        cases.firstIndex(of: value).map { names[$0] } ?? names[0]
    }

    /// The `doc add` type of a shape.
    static func typeName(_ s: Shape) -> String {
        switch s {
        case .arrow: "arrow"
        case .line: "line"
        case .rect: "rect"
        case .oval: "oval"
        case .text: "text"
        case .counter: "counter"
        case .highlight: "highlight"
        case .spotlight: "spotlight"
        case .conceal: "blur"
        case .magnifier: "magnifier"
        case .ruler: "ruler"
        case .freehand: "freehand"
        case .image: "image"
        }
    }

    // MARK: Colours

    /// `#RRGGBB`, `#RRGGBBAA`, or a palette name (the highlighter's palette for highlights).
    static func color(_ s: String, highlighter: Bool = false) throws(CLIError) -> RGBAColor {
        let lower = s.lowercased()
        if highlighter, let i = Commands.highlighterPalette.firstIndex(of: lower) { return RGBAColor.highlighterPalette[i] }
        if let i = Commands.palette.firstIndex(of: lower) { return RGBAColor.palette[i] }
        if !highlighter, let i = Commands.highlighterPalette.firstIndex(of: lower) { return RGBAColor.highlighterPalette[i] }
        guard lower.hasPrefix("#"), lower.count == 7 || lower.count == 9, let v = UInt64(lower.dropFirst(), radix: 16) else {
            throw .usage("\(s) isn't a colour: use #RRGGBB, #RRGGBBAA or one of \(Commands.palette.joined(separator: " "))")
        }
        let rgba = lower.count == 7 ? (v << 8) | 0xFF : v
        func c(_ shift: UInt64) -> Double { Double((rgba >> shift) & 0xFF) / 255 }
        return RGBAColor(r: c(24), g: c(16), b: c(8), a: c(0))
    }

    static func hex(_ c: RGBAColor) -> String {
        func b(_ v: Double) -> String {
            let s = String(Int((min(max(v, 0), 1) * 255).rounded()), radix: 16, uppercase: true)
            return s.count == 1 ? "0" + s : s
        }
        return "#" + b(c.r) + b(c.g) + b(c.b) + (c.a < 0.999 ? b(c.a) : "")
    }

    // MARK: Numbers

    /// Rounded to 1/1000 so float noise doesn't show.
    static func num(_ v: CGFloat) -> JSON { .number((Double(v) * 1000).rounded() / 1000) }
    static func point(_ p: CGPoint) -> JSON { .array([num(p.x), num(p.y)]) }
    static func rect(_ r: CGRect) -> JSON {
        guard !r.isNull, !r.isInfinite else { return .null }
        return .array([num(r.minX), num(r.minY), num(r.width), num(r.height)])
    }
    static func size(_ s: CGSize) -> JSON { .array([num(s.width), num(s.height)]) }

    // MARK: Annotation → JSON

    /// The §3.4 JSON form, with `bounds`.
    static func json(_ a: Annotation, id: String, scale: CGFloat) -> JSON {
        var o: [(key: String, value: JSON)] = [("id", .string(id)), ("type", .string(typeName(a.shape)))]
        let s = a.style
        let color: JSON = .string(hex(s.color)), size = JSON(s.sizeStep)
        let line: JSON = .string(name(s.line, lineCases, lineNames))
        switch a.shape {
        case .arrow(let f, let t, let c):
            o += [("from", point(f)), ("to", point(t)), ("via", c.map(point) ?? .null),
                  ("kind", .string(name(s.arrow, arrowCases, arrowKinds))), ("line", line), ("color", color), ("size", size)]
        case .line(let f, let t):
            o += [("from", point(f)), ("to", point(t)), ("line", line), ("color", color), ("size", size)]
        case .rect(let r), .oval(let r):
            o += [("rect", rect(r)), ("fill", .string(name(s.fill, fillCases, fillNames))), ("line", line), ("color", color), ("size", size)]
        case .text(let origin, let string):
            o += [("at", point(origin)), ("text", .string(string)), ("style", .string(name(s.text, textCases, textStyles))),
                  ("color", color), ("size", size)]
        case .counter(let c, let n):
            o += [("at", point(c)), ("number", JSON(n)), ("color", color), ("size", size)]
        case .highlight(let r):
            o += [("rect", rect(r)), ("color", color)]
        case .spotlight(let r, let oval):
            o += [("rect", rect(r)), ("oval", .bool(oval))]
        case .conceal(let r, let mode, let regions):
            o += [("rect", rect(r)), ("mode", .string(name(mode, concealCases, concealNames))), ("size", size)]
            if mode.isTextOnly { o.append(("words", JSON(regions.count))) }
        case .magnifier(let c, let radius, let zoom):
            o += [("at", point(c)), ("radius", num(radius)), ("zoom", num(zoom)), ("color", color), ("size", size)]
        case .ruler(let f, let t, let label):
            o += [("from", point(f)), ("to", point(t)), ("label", .string(label)), ("color", color)]
        case .freehand(let pts):
            o += [("points", .array(pts.map(point))), ("line", line), ("color", color), ("size", size)]
        case .image(_, let r):
            o += [("rect", rect(r))]
        }
        o.append(("bounds", rect(AnnotationGeometry.bounds(a, scale: scale))))
        return .object(o)
    }

    // MARK: Args → Annotation

    /// Style flags given for an annotation of `type`, over `base`.
    private static func styled(_ base: AnnotationStyle, type: String, _ a: DocArgs) throws(CLIError) -> AnnotationStyle {
        var s = base
        if let c = try a.string("color") { s.color = try color(c, highlighter: type == "highlight") }
        if let n = try a.int("size") {
            guard (0...7).contains(n) else { throw .usage("--size must be 0…7") }
            s.sizeStep = n
        }
        if let v = try a.choice("line", lineNames, lineCases) { s.line = v }
        if let v = try a.choice("fill", fillNames, fillCases) { s.fill = v }
        if let v = try a.choice("kind", arrowKinds, arrowCases) { s.arrow = v }
        if let v = try a.choice("style", textStyles, textCases) { s.text = v }
        if let v = try a.choice("mode", concealNames, concealCases) { s.conceal = v }
        if let v = try a.bool("oval") { s.spotlightOval = v }
        return s
    }

    /// The control point of a curved arrow drawn without `--via`: a gentle bend about the midpoint.
    static func gentleBend(from f: CGPoint, to t: CGPoint) -> CGPoint {
        let mid = CGPoint(x: (f.x + t.x) / 2, y: (f.y + t.y) / 2)
        let dx = t.x - f.x, dy = t.y - f.y
        // A sixth of the length, to the left of the direction of travel.
        return CGPoint(x: mid.x + dy / 6, y: mid.y - dx / 6)
    }

    static func rulerLabel(from f: CGPoint, to t: CGPoint, scale: CGFloat, points: Bool) -> String {
        RulerScanner.label(pixels: Int(hypot(t.x - f.x, t.y - f.y).rounded()), scale: scale, points: points)
    }

    /// The annotation `doc add` makes (not `image`, which needs its picture). Defaults are
    /// `AnnotationStyle.default` (yellow for highlights), so agent runs reproduce.
    static func make(type: String, _ a: DocArgs, scale: CGFloat, nextCounter: Int) throws(CLIError) -> Annotation {
        func need<T>(_ v: T?, _ flag: String) throws(CLIError) -> T {
            guard let v else { throw .usage("\(type) needs --\(flag)") }
            return v
        }
        var base = AnnotationStyle.default
        if type == "highlight" { base.color = RGBAColor.highlighterPalette[0] }
        var style = try styled(base, type: type, a)
        let shape: Shape
        switch type {
        case "arrow":
            let f = try need(a.point("from"), "from"), t = try need(a.point("to"), "to")
            let via = try a.point("via")
            let control = via ?? (style.arrow == .curved ? gentleBend(from: f, to: t) : nil)
            shape = .arrow(from: f, to: t, control: control)
        case "line":
            shape = .line(from: try need(a.point("from"), "from"), to: try need(a.point("to"), "to"))
        case "rect": shape = .rect(try need(a.rect("rect"), "rect"))
        case "oval": shape = .oval(try need(a.rect("rect"), "rect"))
        case "text":
            let text = try need(a.string("text"), "text")
            guard !text.isEmpty else { throw .usage("--text can't be empty") }
            shape = .text(origin: try need(a.point("at"), "at"), string: text)
        case "counter":
            shape = .counter(center: try need(a.point("at"), "at"), number: try a.int("number") ?? nextCounter)
        case "highlight": shape = .highlight(try need(a.rect("rect"), "rect"))
        case "spotlight": shape = .spotlight(try need(a.rect("rect"), "rect"), oval: style.spotlightOval)
        case "blur": shape = .conceal(try need(a.rect("rect"), "rect").integral, mode: style.conceal, regions: [])
        case "magnifier":
            let zoom = try a.double("zoom").map { CGFloat($0) } ?? style.magnifierZoom
            shape = .magnifier(center: try need(a.point("at"), "at"), radius: CGFloat(try need(a.double("radius"), "radius")), zoom: zoom)
        case "ruler":
            let f = try need(a.point("from"), "from"), t = try need(a.point("to"), "to")
            let inPoints = try a.string("units") == "pt"
            let label = try a.string("label") ?? rulerLabel(from: f, to: t, scale: scale, points: inPoints)
            shape = .ruler(from: f, to: t, label: label)
        case "freehand":
            let pts = try need(a.points("points"), "points")
            guard pts.count >= 2 else { throw .usage("--points needs at least 2 points") }
            shape = try a.flag("recognize") ? (ShapeRecognizer.recognize(pts) ?? .freehand(pts)) : .freehand(pts)
        default:
            throw .usage("Unknown annotation type \(type)")
        }
        if case .conceal(_, let mode, _) = shape { style.conceal = mode }
        return Annotation(id: UUID(), shape: shape, style: style)
    }

    /// `a` with the geometry and style flags given; only those change.
    static func updated(_ a: Annotation, _ args: DocArgs, scale: CGFloat) throws(CLIError) -> Annotation {
        let type = typeName(a.shape)
        var out = a
        out.style = try styled(a.style, type: type, args)
        let s = out.style
        switch a.shape {
        case .arrow(let f, let t, let c):
            let nf = try args.point("from") ?? f, nt = try args.point("to") ?? t
            var control = try args.point("via") ?? c
            if args.has("kind") {
                if s.arrow == .curved, control == nil { control = gentleBend(from: nf, to: nt) }
                if s.arrow != .curved, !args.has("via") { control = nil }
            }
            out.shape = .arrow(from: nf, to: nt, control: control)
        case .line(let f, let t):
            out.shape = .line(from: try args.point("from") ?? f, to: try args.point("to") ?? t)
        case .rect(let r): out.shape = .rect(try args.rect("rect") ?? r)
        case .oval(let r): out.shape = .oval(try args.rect("rect") ?? r)
        case .text(let o, let string):
            let text = try args.string("text") ?? string
            guard !text.isEmpty else { throw .usage("--text can't be empty") }
            out.shape = .text(origin: try args.point("at") ?? o, string: text)
            if args.has("at") { out.textAnchor = nil }
        case .counter(let c, let n):
            out.shape = .counter(center: try args.point("at") ?? c, number: try args.int("number") ?? n)
        case .highlight(let r): out.shape = .highlight(try args.rect("rect") ?? r)
        case .spotlight(let r, let oval): out.shape = .spotlight(try args.rect("rect") ?? r, oval: try args.bool("oval") ?? oval)
        case .conceal(let r, let mode, let regions):
            let nr = try args.rect("rect")?.integral ?? r
            let nm = args.has("mode") ? s.conceal : mode
            out.shape = .conceal(nr, mode: nm, regions: nr == r && nm.isTextOnly == mode.isTextOnly ? regions : [])
            out.style.conceal = nm
        case .magnifier(let c, let radius, let zoom):
            var z = zoom
            if let v = try args.double("zoom") { z = CGFloat(v) } else if args.has("size") { z = s.magnifierZoom }
            out.shape = .magnifier(center: try args.point("at") ?? c, radius: try args.double("radius").map { CGFloat($0) } ?? radius, zoom: z)
        case .ruler(let f, let t, let label):
            let nf = try args.point("from") ?? f, nt = try args.point("to") ?? t
            var l = try args.string("label") ?? label
            if !args.has("label"), args.has("from") || args.has("to") || args.has("units") {
                let units = try args.string("units")
                let inPoints = units == "pt" || (units == nil && label.hasSuffix(" pt"))
                l = rulerLabel(from: nf, to: nt, scale: scale, points: inPoints)
            }
            out.shape = .ruler(from: nf, to: nt, label: l)
        case .freehand(let pts):
            if let p = try args.points("points") {
                guard p.count >= 2 else { throw .usage("--points needs at least 2 points") }
                out.shape = .freehand(p)
            } else {
                out.shape = .freehand(pts)
            }
        case .image(let asset, let r):
            out.shape = .image(asset: asset, rect: try args.rect("rect") ?? r)
        }
        return out
    }

    // MARK: Backdrop

    static func presetName(_ fill: Backdrop.Fill) -> String? {
        Backdrop.presets.firstIndex(of: fill).map { Commands.backdropPresets[$0] }
    }

    static func json(_ b: Backdrop?) -> JSON {
        guard let b else { return .null }
        var o: [(key: String, value: JSON)] = []
        if case .wallpaper(let blur) = b.fill {
            o += [("desktop", true), ("blur", num(blur))]
        } else if let preset = presetName(b.fill) {
            o.append(("preset", .string(preset)))
        } else {
            switch b.fill {
            case .solid(let c): o.append(("color", .string(hex(c))))
            case .gradient(let kind, let c1, let c2):
                o += [("gradient", .array([.string(hex(c1)), .string(hex(c2))])), ("gradient_kind", .string(kind.rawValue))]
            case .mesh(let cs): o.append(("mesh", .array(cs.map { .string(hex($0)) })))
            case .image(let path): o.append(("image", .string(path)))
            case .wallpaper: break
            }
        }
        o += [("padding", num(b.padding)), ("shadow", num(b.shadow)), ("inset", num(b.inset)), ("radius", num(b.outerRadius)),
              ("inner_radius", num(b.innerRadius)), ("aspect", .string(name(b.aspect, aspectCases, Commands.backdropAspects))),
              ("balance", .bool(b.autoBalance))]
        return .object(o)
    }

    /// `current` with the backdrop flags given; unspecified fields keep their values.
    static func backdrop(_ current: Backdrop, _ a: DocArgs) throws(CLIError) -> Backdrop {
        var b = current
        if let name = try a.string("preset") {
            guard let i = Commands.backdropPresets.firstIndex(of: name) else { throw .usage("Unknown preset \(name)") }
            b.fill = Backdrop.presets[i]
        }
        if let c = try a.string("color") { b.fill = .solid(try color(c)) }
        if let cs = try a.strings("gradient") {
            guard cs.count == 2 else { throw .usage("--gradient takes two colours C1,C2") }
            let kind = try a.choice("gradient-kind", gradientKinds, Backdrop.GradientKind.allCases) ?? .diagonal
            b.fill = .gradient(kind, try color(cs[0]), try color(cs[1]))
        }
        if let cs = try a.strings("mesh") {
            guard cs.count == 4 else { throw .usage("--mesh takes four colours") }
            var colors: [RGBAColor] = []
            for c in cs { colors.append(try color(c)) }
            b.fill = .mesh(colors)
        }
        if let path = try a.string("image") {
            guard FileManager.default.isReadableFile(atPath: path) else { throw .notFound("No readable file at \(path)") }
            // An unreadable picture would fall back to a plain fill with a toast; say so here instead.
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), CGImageSourceGetCount(src) > 0 else {
                throw .io("\(path) isn't an image Inlay can read")
            }
            b.fill = .image(path: path)
        }
        if try a.flag("desktop") { b.fill = .wallpaper(blur: min(max(try a.double("blur") ?? 0.5, 0), 1)) }
        func clamp(_ v: Double?, _ hi: Double) -> CGFloat? { v.map { CGFloat(min(max($0, 0), hi)) } }
        if let v = clamp(try a.double("padding"), 200) { b.padding = v }
        if let v = try a.double("shadow") { b.shadow = min(max(v, 0), 1) }
        if let v = clamp(try a.double("inset"), 60) { b.inset = v }
        if let v = clamp(try a.double("radius"), 40) { b.outerRadius = v }
        if let v = clamp(try a.double("inner-radius"), 40) { b.innerRadius = v }
        if let v = try a.choice("aspect", Commands.backdropAspects, aspectCases) { b.aspect = v }
        if let v = try a.bool("balance") { b.autoBalance = v }
        return b
    }
}
