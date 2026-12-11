// `inlay guide …`: step-by-step how-to guides made from captures. While a guide is on, each
// capture the human takes becomes its next step; agents add steps themselves with `guide add`
// (their captures stay quiet documents until added). Guides are kept until deleted, and export as
// one tall image, a Markdown folder or a PDF.

extension Commands {
    /// What `guide list` and the others say a guide is.
    static let guideShape = "{id, title, active: bool, steps: [{number, caption, width, height}], updated: ISO 8601}"

    private static let guideID = Arg("guide", .string, summary: "A kept guide's id (g-…), from guide list. Default: the guide that's on, else the most recent.")

    static let guideCommands: [Command] = [
        Command("guide start", summary: "Start a guide: from now on each capture the human takes becomes its next step (agents add theirs with guide add). One guide is on at a time.",
                args: [Arg("title", .string, summary: "The guide's title (default: \"Guide, <date>\").")],
                result: [ResultField("guide", guideShape)], mutates: true, handler: .system,
                examples: ["inlay guide start --title \"Turn on dark mode\""]),
        Command("guide add", summary: "Add a step: a document as exported (annotations, crop and backdrop in), an image file, or the last capture. Goes to the guide that's on.",
                args: [Arg("doc", .docID, summary: "The document to add (last: the one used most recently)."),
                       Arg("file", .path, summary: "An image file to add."),
                       Arg("caption", .string, summary: "The step's caption, e.g. \"Click Share, then Copy Link.\""),
                       guideID],
                groups: [ArgGroup(.atMostOne, ["doc", "file"])],
                result: [ResultField("guide", "string (id)"), ResultField("step", "{number, caption, width, height}"), ResultField("steps", "int")],
                mutates: true, handler: .system,
                examples: ["inlay guide add --doc d1 --caption \"Open Settings from the menu bar.\"", "inlay guide add --caption \"Click Done.\"",
                           "inlay guide add --file ~/Desktop/step.png"]),
        Command("guide list", summary: "The guide that's on (or --guide's) with its steps, and every kept guide.",
                args: [guideID],
                result: [ResultField("guide", "\(guideShape)|null"), ResultField("guides", "[{id, title, steps: int, active: bool, updated}] most recent first")],
                handler: .system, examples: ["inlay guide list", "inlay guide list --guide g-1a2b3c4d"]),
        Command("guide caption", summary: "Set a step's caption.",
                args: [Arg("step", .int, kind: .positional, summary: "The step's number, from 1.", required: true, min: 1),
                       Arg("caption", .string, kind: .positional, summary: "The caption (\"\" clears it).", required: true),
                       guideID],
                result: [ResultField("guide", "string (id)"), ResultField("step", "{number, caption, width, height}")],
                mutates: true, handler: .system, examples: ["inlay guide caption 2 \"Choose Appearance in the sidebar.\""]),
        Command("guide export", summary: "Export a guide: one tall image (title, numbered steps with captions, screenshots on cards of one width), a Markdown folder (guide.md and images/step-01.png …), or a PDF.",
                args: [Arg("format", .enum, summary: "image, markdown or pdf.", required: true, values: ["image", "markdown", "pdf"]),
                       Arg("out", .path, summary: "The file (image: .png/.jpg; pdf: .pdf) or, for markdown, the folder to make.", required: true),
                       Arg("pdf-layout", .enum, summary: "PDF: each step on its own page, or steps flowing down the pages.", values: ["pages", "flow"],
                           default: "pages"),
                       Arg("background", .string, summary: "Image: a backdrop behind the guide's sheet: a preset (coral, sonoma, …), builtin:NAME, #RRGGBB or #RRGGBB,#RRGGBB (default: none, a plain page)."),
                       guideID,
                       Arg("force", .bool, summary: "Overwrite an existing file (markdown: replace the folder's guide.md and images).", default: false)],
                result: [ResultField("guide", "string (id)"), ResultField("format", "string"), ResultField("path", "string"), ResultField("steps", "int"),
                         ResultField("width", "int (image)"), ResultField("height", "int (image)"), ResultField("pages", "int (pdf)"),
                         ResultField("files", "[string] (markdown: guide.md and the pictures)")],
                mutates: true, handler: .system,
                examples: ["inlay guide export --format image --out ~/Desktop/guide.png", "inlay guide export --format markdown --out ~/Desktop/dark-mode",
                           "inlay guide export --format pdf --pdf-layout flow --out ./guide.pdf",
                           "inlay guide export --format image --background sonoma --out ./guide.png"]),
        Command("guide end", summary: "Stop adding captures to the guide that's on. The guide is kept for later export.",
                result: [ResultField("guide", "\(guideShape)|null (null: none was on)")], mutates: true, handler: .system,
                examples: ["inlay guide end"]),
    ]
}
