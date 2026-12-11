// Before and after: `inlay diff` compares two images (documents, kept captures or files) and says
// what changed, as boxes an agent can act on; `inlay capture after` takes the same area (or window)
// as an earlier capture again and compares the two in one call.

extension Commands {
    /// `diff --mode` values, as `CompareMode`'s raw values.
    public static let compareModes = ["side", "stacked", "slider", "difference", "onion"]
    /// `diff --align`, as `DiffAlignment`'s raw values.
    public static let compareAlignments = ["top-left", "center", "scale"]

    /// The flags `diff` and `capture after` share: what counts as a change, and the picture.
    private static let diffFlags: [Arg] = [
        Arg("threshold", .int, summary: "A pixel changed when a channel moved by more than this (0–255). The default ignores antialiasing and colour noise; 0 reports every changed bit.",
            min: 0, max: 255, default: 24),
        Arg("min-area", .int, summary: "Drop regions with fewer changed pixels than this (specks).", min: 1, max: 1_000_000, default: 8),
        Arg("merge", .int, summary: "Changes this many pixels apart or closer join into one region (a changed line of text is one box).",
            min: 0, max: 500, default: 8),
        Arg("align", .enum, summary: "How images of different sizes line up: from the top-left, centred, or the after image scaled to the before's size.",
            values: compareAlignments, default: "top-left"),
        Arg("mode", .enum, summary: "Also make a comparison picture as a new document: side by side, stacked, a slider still, the difference highlighted, or an onion-skin blend.",
            values: compareModes),
        Arg("labels", .bool, summary: "Caption the picture Before and After (side, stacked, slider, onion).", default: true),
        Arg("position", .number, summary: "Slider: where the divider sits, 0 (all after) to 1 (all before), from the left.", min: 0, max: 1, default: 0.5),
        Arg("opacity", .number, summary: "Onion skin: the after image's opacity over the before.", min: 0, max: 1, default: 0.5),
        Arg("background", .enum, summary: "Behind side-by-side and stacked pictures.", values: ["light", "dark", "transparent"], default: "light"),
    ]

    private static let diffResult: [ResultField] = [
        ResultField("width", "int (comparison canvas, pixels)"), ResultField("height", "int"),
        ResultField("before_size", "[w,h] pixels"), ResultField("after_size", "[w,h] pixels"),
        ResultField("changed_percent", "number (changed pixels in the regions, % of the canvas, 3 decimals)"),
        ResultField("changed_pixels", "int"),
        ResultField("regions", "[{x, y, w, h, pixels}] canvas pixels from the top-left (the before image's pixels when sizes match and --align top-left), top to bottom"),
        ResultField("identical", "bool (no regions and the same size)"), ResultField("size_mismatch", "bool"),
        ResultField("threshold", "int"), ResultField("min_area", "int"), ResultField("merge", "int"), ResultField("align", "string"),
    ]

    private static let pictureResult: [ResultField] = [
        ResultField("compare_doc", "doc_id (with --mode: the comparison picture, a new hidden document; doc preview shows it)"),
        ResultField("compare_size", "[w,h] (with --mode)"),
        ResultField("export", "{path, width, height, bytes, format} (with --out)"),
        ResultField("gif", "{path, width, height, frames} (with --gif)"),
    ]

    static let diffCommands: [Command] = [
        Command("diff", summary: "Compare a before and an after image: changed pixels as boxes, the changed percentage, and whether they're identical. Each side is a document (d<N>, last), a kept capture (latest, latest~N, an id) or, with --file, an image file. Optionally makes a comparison picture (--mode) or opens the Compare window (--open).",
                args: [Arg("before", .string, kind: .positional, summary: "The before image: d<N>, last, latest, latest~N or a history id. Leave out to use the first --file."),
                       Arg("after", .string, kind: .positional, summary: "The after image, likewise. Leave out to use a --file."),
                       Arg("file", .path, summary: "An image file, filling in the before (then the after) not given as a positional. Repeat for both.",
                           list: true, maxCount: 2)]
                    + diffFlags
                    + [Arg("out", .path, summary: "Write the comparison picture here (a file, or a folder for the default name); implies --mode side unless given."),
                       Arg("force", .bool, summary: "Overwrite an existing --out or --gif file.", default: false),
                       Arg("gif", .path, summary: "Also write the slider sweeping across and back as a looping GIF (at most 960 px)."),
                       Arg("show", .bool, summary: "Open the comparison document in a visible editor (with --mode).", default: false),
                       Arg("open", .bool, summary: "Open the pair in the Compare window for the human, in --mode (default slider), and activate the app.", default: false)],
                result: [ResultField("before", "string (the ref given)"), ResultField("after", "string")] + diffResult + pictureResult,
                mutates: true, handler: .doc,
                examples: ["inlay diff d1 d2",
                           "inlay diff latest~1 latest --threshold 40 --min-area 20",
                           "inlay diff --file before.png --file after.png --mode difference --out ./diff.png",
                           "inlay diff d1 --file after.png --mode slider --position 0.4 --gif ./sweep.gif",
                           "inlay diff d1 d2 --open"]),
        Command("capture after", summary: "Capture the same area (or window) as an earlier capture again, quietly, and compare: the new document plus the diff against the earlier one. The earlier capture is --of, else the latest one taken this run.",
                args: [Arg("of", .string, summary: "The earlier capture: its document (d<N>, last) or kept capture id (latest, latest~N, an id). Default: the latest capture this run."),
                       Arg("out", .path, summary: "Write the new capture here (default: <doc>-<n>.png in the output directory)."),
                       Arg("file", .bool, summary: "Write the new capture's image file; --no-file only makes the document.", default: true),
                       Arg("delay", .duration, summary: "Wait this many seconds first (for a page to settle).", min: 0, max: 60, default: 0),
                       Arg("cursor", .bool, summary: "Include the pointer.", default: false),
                       Arg("history", .bool, summary: "Keep the capture in capture history (when that setting is on).", default: true),
                       Arg("compare-out", .path, summary: "Write the comparison picture here (implies --mode difference unless given)."),
                       Arg("force", .bool, summary: "Overwrite existing --out, --compare-out or --gif files.", default: false),
                       Arg("gif", .path, summary: "Also write a slider sweep GIF of the pair."),
                       Arg("show", .bool, summary: "Open the new capture in a visible editor.", default: false),
                       Arg("open", .bool, summary: "Open the pair in the Compare window for the human.", default: false)]
                    + diffFlags,
                result: [ResultField("capture", "history_id|null"), ResultField("doc", "doc_id (the new capture)"), ResultField("path", "path|null"),
                         ResultField("rect", "rect (screen points captured)"), ResultField("window", "{id, app, title} (when the earlier capture was a window)"),
                         ResultField("before", "{doc, capture} (the earlier capture compared against)"),
                         ResultField("diff", "{width, height, before_size, after_size, changed_percent, changed_pixels, regions, identical, size_mismatch, …} as diff gives")]
                    + pictureResult,
                mutates: true, handler: .capture,
                examples: ["inlay capture after",
                           "inlay capture after --of d1 --mode difference",
                           "inlay capture after --of latest~1 --no-file --threshold 32 --compare-out ./diff.png"]),
    ]
}
