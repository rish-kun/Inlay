import CoreGraphics
import Foundation
import InlayProtocol
import Pin

// `pin list|set|close` (Commands+Pins.swift), and `doc pin`'s --opacity/--click-through
// (`PinHandlers.options`). Quiet like the rest of the CLI: changes are made without the pin's
// value pill or a toast; the pin itself shows the result.

extension CLIHandlers {
    static var pins: [String: CLIHandler] {
        ["pin.list": PinHandlers.list, "pin.set": PinHandlers.set, "pin.close": PinHandlers.close]
    }
}

@MainActor
enum PinHandlers {
    static var manager: PinManager { .shared }

    static func list(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        ["pins": .array(manager.pins.map(json))]
    }

    static func set(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let pin = try find(a)
        // Checked here, not as an arg group: the table's groups count `--no-click-through` (false) as not given.
        guard ["opacity", "click-through", "x", "locked", "difference"].contains(where: a.has) else {
            throw .usage("Nothing to change", hint: "inlay pin set \(pin.id) --opacity 0.5")
        }
        if let o = try a.double("opacity") { pin.setOpacity(CGFloat(o), announce: false) }
        if let c = try a.bool("click-through") { pin.setClickThrough(c, announce: false) }
        if let x = try a.double("x"), let y = try a.double("y") { pin.move(toCLIOrigin: CGPoint(x: x, y: y)) }
        if let l = try a.bool("locked") { pin.setLocked(l, announce: false) }
        if let d = try a.bool("difference") {
            if d, manager.snapshotBelow == nil { throw .invalidState("Difference isn't available") }
            if d, !CGPreflightScreenCaptureAccess() { throw .permissionDenied(.screenRecording) }
            pin.setDifference(d, announce: false)
        }
        return ["pin": json(pin)]
    }

    static func close(_ req: Request, _ ctx: CLIContext) async throws(CLIError) -> JSON {
        let a = DocArgs(req)
        let targets: [PinWindowController]
        if try a.string("id") == "all" { targets = manager.pins } else { targets = [try find(a)] }
        let ids = targets.map(\.id)
        for p in targets { p.close() }
        return ["closed": .array(ids.map { .string($0) })]
    }

    /// `doc pin`'s flags over Settings' defaults.
    static func options(_ a: DocArgs, _ settings: Settings) throws(CLIError) -> PinOptions {
        var o = settings.pinDefaults
        if let v = try a.double("opacity") { o.opacity = PinGeometry.clampedOpacity(CGFloat(v)) }
        if let v = try a.bool("click-through") { o.clickThrough = v }
        return o
    }

    private static func find(_ a: DocArgs) throws(CLIError) -> PinWindowController {
        let id = try a.string("id") ?? ""
        guard let pin = manager.pin(id: id) else {
            throw .notFound("No pin \(id)", hint: manager.pins.isEmpty ? "Make one with: inlay doc pin d1" : "inlay pin list")
        }
        return pin
    }

    static func json(_ p: PinWindowController) -> JSON {
        .object([("id", .string(p.id)), ("frame", CLIAnnotationCodec.rect(p.cliFrame)),
                 ("opacity", JSON(Double(p.opacity))), ("click_through", .bool(p.clickThrough)),
                 ("locked", .bool(p.locked)), ("difference", .bool(p.difference)),
                 ("zoom", JSON((Double(p.zoom) * 100).rounded() / 100))])
    }
}
