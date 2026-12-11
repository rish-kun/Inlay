// `inlay layout`: several documents and image files composed into one new document (a grid,
// masonry, a row, a column or a fanned stack), with the frame each image landed in.

extension Commands {
    /// `layout` kinds, as `LayoutKind`'s raw values.
    public static let layoutKinds = ["grid", "masonry", "row", "column", "stack"]

    static let layouts: [Command] = [
        Command("layout", summary: "Combine documents and image files into one new document: a grid, masonry, a row, a column or a fanned stack, on a background. Returns the new document, its size and each image's frame. Documents come first, in the order given, then files.",
                args: [Arg("doc", .docID, summary: "A document to include, as doc export would give it (annotations, crop and backdrop in). Repeat the flag or separate ids with commas.",
                           list: true),
                       Arg("file", .path, summary: "An image file to include. Repeat the flag or separate paths with commas.", list: true),
                       Arg("kind", .enum, summary: "How the images are arranged: uniform grid cells, masonry columns (each image keeps its shape; best for posts and cards), one row of equal heights, one column of equal widths, or a stack of overlapping cards.",
                           values: layoutKinds, default: "grid"),
                       Arg("columns", .int, summary: "Columns for grid and masonry (default: picked from the number of images).", min: 1, max: 12),
                       Arg("gap", .number, summary: "Points between images (in a stack: how far each card steps back).", min: 0, max: 400, default: 24),
                       Arg("padding", .number, summary: "Points from the images to the picture's edge.", min: 0, max: 400, default: 48),
                       Arg("radius", .number, summary: "Each image's corner radius, in points.", min: 0, max: 80, default: 12),
                       Arg("shadow", .number, summary: "Each image's drop shadow.", min: 0, max: 1, default: 0.3),
                       Arg("background", .string, summary: "transparent, a backdrop preset (coral, sonoma, … black; not desktop), a built-in scene builtin:NAME (dunes, ridges, clouds, paper, aurora, bloom), a colour #RRGGBB, or a gradient #RRGGBB,#RRGGBB.",
                           default: "transparent"),
                       backgroundImageArg, unsplashArg, backgroundFinishArg, finishAmountArg,
                       Arg("align", .enum, summary: "Grid: where an image of another shape sits in its cell.", values: ["top", "center", "bottom"],
                           default: "center"),
                       Arg("rotation", .number, summary: "Stack: the backmost card's turn in degrees (clockwise); the cards between turn in proportion.",
                           min: -30, max: 30, default: 4),
                       Arg("max-width", .number, summary: "The widest the picture may be, in points, padding included; the images shrink to fit.",
                           min: 50, max: 20_000),
                       Arg("aspect", .enum, summary: "Aspect ratio of the whole picture (the images centred).", values: backdropAspects, default: "auto"),
                       Arg("show", .bool, summary: "Open the new document in a visible editor and activate the app (otherwise it stays hidden).", default: false),
                       Arg("out", .path, summary: "Also export the new document here (a file, or a folder for the default name)."),
                       Arg("force", .bool, summary: "Overwrite an existing --out file.", default: false)],
                groups: [ArgGroup(.atLeastOne, ["doc", "file"]), ArgGroup(.atMostOne, ["background", "background-image", "unsplash"])],
                result: [ResultField("doc", "doc_id"), ResultField("width", "int (pixels)"), ResultField("height", "int (pixels)"),
                         ResultField("scale", "number (pixels per point: the largest of the inputs', lower only past the 100 MP cap)"),
                         ResultField("kind", "string"), ResultField("columns", "int|null"),
                         ResultField("tiles", "[{source: doc id or file path, rect: [x,y,w,h] pixels in the new document, rotation: degrees}] in input order"),
                         ResultField("attribution", "{text, photographer, photographer_url, photo_url, source, photo_id} (with --unsplash: show it with the image)"),
                         ResultField("export", "{path, width, height, bytes, format} (with --out)")],
                mutates: true, handler: .doc,
                examples: ["inlay layout --file a.png,b.png --kind row --background builtin:paper --background-finish newsprint",
                           "inlay layout --doc d1 --doc d2 --doc d3 --kind masonry --columns 2 --background sonoma",
                           "inlay layout --file a.png,b.png,c.png --kind row --gap 32 --padding 64 --background \"#F4F4F6\" --out ./row.png",
                           "inlay layout --doc d1,d2,d3 --kind stack --rotation 6 --background monterey --aspect 16:9"]),
    ]
}
