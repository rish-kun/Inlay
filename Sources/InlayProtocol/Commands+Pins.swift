// `inlay pin …`: pinned images on screen (made by `doc pin`, or the editor's and the card's Pin)
// as design overlays: see-through, click-through so the app under them takes the clicks, nudged
// into place, locked. Quiet like the rest of the CLI: no toast or pill for an agent's change; the
// pin's own look (its opacity, the dashed click-through outline) is what the human sees.

extension Commands {
    /// What `pin list` and `pin set` say a pin is.
    static let pinShape = "{id (p<N>), frame: rect (global points, top-left of the main display, y down), opacity (0.1 to 1), click_through: bool, locked: bool, difference: bool, zoom}"

    /// `doc pin`'s own flags (Commands.swift adds them to it).
    static let docPinArgs: [Arg] = [
        Arg("opacity", .number, summary: "How opaque the pin is, 0.1 to 1. Default: Settings ▸ Capture ▸ Pins (100% at first).", min: 0.1, max: 1),
        Arg("click-through", .bool, summary: "The pin ignores the mouse, so clicks reach the app under it. Default: Settings ▸ Capture ▸ Pins (off at first). The human gets it back with ⌥⌘P or by holding ⌘ over it."),
    ]

    private static func pinID(_ summary: String, keywords: [String] = []) -> Arg {
        Arg("id", .string, kind: .positional, summary: summary, required: true, keywords: keywords)
    }

    static let pinCommands: [Command] = [
        Command("pin list", summary: "Pinned images on screen, oldest first.",
                result: [ResultField("pins", "[\(pinShape)]")], handler: .system, examples: ["inlay pin list"]),
        Command("pin set", summary: "Change a pin: its opacity, click-through, position (its top-left, in global points), lock or Difference (shown as its difference from the screen under it, so what lines up goes black; needs Screen Recording).",
                args: [pinID("Pin id (p<N>), from pin list or doc pin."),
                       Arg("opacity", .number, summary: "How opaque, 0.1 to 1.", min: 0.1, max: 1),
                       Arg("click-through", .bool, summary: "Ignore the mouse (--click-through), or take it again (--no-click-through)."),
                       Arg("x", .number, summary: "Left edge in global points; with --y.", requires: ["y"]),
                       Arg("y", .number, summary: "Top edge in global points (y down); with --x.", requires: ["x"]),
                       Arg("locked", .bool, summary: "Fix its position against drags, arrow keys and scroll zoom (--locked), or free it (--no-locked). --x/--y still move it."),
                       Arg("difference", .bool, summary: "Show the difference from what's under it (--difference), or the image again (--no-difference).")],
                result: [ResultField("pin", pinShape)], mutates: true, handler: .system,
                examples: ["inlay pin set p1 --opacity 0.5", "inlay pin set p1 --click-through", "inlay pin set p1 --no-click-through",
                           "inlay pin set p1 --x 120 --y 80 --locked", "inlay pin set p1 --difference"]),
        Command("pin close", summary: "Close a pin, or all of them.",
                args: [pinID("Pin id (p<N>), or all.", keywords: ["all"])],
                result: [ResultField("closed", "[pin id]")], mutates: true, handler: .system,
                examples: ["inlay pin close p1", "inlay pin close all"]),
    ]
}
