extension Commands {
    static let animateCommands = [
        Command("animate", summary: "Export a screenshot as a short MP4 or looping GIF. Annotations appear in order. The opening shows the original pixels, including anything under a blur or redaction.",
                args: [Arg("doc", .docID, summary: "Document to animate (d<N> or last). Defaults to last when no file is given."),
                       Arg("file", .path, summary: "Animate an image file instead of a document."),
                       Arg("out", .path, summary: "Write here, or in the default output directory if omitted."),
                       Arg("format", .enum, summary: "Output format. Defaults to MP4 unless --out ends in .gif.", values: ["mp4", "gif"]),
                       Arg("zoom", .bool, summary: "Slowly zoom towards the annotations. Use --no-zoom to keep the frame still.", default: true),
                       Arg("force", .bool, summary: "Overwrite an existing file.", default: false)],
                groups: [ArgGroup(.atMostOne, ["doc", "file"])],
                result: [ResultField("path", "path"), ResultField("format", "mp4|gif"), ResultField("bytes", "int"),
                         ResultField("width", "int"), ResultField("height", "int"), ResultField("fps", "int"), ResultField("duration", "seconds")],
                handler: .doc, timeoutSeconds: WireLimits.longTimeoutSeconds,
                examples: ["inlay animate --out ./steps.mp4", "inlay animate --doc d1 --format gif --no-zoom --out ./steps.gif",
                           "inlay animate --file ./shot.png --out ./shot.mp4"]),
    ]
}
