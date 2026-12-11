// `inlay prefs …` and `doc style`: per-app styles. Inlay learns the look (backdrop and effects) each
// app's captures are finished with; once the last two finished captures from an app looked the
// same, or the user pinned a rule, a new capture from that app starts in that look (captures report
// it as `style_applied`; --no-style skips it). Agents read and pin these instead of being told
// again which background goes with which app.

extension Commands {
    /// An app's styles, as prefs commands show them.
    static let appStyleShape = "{app, bundle_id|null, status: pinned|learned|learning|off, style: {backdrop, effects}|null (what a new capture gets), pinned: {backdrop, effects}|null, learned: {backdrop, effects}|null, finishes: int (kept, newest last), learns: bool, updated: ISO 8601 date}"

    private static func app(required: Bool, _ summary: String = "The app: its bundle id (com.apple.Safari) or name (Safari).") -> Arg {
        Arg("app", .string, summary: summary, required: required)
    }

    static let prefsCommands: [Command] = [
        Command("prefs list", summary: "Every app Inlay has a style for: learned from finished captures, or pinned as a rule. Most recently used first.",
                result: [ResultField("learning", "bool (Settings ▸ Styles ▸ Learn styles per app)"), ResultField("apps", "[\(appStyleShape)]")],
                handler: .system, examples: ["inlay prefs list"]),
        Command("prefs get", summary: "One app's styles, and the style its next capture gets.",
                args: [app(required: true)],
                result: [ResultField("app", appStyleShape)], handler: .system,
                examples: ["inlay prefs get --app Safari", "inlay prefs get --app com.apple.Safari"]),
        Command("prefs pin", summary: "Pin a document's current look (backdrop and effects) as an app's rule: every new capture from it gets that look, whatever is learned. --app defaults to the app the document was captured from.",
                args: [app(required: false, "The app (bundle id or name); default: the document's source app. A name Inlay hasn't seen needs the document's own app."),
                       Arg("from-doc", .docID, summary: "The document whose look to pin.", required: true)],
                result: [ResultField("app", appStyleShape)], mutates: true, handler: .system,
                examples: ["inlay prefs pin --from-doc d1", "inlay prefs pin --app Safari --from-doc d1"]),
        Command("prefs forget", summary: "Forget an app's styles: what was learned, its pinned rule and \"don't learn\".",
                args: [app(required: true)],
                result: [ResultField("app", "string"), ResultField("forgot", "bool (there was something to forget)")], mutates: true, handler: .system,
                examples: ["inlay prefs forget --app Safari"]),
        Command("doc style", summary: "apply: give the document an app's style (pinned, else learned) now, as one undo step, replacing its backdrop and effects. get: the document's source app, its current look and the style that app would get.",
                args: [Arg("action", .enum, kind: .positional, summary: "apply or get.", required: true, values: ["apply", "get"]),
                       Arg("doc", .docID, kind: .positional, summary: "Document id (d<N>) or last.", required: true),
                       app(required: false, "Use this app's style (bundle id or name); default: the document's source app.")],
                result: [ResultField("doc", "doc_id"), ResultField("source_app", "{app, bundle_id}|null"),
                         ResultField("style", "{backdrop, effects} (the document's look, after apply)"),
                         ResultField("style_applied", "{app, bundle_id, source: learned|pinned}|null (apply)"),
                         ResultField("app_style", "{app, bundle_id, source}|null (get: what a new capture from the source app gets)")],
                edits: true, handler: .doc,
                examples: ["inlay doc style apply d1", "inlay doc style apply d1 --app Safari", "inlay doc style get d1"]),
    ]
}
