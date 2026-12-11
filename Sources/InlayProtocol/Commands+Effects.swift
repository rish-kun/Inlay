// `doc effect` and `doc effects`: a document's effects stack (motion blur, grain, dither, …), applied
// to the screenshot under its annotations. A document holds at most one effect of each type, so an
// agent names an effect by its type: the same call adds it the first time and changes it after.

extension Commands {
    /// `ImageEffect.Kind` raw values, in the editor's Add Effect order.
    public static let effectTypes = ["motion-blur", "grain", "dither", "halftone", "chromatic-aberration", "vignette", "focus", "fade"]
    /// `ImageEffect.Palette` raw values.
    public static let ditherPalettes = ["mono", "gray", "color", "retro"]
    /// `ImageEffect.DitherMethod` raw values.
    public static let ditherMethods = ["bayer", "floyd-steinberg"]

    private static let effectFlags: [Arg] = [
        Arg("amount", .number, summary: "Strength: motion-blur 0–100 pt of travel, grain 0–100%, chromatic-aberration 0–20 pt of shift, vignette 0–100%, focus blur 0–40 pt, fade 0–100% gone at the edge.",
            min: 0, max: 100, for: ["motion-blur", "grain", "chromatic-aberration", "vignette", "focus", "fade"]),
        Arg("angle", .number, summary: "Direction in degrees, counterclockwise from pointing right (halftone: the screen's angle, 0–90; fade: the edge it fades toward, 270 = bottom, 90 = top).",
            min: 0, max: 360, for: ["motion-blur", "halftone", "chromatic-aberration", "fade"]),
        Arg("size", .number, summary: "grain 0.5–4 pt, dither pixel 1–8 pt, halftone dot spacing 3–24 pt, vignette clear centre 0–100%, focus dim outside the area 0–80%, fade length 5–100% of the crop.",
            min: 0, max: 100, for: ["grain", "dither", "halftone", "vignette", "focus", "fade"]),
        Arg("rect", .rect, summary: "Focus: the area kept sharp, x,y,w,h in document pixels (default: the middle of the crop).", for: ["focus"]),
        Arg("color", .string, summary: "Fade: what it fades into: background (transparent, so the backdrop shows through; the default), dark, black, white, or #RRGGBB.",
            for: ["fade"]),
        Arg("palette", .enum, summary: "Dither colours: mono (1-bit ink and paper), gray (4 grays), color (64 colours), retro (8 colours).",
            values: ditherPalettes, for: ["dither"]),
        Arg("method", .enum, summary: "Dithering: bayer (ordered, a regular pattern) or floyd-steinberg (error diffusion, organic).",
            values: ditherMethods, for: ["dither"]),
        Arg("enabled", .bool, summary: "Draw the effect; --no-enabled keeps it (and its settings) in the stack without drawing it."),
        Arg("index", .int, summary: "Its place in the stack, 0 = applied first (new effects go last, existing ones stay put).", min: 0),
        Arg("remove", .bool, summary: "Remove this effect from the stack.", default: false),
        Arg("clear", .bool, summary: "Remove every effect (no type).", default: false),
    ]

    /// The settings `--remove` and `--clear` can't be combined with (the app refuses them, with one message).
    public static let effectEdits = ["amount", "angle", "size", "palette", "method", "rect", "color", "enabled", "index"]

    static let effectCommands: [Command] = [
        Command("doc effect", summary: "Add an effect to the screenshot, or change, remove or clear effects (one undo step). One of each type: the first call adds it with that type's defaults, later ones change only the fields given. Effects go under annotations and before the backdrop.",
                args: [doc(), Arg("type", .enum, kind: .positional, summary: "Effect type.", values: effectTypes)] + effectFlags,
                groups: [ArgGroup(.exactlyOne, ["type", "clear"])],
                scopedBy: "type",
                result: [ResultField("effect", "effect {type, index, enabled, amount?, angle?, size?, palette?, method?, rect?, color?} | null (removed or cleared)"),
                         ResultField("effects", "[effect] (the stack, in order)"), ResultField("existed", "bool (it was already in the stack)")],
                edits: true, handler: .doc,
                examples: ["inlay doc effect d1 motion-blur --amount 20 --angle 30",
                           "inlay doc effect d1 grain --amount 35 --size 1.5",
                           "inlay doc effect d1 dither --palette gray --method floyd-steinberg --size 2",
                           "inlay doc effect d1 focus --rect 40,320,880,64 --amount 14 --size 25",
                           "inlay doc effect d1 fade --size 40 --color dark",
                           "inlay doc effect d1 grain --no-enabled", "inlay doc effect d1 vignette --remove", "inlay doc effect d1 --clear"]),
        Command("doc effects", summary: "The document's effects stack, in the order applied.",
                args: [doc()],
                result: [ResultField("doc", "doc_id"), ResultField("effects", "[effect]")], handler: .doc,
                examples: ["inlay doc effects d1"]),
    ]

    private static func doc() -> Arg {
        Arg("doc", .docID, kind: .positional, summary: "Document id (d<N>) or last.", required: true)
    }
}
