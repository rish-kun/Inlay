// `doc redact`: find sensitive text in a document (on device; nothing leaves the Mac) and hide it
// under blur, pixelate or solid-fill conceals, one undo step. Findings come back masked: a result
// never carries a whole secret, so agent transcripts and logs stay safe.

extension Commands {
    /// `SensitiveKind` raw values, in the order the app ranks overlapping matches (names last).
    public static let redactKinds = ["email", "phone", "card", "key", "ip", "iban", "address", "link", "name"]
    /// `RedactionStyle` raw values.
    public static let redactStyles = ["blur", "pixelate", "solid"]

    static let redactCommands: [Command] = [
        Command("doc redact", summary: "Find sensitive text (emails, phone numbers, card numbers, API keys and tokens, IP addresses, IBANs, street addresses, links; names on request) with on-device OCR and hide each one under its own blur, pixelate or solid-fill conceal, as one undo step. Text already hidden by a conceal is reported, not covered twice. Previews are masked (\"sk-…9f2a\"); results never include a whole secret.",
                args: [Arg("doc", .docID, kind: .positional, summary: "Document id (d<N>) or last.", required: true),
                       Arg("kinds", .enum, summary: "What to look for, comma-separated, or all (names included). Default: the kinds on in Settings ▸ Privacy (everything but names at first).",
                           values: redactKinds + ["all"], list: true),
                       Arg("style", .enum, summary: "How to hide it: blur, pixelate or solid (filled with the colour around it). Default: Settings ▸ Privacy's style, else the Blur tool's mode.",
                           values: redactStyles),
                       Arg("dry-run", .bool, summary: "Report what would be hidden without changing the document.", default: false)],
                result: [ResultField("findings", "[{kind, text_preview (masked), rect, annotation: annotation_id|null, already_hidden: bool}] in reading order, rects in document pixels"),
                         ResultField("added", "[annotation_id] (none with --dry-run)"), ResultField("count", "int (findings)"),
                         ResultField("dry_run", "bool")],
                edits: true, handler: .doc, timeoutSeconds: 120,
                examples: ["inlay doc redact d1", "inlay doc redact d1 --dry-run", "inlay doc redact d1 --kinds email,key,card --style pixelate",
                           "inlay doc redact d1 --kinds all --style solid"]),
    ]
}
