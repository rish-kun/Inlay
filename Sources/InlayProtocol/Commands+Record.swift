// `inlay record …`: screen recordings for agents. `record start` begins recording a display, an area
// or a window and answers at once with an id; `record stop` ends it and writes the MP4 (and a GIF
// with --gif). Quiet like the captures: nothing shows unless --show, but the menu-bar icon always
// shows that the screen is being recorded. A recording stops by itself after --max-seconds.

extension Commands {
    /// What `record stop` and `record status` say a recording is.
    static let recordingShape = "{id, state: recording|paused|ended, origin: agent|user, elapsed (s), max_seconds|null, target: {kind: display|area|window, rect (global points), display, window_id|null}}"

    private static func recordID(_ summary: String) -> Arg {
        Arg("id", .string, kind: .positional, summary: summary)
    }

    static let recordCommands: [Command] = [
        Command("record start", summary: "Start recording the screen to an MP4 and answer at once with the recording's id: a whole display (the pointer's by default), an area (--rect, or --from/--to; with --display N relative to that display) or one window (--window-id, from windows list). Inlay's own windows are never in it. Stops by itself after --max-seconds.",
                args: [Arg("display", .int, summary: "The display: main, mouse, an index from 1 (displays list) or a CGDirectDisplayID; with --rect/--from/--to, they're read relative to its top-left.",
                           keywords: ["main", "mouse"], min: 1),
                       Arg("rect", .rect, summary: "Area x,y,w,h in points (global, or relative to --display)."),
                       Arg("from", .point, summary: "One corner X,Y of the area; with --to.", requires: ["to"]),
                       Arg("to", .point, summary: "The opposite corner X,Y; with --from. Any order.", requires: ["from"]),
                       Arg("window-id", .int, summary: "Record this window alone (its id from windows list); it follows the window when it moves.", min: 0),
                       Arg("fps", .int, summary: "Frames per second.", min: 5, max: 60, default: 30),
                       Arg("codec", .enum, summary: "h264 plays everywhere; hevc makes smaller files.", values: ["h264", "hevc"], default: "h264"),
                       Arg("cursor", .bool, summary: "Show the pointer.", default: true),
                       Arg("clicks", .bool, summary: "Draw a ring at each mouse click.", default: false),
                       Arg("keys", .bool, summary: "Show shortcuts pressed (⌘C, ⇧⌘4, Return…; never typed text) in a pill at the bottom. Needs Accessibility; without it the recording has none and `warnings` says so.",
                           default: false),
                       Arg("audio", .enum, summary: "Sound to record: the system's output, the microphone (asks for access the first time), both, or none.",
                           values: ["none", "mic", "system", "both"], default: "none"),
                       Arg("max-seconds", .duration, summary: "Stop by itself after this many seconds of recording; `record stop` then collects it.",
                           min: 1, max: 3600, default: 120),
                       Arg("show", .bool, summary: "Show the recording controls (and an outline round an area) on screen; otherwise nothing shows but the menu-bar icon.",
                           default: false)],
                groups: [ArgGroup(.atMostOne, ["rect", "from", "window-id"]), ArgGroup(.atMostOne, ["window-id", "display"])],
                result: [ResultField("id", "string (r<N>)"), ResultField("target", "{kind: display|area|window, rect (global points), display, window_id|null}"),
                         ResultField("width", "int (video pixels)"), ResultField("height", "int (video pixels)"), ResultField("fps", "int"),
                         ResultField("audio", "none|mic|system|both (what is actually recorded)"), ResultField("keys", "bool (shortcuts are shown)"),
                         ResultField("clicks", "bool"), ResultField("max_seconds", "number"), ResultField("warnings", "[string]")],
                mutates: true, handler: .system,
                examples: ["inlay record start", "inlay record start --rect 100,120,1280,720 --clicks --keys",
                           "inlay record start --window-id 4242 --max-seconds 30", "inlay record start --display 2 --audio system --fps 60"]),
        Command("record stop", summary: "Stop the recording (the running one, or ID) and write it: --out PATH (a file or a folder), else the output directory. --gif also writes a GIF beside it. A recording that already ended (its --max-seconds, or the user stopped it) is collected the same way.",
                args: [recordID("The recording's id (r<N>); default: the agent's running recording, else the last one that ended."),
                       Arg("out", .path, summary: "Write the MP4 here (default: <id>-<n>.mp4 in the output directory); a .gif PATH with --gif names the GIF instead."),
                       Arg("force", .bool, summary: "Overwrite existing files.", default: false),
                       Arg("gif", .bool, summary: "Also write a GIF (looping forever) beside the MP4.", default: false),
                       Arg("gif-fps", .int, summary: "The GIF's frames per second.", min: 10, max: 30, default: 15, requires: ["gif"]),
                       Arg("gif-width", .int, summary: "The GIF's width in pixels (height follows; never wider than the video).", min: 16, max: 4096,
                           default: 640, requires: ["gif"])],
                result: [ResultField("id", "string"), ResultField("path", "path (the MP4)"), ResultField("duration", "number (seconds, pauses left out)"),
                         ResultField("bytes", "int"), ResultField("width", "int"), ResultField("height", "int"), ResultField("has_audio", "bool"),
                         ResultField("stopped_by", "agent|user|max-seconds"),
                         ResultField("gif", "{path, bytes, frames, width, height, fps}|null")],
                mutates: true, handler: .system, timeoutSeconds: WireLimits.longTimeoutSeconds,
                examples: ["inlay record stop", "inlay record stop r1 --out ./demo.mp4", "inlay record stop --gif --gif-width 480 --out ./clips/"]),
        Command("record status", summary: "Is anything being recorded? The running recording (an agent's or the user's) and the ended ones waiting for record stop.",
                result: [ResultField("recording", "bool"), ResultField("current", "\(recordingShape)|null"), ResultField("waiting", "[string] (ids to collect with record stop)")],
                handler: .system, launchesApp: false, examples: ["inlay record status"]),
        Command("record cancel", summary: "Stop the agent's recording without keeping it (or drop an ended one by ID). The user's own recordings are never touched.",
                args: [recordID("The recording's id; default: the agent's running recording.")],
                result: [ResultField("cancelled", "bool"), ResultField("id", "string|null")],
                mutates: true, handler: .system, examples: ["inlay record cancel", "inlay record cancel r2"]),
    ]
}
