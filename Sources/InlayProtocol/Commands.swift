// The command table: every `inlay` command, its args, types, defaults, examples and flags (spec §3).
// This is the contract: the CLI parses, validates, prints --help and describe from it; the app
// dispatches from it, and a test checks every app command has exactly one handler.
//
// Owned by WP1 after step 0; other packages send schema changes through the orchestrator.

public enum Commands {
    /// The CLI's version, kept in step with the app's `CFBundleShortVersionString`.
    public static let version = "0.3.0"

    /// Every command, grouped as `inlay --help` lists them.
    public static let all: [Command] = (system + capture + recognitionAndOpen + history + documents + effectCommands + redactCommands + layouts + diffCommands + mockups + guideCommands + storeCommands + recordCommands + pinCommands + prefsCommands + settingsCommands + client)
        .map(exportWording)

    /// `--export [PATH]` (added by `Command.init` to every editing command) overwrites its file on
    /// each step, unlike `--out`, which needs `--force`.
    private static func exportWording(_ c: Command) -> Command {
        var c = c
        if let i = c.args.firstIndex(where: { $0.name == "export" }) {
            c.args[i].summary = "Export right after the edit, to PATH (overwritten on each step, no --force needed) or the default output directory; the result gains `export`."
        }
        return c
    }

    /// Commands by wire name (`doc.add`).
    public static let byWire: [String: Command] = {
        var map: [String: Command] = [:]
        for c in all { map[c.wire] = c }
        return map
    }()

    /// A command by its wire name or its typed name (`doc.add` or `doc add`).
    public static func command(named name: String) -> Command? {
        byWire[name] ?? byWire[Command.wire(name)]
    }

    /// Flags that raise a command's default timeout to `WireLimits.longTimeoutSeconds` when given
    /// (and, for `delay`, non-zero).
    public static let longTimeoutFlags = ["interactive", "delay", "manual"]

    /// One line per noun, for `inlay --help`, in that order.
    public static let nouns: [(name: String, summary: String)] = [
        ("status", "Is the app running, enabled and permitted?"),
        ("app", "Launch or quit the app, or open its Settings."),
        ("permissions", "Open the System Settings pane for a permission."),
        ("cancel", "Cancel the capture in flight."),
        ("displays", "List the screens and their frames (start here to aim captures)."),
        ("windows", "List windows that can be captured, including covered and minimized ones."),
        ("capture", "Take a screenshot, silently: area, window, fullscreen, previous area, scrolling, or All-in-One."),
        ("ocr", "Recognize text and QR codes in a document, a file or a screen area."),
        ("open", "Open an image file or the clipboard as a document."),
        ("history", "List, restore or delete kept captures."),
        ("doc", "Edit documents: annotate, crop, backdrop, preview, export, copy, save, pin."),
        ("layout", "Combine documents and images into one: grid, masonry, row, column or stack."),
        ("diff", "Compare before and after images: what changed, as boxes; or a side-by-side, slider or difference picture."),
        ("mockup", "Show screenshots on devices (laptop, phone, tablet, display, browser), together in one image."),
        ("guide", "Step-by-step guides from captures: start, add, list, caption, export (image, Markdown, PDF), end."),
        ("store-image", "App Store and social images at exact sizes: a screenshot on a device with a headline."),
        ("brand", "The brand kit store images use: colours, logo, font, caption style, watermark."),
        ("record", "Record the screen to an MP4 (and a GIF): start, stop, status, cancel."),
        ("pin", "Pinned images on screen: list them, change opacity, click-through and position, close them."),
        ("prefs", "Per-app styles: the look Inlay learned, or was told, for each app's captures."),
        ("settings", "Read and change app settings."),
        ("describe", "Machine-readable command reference, or the agent skill file."),
        ("batch", "Run many requests from JSON lines on stdin."),
        ("install", "Link the CLI into ~/.local/bin (or --dir)."),
        ("uninstall", "Remove the link install made."),
        ("mcp", "Serve MCP clients (Claude Desktop, Cursor, Zed, …) on stdin/stdout."),
    ]

    // MARK: - Global flags (client-only)

    public static let globalFlags: [Arg] = [
        Arg("json", .bool, summary: "Print one JSON object (the default).", default: true, clientOnly: true),
        Arg("text", .bool, summary: "Print a short human-readable summary instead of JSON.", default: false, clientOnly: true),
        Arg("pretty", .bool, summary: "Indent the JSON.", default: false, clientOnly: true),
        Arg("timeout", .duration, summary: "Give up after this many seconds (30 by default; 300 for interactive, scrolling or delayed captures).",
            min: 0.1, max: 3600, clientOnly: true),
        Arg("launch", .bool, summary: "Launch the app if it isn't running; --no-launch fails with app_unreachable instead.",
            default: true, clientOnly: true),
        Arg("socket", .path, summary: "Talk to the app on this socket (default: $INLAY_SOCKET, else the per-user socket).", clientOnly: true),
        Arg("help", .bool, summary: "Show help for the command (also -h).", default: false, clientOnly: true),
    ]

    // MARK: - Tables describe lists

    /// `doc add` types, in the editor's toolbar spirit.
    public static let annotationTypes = ["arrow", "line", "rect", "oval", "text", "counter", "highlight", "spotlight", "blur",
                                         "magnifier", "ruler", "freehand", "image"]
    /// `RGBAColor.palette` order.
    public static let palette = ["red", "teal", "blue", "navy", "cream", "purple", "yellow", "pink"]
    public static let paletteHex = ["#FF0C01", "#00A490", "#00AFEE", "#1C2B41", "#F7F4E7", "#7758EF", "#FFDC2C", "#FA3C63"]
    /// `RGBAColor.highlighterPalette` order.
    public static let highlighterPalette = ["yellow", "lemon", "lime", "mint", "cyan", "sky", "lavender", "rose"]
    public static let highlighterPaletteHex = ["#FFF68D", "#F2FE01", "#D8FF55", "#DDF5C6", "#ADF6FF", "#C2EAFE", "#E6E6FF", "#FFDAEF"]
    /// `--size 0…7`: stroke widths and font sizes in points (`AnnotationStyle`).
    public static let strokeWidths: [Double] = [1.5, 2, 3, 4, 6, 8, 12, 16]
    public static let fontSizes: [Double] = [12, 14, 18, 24, 32, 40, 56, 72]
    public static let counterRadii: [Double] = [9, 10, 12, 14, 17, 20, 26, 32]
    public static let magnifierZooms: [Double] = [1.5, 2, 2.5, 3, 4, 5, 6, 8]
    /// `Backdrop.presets` order: gradients, solids, desktop.
    public static let backdropPresets = ["coral", "sonoma", "monterey", "big-sur", "ventura", "sky", "mint", "peach", "lavender",
                                         "lagoon", "dusk", "graphite", "white", "light-gray", "paper", "gray", "dark-gray", "black",
                                         "desktop"]
    /// `Backdrop.Aspect` in menu order (`free` is `auto`).
    public static let backdropAspects = ["auto", "1:1", "4:3", "16:9", "3:2", "9:16", "4:5", "1.91:1"]
    /// What `--then` can do after a capture.
    public static let thenActions = ["copy", "save", "edit", "pin", "card"]

    // MARK: - Shared args

    private static func doc(_ summary: String = "Document id (d<N>) or last.") -> Arg {
        Arg("doc", .docID, kind: .positional, summary: summary, required: true)
    }

    private static func annotation(list: Bool = false, required: Bool = true, keywords: [String] = []) -> Arg {
        Arg("annotation", .annotationID, kind: .positional,
            summary: list ? "Annotation ids (a<N>), one or more." : "Annotation id (a<N>).",
            required: required, keywords: keywords, list: list, minCount: list ? 1 : nil)
    }

    private static func out(_ summary: String = "Write the image here (default: <doc>-<n>.png in the output directory).") -> Arg {
        Arg("out", .path, summary: summary)
    }

    private static let force = Arg("force", .bool, summary: "Overwrite an existing file.", default: false)
    private static let stdout = Arg("stdout", .bool, summary: "Stream the image bytes to stdout; the JSON goes to stderr.", default: false,
                                    clientOnly: true)
    private static let base64 = Arg("base64", .bool, summary: "Include the image as base64 in `data` (at most 8 MB).", default: false)
    private static let show = Arg("show", .bool, summary: "Open the document in a visible editor and activate the app (otherwise it stays hidden).",
                                  default: false)
    private static let interactive = Arg("interactive", .bool, summary: "The human selects in the frozen overlay (the only capture that shows anything).",
                                         default: false)
    private static let screenRect = Arg("rect", .rect, summary: "Screen rect x,y,w,h in global points (top-left of the main display, y down).")

    private static let captureResult = [
        ResultField("capture", "history_id|null"), ResultField("doc", "doc_id"), ResultField("path", "path|null"),
        ResultField("width", "int (pixels)"), ResultField("height", "int (pixels)"), ResultField("scale", "number (pixels per point)"),
        ResultField("display", "int (index from 1, as displays list and --display use)"), ResultField("display_id", "int (CGDirectDisplayID)"), ResultField("rect", "rect (screen points)"),
        ResultField("source_app", "{app, bundle_id}|null (the app captured from)"),
        ResultField("style_applied", "{app, bundle_id, source: learned|pinned}|null (the app's style, put on the document; the file is the bare capture)"),
    ]

    /// The flags every capture takes (spec §3.3).
    private static let captureCommon: [Arg] = [
        out(),
        Arg("format", .enum, summary: "Image format of the file.", values: ["png", "jpeg", "heic"], default: "png"),
        force, stdout, base64,
        Arg("delay", .duration, summary: "Wait this many seconds first (inlay cancel stops it); the countdown shows only with --show.",
            min: 0, max: 60, default: 0),
        Arg("cursor", .bool, summary: "Include the pointer.", defaultFrom: "settings:capture-cursor"),
        Arg("then", .enum, summary: "After-capture actions to run; none run unless asked.", values: thenActions, list: true,
            minCount: 1, maxCount: 5),
        show,
        Arg("history", .bool, summary: "Keep the capture in capture history (when that setting is on); --no-history skips it.",
            default: true),
        Arg("file", .bool, summary: "Write the image file; --no-file only makes the document.", default: true),
        Arg("style", .bool, summary: "Give the document its source app's pinned or learned style (see prefs); --no-style skips it.", default: true),
    ]
    private static let captureGroups = [ArgGroup(.atMostOne, ["stdout", "base64"])]

    // MARK: - App and system

    static let system: [Command] = [
        Command("status", summary: "Report whether the app is running, enabled and permitted.",
                result: [ResultField("running", "bool"), ResultField("app_version", "string"), ResultField("protocol", "int"),
                         ResultField("schema_hash", "string"), ResultField("cli_enabled", "bool"),
                         ResultField("permissions", "{screen_recording: bool, accessibility: bool}"), ResultField("busy", "bool"),
                         ResultField("docs", "int")],
                lane: .control, handler: .system, launchesApp: false, gated: false,
                examples: ["inlay status", "inlay status --text"]),
        Command("app launch", summary: "Launch the app (hidden) and wait for it to answer.",
                result: [ResultField("running", "bool"), ResultField("launched", "bool"), ResultField("app_version", "string")],
                lane: .control, handler: .system, gated: false, examples: ["inlay app launch"]),
        Command("app quit", summary: "Quit the app; open editors are kept in history, as when the human quits.",
                result: [ResultField("quitting", "bool")], mutates: true, handler: .system, launchesApp: false,
                examples: ["inlay app quit"]),
        Command("app settings", summary: "Open the app's Settings window.",
                args: [Arg("tab", .enum, summary: "Which tab to show.", values: ["general", "capture", "hotkeys", "styles", "advanced"],
                           default: "general")],
                result: [ResultField("tab", "string")], mutates: true, lane: .control, handler: .system,
                examples: ["inlay app settings --tab advanced"]),
        Command("permissions request", summary: "Open the System Settings pane for a permission. It can't grant anything.",
                args: [Arg("permission", .enum, kind: .positional, summary: "The permission.", required: true,
                           values: ["screen-recording", "accessibility"])],
                result: [ResultField("permission", "string"), ResultField("granted", "bool"), ResultField("opened", "bool")],
                mutates: true, handler: .system, examples: ["inlay permissions request screen-recording"]),
        Command("cancel", summary: "Cancel the capture in flight (from any client).",
                result: [ResultField("cancelled", "bool")], mutates: true, lane: .control, handler: .system, launchesApp: false,
                examples: ["inlay cancel"]),
        Command("displays list", summary: "Start here: list the screens, with their frames in global points, to aim captures (capture area --display N).",
                result: [ResultField("count", "int"),
                         ResultField("displays", "[{index (from 1), id (CGDirectDisplayID), name, main, frame: rect (global points), pixel_size: [w,h], scale (pixels per point), has_mouse}]"),
                         ResultField("coordinates", "string (the convention: global points, origin top-left of the main display, y down)")],
                handler: .system, examples: ["inlay displays list"]),
        Command("windows list", summary: "List capturable windows, frontmost first: normal windows on every Space, including covered and minimized ones (--all adds other layers). Never Inlay's own.",
                args: [Arg("app", .string, summary: "Only windows of apps whose name or bundle id contains this (case-insensitive)."),
                       Arg("title", .string, summary: "Only windows whose title contains this (case-insensitive)."),
                       Arg("all", .bool, summary: "Include windows of every layer, not just normal ones.", default: false)],
                result: [ResultField("windows", "[{id, app, bundle_id, pid, title, frame: rect, display, layer, frontmost, on_screen, occluded, minimized, space: current|other|all}]")],
                handler: .system, examples: ["inlay windows list --app Safari", "inlay windows list --title Inbox --all"]),
    ]

    // MARK: - Capture

    static let capture: [Command] = [
        Command("capture area", summary: "Capture a screen area: --rect x,y,w,h or two corners --from X,Y --to X,Y, in global points or, with --display N, points from that display's top-left (displays list). Or --interactive.",
                args: [Arg("rect", .rect, summary: "Area x,y,w,h in points (global, or relative to --display)."),
                       Arg("from", .point, summary: "One corner X,Y in points (global, or relative to --display); with --to.", requires: ["to"]),
                       Arg("to", .point, summary: "The opposite corner X,Y; with --from. Any order.", requires: ["from"]),
                       Arg("display", .int, summary: "Read --rect/--from/--to relative to this display's top-left: main, mouse, an index from 1 (displays list), or a CGDirectDisplayID.",
                           keywords: ["main", "mouse"], min: 1),
                       interactive] + captureCommon,
                groups: [ArgGroup(.exactlyOne, ["rect", "from", "interactive"]), ArgGroup(.atMostOne, ["display", "interactive"])] + captureGroups,
                result: captureResult + [ResultField("clipped", "bool")], mutates: true, interactive: true, handler: .capture,
                examples: ["inlay capture area --rect 100,120,800,600 --out ./area.png",
                           "inlay capture area --display 2 --from 0,0 --to 640,400 --out ./corner.png",
                           "inlay capture area --interactive --then copy"]),
        Command("capture window", summary: "Capture one window's own content without activating or raising it, even when it's covered. Shadow, background and padding default to Settings ▸ Capture.",
                args: [Arg("window-id", .int, summary: "The window's id, from windows list.", min: 0),
                       Arg("app", .string, summary: "The frontmost window of the app whose name or bundle id contains this (case-insensitive)."),
                       Arg("title", .string, summary: "The frontmost window whose title contains this (case-insensitive); with --app, among that app's windows."),
                       Arg("active", .bool, summary: "The frontmost app's frontmost window.", default: false),
                       interactive,
                       Arg("shadow", .bool, summary: "Keep the window's shadow.", defaultFrom: "settings:window-shadow"),
                       Arg("background", .enum, summary: "What the window sits on.", values: ["wallpaper", "transparent", "solid", "trim-shadow"],
                           defaultFrom: "settings:window-background"),
                       Arg("padding", .int, summary: "Points of space around the window.", min: 0, max: 100,
                           defaultFrom: "settings:window-padding")] + captureCommon,
                groups: [ArgGroup(.atLeastOne, ["window-id", "app", "title", "active", "interactive"]),
                         ArgGroup(.atMostOne, ["window-id", "app", "active", "interactive"]),
                         ArgGroup(.atMostOne, ["window-id", "title", "active", "interactive"])] + captureGroups,
                result: captureResult + [ResultField("window", "{id, app, title}")], mutates: true, interactive: true,
                handler: .capture,
                examples: ["inlay capture window --app Safari --out ./shot.png", "inlay capture window --window-id 4242 --no-shadow",
                           "inlay capture window --app com.apple.Safari --title Inbox",
                           "inlay capture window --active --background wallpaper --padding 24"]),
        Command("capture fullscreen", summary: "Capture a whole display.",
                args: [Arg("display", .int, summary: "main, mouse (the display under the pointer), an index from 1, or a CGDirectDisplayID.",
                           keywords: ["main", "mouse"], min: 1, default: "mouse")] + captureCommon,
                groups: captureGroups, result: captureResult, mutates: true, handler: .capture,
                examples: ["inlay capture fullscreen --out ./full.png", "inlay capture fullscreen --display main --no-cursor"]),
        Command("capture previous", summary: "Capture the last area again; not_found if there isn't one, unless --interactive.",
                args: [Arg("interactive", .bool, summary: "If there's no previous area, let the human select one.", default: false)]
                    + captureCommon,
                groups: captureGroups, result: captureResult, mutates: true, interactive: true, handler: .capture,
                examples: ["inlay capture previous --out ./again.png"]),
        Command("capture scroll", summary: "Scrolling capture of an area. Automatic scrolling needs Accessibility.",
                args: [screenRect, interactive,
                       Arg("direction", .enum, summary: "Which way to scroll.", values: ["down", "up"], default: "down"),
                       Arg("manual", .bool, summary: "The human scrolls; Return finishes.", default: false),
                       Arg("max-height", .int, summary: "Stop at this height, in pixels.", min: 1000, max: 200_000,
                           defaultFrom: "settings:scroll-max-height"),
                       Arg("speed", .int, summary: "Auto-scroll step, 0 (gentle) to 3 (fast).", min: 0, max: 3,
                           defaultFrom: "settings:scroll-speed")] + captureCommon,
                groups: [ArgGroup(.exactlyOne, ["rect", "interactive"])] + captureGroups,
                result: captureResult, mutates: true, interactive: true, handler: .capture,
                timeoutSeconds: WireLimits.longTimeoutSeconds,
                examples: ["inlay capture scroll --rect 200,100,900,700 --out ./long.png", "inlay capture scroll --interactive --manual"]),
        Command("capture pick", summary: "All-in-One: the human chooses the mode in the overlay. A Text pick returns OCR instead of an image.",
                args: [Arg("mode", .enum, summary: "Preselect a mode.", values: ["area", "window", "fullscreen", "scrolling", "text"],
                           defaultFrom: "settings:all-in-one-mode")] + captureCommon,
                groups: captureGroups,
                result: captureResult + [ResultField("mode", "string"), ResultField("text", "string (text mode only)"),
                                         ResultField("lines", "[{text, box}] (text mode only)"), ResultField("codes", "[string] (text mode only)")],
                mutates: true, interactive: true, handler: .capture, timeoutSeconds: WireLimits.longTimeoutSeconds,
                examples: ["inlay capture pick", "inlay capture pick --mode window --out ./pick.png"]),
    ]

    // MARK: - Recognition and opening

    static let recognitionAndOpen: [Command] = [
        Command("ocr", summary: "Recognize text and QR codes. Boxes are in document or image pixels: use them to aim annotations.",
                args: [Arg("doc", .docID, summary: "Recognize this document's image."),
                       Arg("file", .path, summary: "Recognize this image file (- reads stdin).", acceptsStdin: true),
                       Arg("rect", .rect, summary: "Capture this screen area (global points) and recognize it; the capture isn't kept."),
                       Arg("interactive", .bool, summary: "The human selects the area.", default: false),
                       Arg("lang", .string, summary: "Recognition language (BCP-47), or auto.", keywords: ["auto"],
                           defaultFrom: "settings:ocr-language"),
                       Arg("join", .bool, summary: "Remove line breaks from `text`.", defaultFrom: "settings:ocr-remove-line-breaks"),
                       Arg("copy", .bool, summary: "Copy the text to the clipboard.", default: false)],
                groups: [ArgGroup(.exactlyOne, ["doc", "file", "rect", "interactive"])],
                result: [ResultField("text", "string"), ResultField("lines", "[{text, box: rect}]"), ResultField("codes", "[string]")],
                interactive: true, handler: .doc,
                examples: ["inlay ocr --doc d1", "inlay ocr --file ./shot.png --join", "inlay ocr --rect 0,0,600,200 --copy"]),
        Command("open", summary: "Open an image file (- reads stdin) or the clipboard as a document.",
                args: [Arg("file", .path, kind: .positional, summary: "The image file, or - for stdin.", acceptsStdin: true),
                       Arg("clipboard", .bool, summary: "Open the image on the clipboard.", default: false),
                       show,
                       Arg("scale", .number, summary: "Pixels per point of the image.", min: 0.25, max: 8, default: 1)],
                groups: [ArgGroup(.exactlyOne, ["file", "clipboard"])],
                result: [ResultField("doc", "doc_id"), ResultField("width", "int"), ResultField("height", "int"), ResultField("scale", "number")],
                mutates: true, handler: .doc,
                examples: ["inlay open ./mock.png", "inlay open --clipboard --show", "inlay open ./retina.png --scale 2"]),
    ]

    // MARK: - History

    static let history: [Command] = [
        Command("history list", summary: "Kept captures, newest first (empty if keeping history is off).",
                result: [ResultField("entries", "[{id, created, width, height, edited, annotations}]")],
                handler: .history, examples: ["inlay history list"]),
        Command("history restore", summary: "Reopen a kept capture as a document, as it was left.",
                args: [Arg("id", .historyID, kind: .positional, summary: "History entry id, latest, or latest~N.", required: true), show],
                result: [ResultField("doc", "doc_id"), ResultField("width", "int"), ResultField("height", "int"), ResultField("scale", "number")],
                mutates: true, handler: .history, examples: ["inlay history restore latest", "inlay history restore latest~2 --show"]),
        Command("history delete", summary: "Delete one kept capture.",
                args: [Arg("id", .historyID, kind: .positional, summary: "History entry id, latest, or latest~N.", required: true)],
                result: [ResultField("deleted", "[history_id]")], mutates: true, handler: .history,
                examples: ["inlay history delete latest"]),
        Command("history clear", summary: "Delete every kept capture. Needs --yes.",
                args: [Arg("yes", .bool, summary: "Confirm.", required: true)],
                result: [ResultField("deleted", "int")], mutates: true, handler: .history, examples: ["inlay history clear --yes"]),
    ]

    // MARK: - Annotation flags (doc add / doc update)

    private static let colorTypes = ["arrow", "line", "rect", "oval", "text", "counter", "highlight", "magnifier", "ruler", "freehand"]
    private static let sizeTypes = ["arrow", "line", "rect", "oval", "text", "counter", "magnifier", "blur", "freehand"]
    private static let lineTypes = ["arrow", "line", "rect", "oval", "freehand"]
    private static let rectTypes = ["rect", "oval", "highlight", "spotlight", "blur", "image"]
    private static let fromToTypes = ["arrow", "line", "ruler"]
    private static let atTypes = ["text", "counter", "magnifier", "image"]

    /// Geometry and style flags. `adding` gives them their defaults and the add-only flags; for
    /// `doc update` nothing has a default (only the fields given change).
    private static func annotationFlags(adding: Bool) -> [Arg] {
        // `.none`, not `nil`: JSON is ExpressibleByNilLiteral, so a bare nil here would be JSON.null.
        func d(_ v: JSON) -> JSON? { adding ? .some(v) : .none }
        var flags: [Arg] = [
            // Geometry (document pixels).
            Arg("from", .point, summary: "Start point x,y.", for: fromToTypes),
            Arg("to", .point, summary: "End point x,y.", for: fromToTypes),
            Arg("via", .point, summary: "Control point x,y the arrow bends through.", for: ["arrow"]),
            Arg("rect", .rect, summary: "Rect x,y,w,h.", for: rectTypes),
            Arg("at", .point, summary: "Text origin, counter or magnifier centre (with --source: the lens's; default beside it), or image centre x,y.",
                for: atTypes),
            Arg("text", .string, summary: "The text; \\n for new lines, - reads stdin.", for: ["text"], acceptsStdin: true),
            Arg("number", .int, summary: "The counter's number (default: the next one).", min: 0, max: 9999, for: ["counter"]),
            Arg("radius", .number, summary: "Magnifier radius in pixels (a rounded lens: half its height; with --source, default from the zoom).",
                min: 2, max: 4000, for: ["magnifier"]),
            Arg("points", .points, summary: "The stroke, \"x,y x,y …\" (at least 2 points).", minCount: 2, for: ["freehand"]),
            Arg("oval", .bool, summary: "An oval hole instead of a rectangle.", default: d(false), for: ["spotlight"]),
            // Style.
            Arg("kind", .enum, summary: "Arrow kind; curved without --via bends gently about the midpoint.",
                values: ["straight", "curved", "double", "hand-drawn"], default: d("straight"), for: ["arrow"]),
            Arg("line", .enum, summary: "Line style.", values: ["solid", "dashed"], default: d("solid"), for: lineTypes),
            Arg("fill", .enum, summary: "Fill.", values: ["none", "hand-drawn", "translucent", "opaque"], default: d("none"), for: ["rect", "oval"]),
            Arg("style", .enum, summary: "Text style.", values: ["plain", "background", "outline"], default: d("plain"), for: ["text"]),
            Arg("color", .color, summary: "#RRGGBB, #RRGGBBAA or a palette name (highlight: the highlighter palette, default yellow).",
                default: d("red"), for: colorTypes),
            Arg("size", .int, summary: "The size slider, 0–7 (stroke 1.5–16 pt, font 12–72 pt; a magnifier's zoom).",
                min: 0, max: 7, default: d(2), for: sizeTypes),
            Arg("mode", .enum, summary: "Blur/Erase mode; the -text modes cover only words and fail with no_text if there are none.",
                values: ["blur", "blur-text", "pixelate", "pixelate-text", "erase", "erase-text"], default: d("blur"), for: ["blur"]),
            Arg("zoom", .number, summary: "Magnifier zoom (default: from --size; with --source and --radius, what fits; a lift's 1.15).",
                min: 1, max: 8, for: ["magnifier"]),
            // Zoom callouts: a magnifier whose lens shows a detail elsewhere.
            Arg("source", .rect, summary: "Callout: the detail to magnify, x,y,w,h (an `inlay ocr` box); the lens goes beside it unless --at.",
                for: ["magnifier"]),
            Arg("shape", .enum, summary: "Callout lens: circle, or rounded (default for a wide or tall --source, and a lift).",
                values: ["circle", "rounded"], for: ["magnifier"]),
            Arg("connector", .enum, summary: "Callout tie from detail to lens (default lines).", values: ["none", "lines", "cone"], for: ["magnifier"]),
            Arg("look", .enum, summary: "Callout finish: ring (a border in --color), glass (a glass loupe), or lift (the detail raised in place, ~1.15×).",
                values: ["ring", "glass", "lift"], for: ["magnifier"]),
            Arg("smooth", .bool, summary: "Smooth magnification (a callout's default; makes an --at magnifier a callout in place).", for: ["magnifier"]),
            Arg("pixel", .bool, summary: "Show pixels as squares, like the loupe.", for: ["magnifier"]),
            Arg("units", .enum, summary: "Ruler units.", values: ["px", "pt"], default: d("px"), for: ["ruler"]),
            Arg("label", .string, summary: "Ruler label (default: the measured length, as the ruler imprints it).", for: ["ruler"]),
        ]
        if adding {
            flags += [
                Arg("recognize", .bool, summary: "Turn the stroke into a line, rect or oval when it looks like one.", default: false,
                    for: ["freehand"]),
                Arg("file", .path, summary: "The picture to insert (- reads stdin).", for: ["image"], acceptsStdin: true),
                Arg("clipboard", .bool, summary: "Insert the picture on the clipboard.", default: false, for: ["image"]),
                Arg("source-scale", .number, summary: "Pixels per point of the inserted picture.", min: 0.25, max: 8, default: 1,
                    for: ["image"]),
                Arg("key", .string, summary: "Idempotence key: if an annotation was already added with it, that one is returned (existing: true)."),
                Arg("select", .bool, summary: "Select the new annotation.", default: false),
            ]
        }
        return flags
    }

    /// What `doc add` needs per type.
    private static let addGroups: [ArgGroup] = [
        ArgGroup(.all, ["from", "to"], for: fromToTypes),
        ArgGroup(.all, ["rect"], for: ["rect", "oval", "highlight", "spotlight", "blur"]),
        ArgGroup(.all, ["at", "text"], for: ["text"]),
        ArgGroup(.all, ["at"], for: ["counter"]),
        ArgGroup(.atLeastOne, ["at", "source"], for: ["magnifier"]),
        ArgGroup(.atMostOne, ["smooth", "pixel"], for: ["magnifier"]),
        ArgGroup(.all, ["points"], for: ["freehand"]),
        ArgGroup(.exactlyOne, ["file", "clipboard"], for: ["image"]),
        ArgGroup(.exactlyOne, ["rect", "at"], for: ["image"]),
        ArgGroup(.atMostOne, ["zoom", "size"], for: ["magnifier"]),
    ]

    private static let annotationResult = ResultField("annotation", "annotation (§3.4 JSON form, with bounds)")

    // MARK: - Backdrop flags

    private static let backdropFills = ["preset", "color", "gradient", "mesh", "image", "desktop", "background", "background-image", "unsplash"]
    private static let backdropLayout = ["padding", "shadow", "inset", "radius", "inner-radius", "aspect", "balance", "device", "finish",
                                         "background-finish", "finish-amount"]

    private static let backdropFlags: [Arg] = [
        Arg("preset", .enum, summary: "A preset fill.", values: backdropPresets),
        Arg("color", .color, summary: "A solid colour."),
        Arg("gradient", .color, summary: "A two-colour gradient C1,C2.", list: true, minCount: 2, maxCount: 2),
        Arg("gradient-kind", .enum, summary: "Gradient direction.", values: ["vertical", "diagonal", "radial"], default: "diagonal",
            requires: ["gradient"]),
        Arg("mesh", .color, summary: "Four corner colours C1,C2,C3,C4: top-left, top-right, bottom-left, bottom-right.", list: true,
            minCount: 4, maxCount: 4),
        Arg("image", .path, summary: "A picture, scaled to fill (- reads stdin).", acceptsStdin: true),
        Arg("desktop", .bool, summary: "The current desktop picture.", default: false),
        Arg("blur", .number, summary: "Desktop picture blur.", min: 0, max: 1, default: 0.5, requires: ["desktop"]),
        Arg("background", .string, summary: "A built-in scene drawn by Inlay (no download): builtin:dunes, ridges, clouds, paper, aurora or bloom."),
        backgroundImageArg, unsplashArg, backgroundFinishArg, finishAmountArg,
        Arg("padding", .number, summary: "Points of backdrop around the screenshot.", min: 0, max: 200),
        Arg("shadow", .number, summary: "Shadow strength.", min: 0, max: 1),
        Arg("inset", .number, summary: "Points of frame in the screenshot's own edge colour.", min: 0, max: 60),
        Arg("radius", .number, summary: "Outer corner radius, in points.", min: 0, max: 40),
        Arg("inner-radius", .number, summary: "The screenshot's corner radius, in points.", min: 0, max: 40),
        Arg("aspect", .enum, summary: "Aspect ratio of the whole picture.", values: backdropAspects),
        Arg("balance", .bool, summary: "Auto-balance: pad unevenly so the content sits optically centred."),
        Arg("device", .enum, summary: "Show the screenshot on a device on the fill (its crop on the screen; annotations past the crop draw over the device), or none.",
            values: ["none"] + deviceKinds),
        Arg("finish", .enum, summary: "The device's finish: light (silver) or dark.", values: ["light", "dark"]),
        Arg("off", .bool, summary: "Remove the backdrop (can't be combined with other backdrop flags).", default: false),
    ]

    private static let backdropGroups: [ArgGroup] =
        [ArgGroup(.atMostOne, backdropFills + ["off"])] + backdropLayout.map { ArgGroup(.atMostOne, ["off", $0]) }

    // MARK: - Documents

    static let documents: [Command] = [
        Command("doc list", summary: "Open documents, including editors the human opened.",
                result: [ResultField("docs", "[{id, source: capture|file|clipboard|history|editor, width, height, annotations, shown, can_undo, can_redo}]")],
                handler: .doc, examples: ["inlay doc list"]),
        Command("doc info", summary: "A document's size, scale, crop, canvas, output scale, spotlight darkness, backdrop, effects and canvas fill.",
                args: [doc()],
                result: [ResultField("doc", "doc_id"), ResultField("source", "cli|editor"), ResultField("width", "int"),
                         ResultField("height", "int"), ResultField("scale", "number"), ResultField("crop", "rect"), ResultField("canvas", "rect"), ResultField("output_scale", "number"),
                         ResultField("output_size", "[w,h]"), ResultField("spotlight_darkness", "int"), ResultField("backdrop", "object|null"),
                         ResultField("effects", "[effect] (see doc effects)"),
                         ResultField("extended_canvas", "string"), ResultField("annotations", "int"), ResultField("shown", "bool"),
                         ResultField("selected", "annotation_id|null"), ResultField("can_undo", "bool"), ResultField("can_redo", "bool")],
                handler: .doc, examples: ["inlay doc info d1"]),
        Command("doc annotations", summary: "Annotations in z-order (bottom first), in the §3.4 JSON form plus bounds.",
                args: [doc(), Arg("type", .enum, summary: "Only this type.", values: annotationTypes)],
                result: [ResultField("doc", "doc_id"), ResultField("annotations", "[annotation]")], handler: .doc,
                examples: ["inlay doc annotations d1", "inlay doc annotations last --type arrow"]),
        Command("doc add", summary: "Add an annotation to a document.",
                args: [doc(), Arg("type", .enum, kind: .positional, summary: "Annotation type.", required: true, values: annotationTypes)]
                    + annotationFlags(adding: true),
                groups: addGroups, scopedBy: "type",
                result: [ResultField("doc", "doc_id"), annotationResult, ResultField("existing", "bool")], edits: true, handler: .doc,
                examples: ["inlay doc add d1 arrow --from 10,20 --to 200,120",
                           "inlay doc add d1 rect --rect 812,402,180,48 --color red --size 3",
                           "inlay doc add d1 text --at 560,250 --text \"Click here\" --style background",
                           "inlay doc add d1 counter --at 300,200",
                           "inlay doc add d1 blur --rect 40,90,400,30 --mode blur-text",
                           "inlay doc add d1 highlight --rect 100,300,420,28 --color lime",
                           "inlay doc add d1 image --file ./logo.png --at 400,300 --key logo",
                           "inlay doc add d1 magnifier --source 812,402,96,22 --zoom 2.5",
                           "inlay doc add d1 magnifier --source 40,300,360,120 --look lift"]),
        Command("doc update", summary: "Change an annotation; only the fields given change. One undo step.",
                args: [doc(), annotation()] + annotationFlags(adding: false),
                groups: [ArgGroup(.atMostOne, ["zoom", "size"]), ArgGroup(.atMostOne, ["smooth", "pixel"])],
                result: [ResultField("doc", "doc_id"), annotationResult], edits: true, handler: .doc,
                examples: ["inlay doc update d1 a4 --color blue --size 4", "inlay doc update d1 a2 --to 320,200"]),
        Command("doc delete", summary: "Delete annotations (one undo step each). Ids already gone are skipped.",
                args: [doc(), annotation(list: true, required: false), Arg("all", .bool, summary: "Delete every annotation.", default: false)],
                groups: [ArgGroup(.exactlyOne, ["annotation", "all"])],
                result: [ResultField("deleted", "[annotation_id]")], edits: true, handler: .doc,
                examples: ["inlay doc delete d1 a3 a4", "inlay doc delete d1 --all"]),
        Command("doc move", summary: "Move annotations by an offset, or put their bounds' top-left at a point.",
                args: [doc(), annotation(list: true),
                       Arg("by", .point, summary: "Offset dx,dy in document pixels."),
                       Arg("to", .point, summary: "Where the top-left of the bounds goes, x,y.")],
                groups: [ArgGroup(.exactlyOne, ["by", "to"])],
                result: [ResultField("annotations", "[annotation]")], edits: true, handler: .doc,
                examples: ["inlay doc move d1 a2 --by 10,-4", "inlay doc move d1 a5 --to 40,40"]),
        Command("doc reorder", summary: "Change an annotation's place in the z-order.",
                args: [doc(), annotation(),
                       Arg("position", .enum, kind: .positional, summary: "Where it goes.", values: ["front", "back", "forward", "backward"]),
                       Arg("index", .int, summary: "Its new index, 0 = bottom.", min: 0)],
                groups: [ArgGroup(.exactlyOne, ["position", "index"])],
                result: [ResultField("annotation", "annotation_id"), ResultField("index", "int"), ResultField("order", "[annotation_id]")],
                edits: true, handler: .doc,
                examples: ["inlay doc reorder d1 a3 front", "inlay doc reorder d1 a3 --index 0"]),
        Command("doc select", summary: "Select an annotation (handles show while the document is visible), or none.",
                args: [doc(), annotation(keywords: ["none"])],
                result: [ResultField("selected", "annotation_id|null")], mutates: true, handler: .doc,
                examples: ["inlay doc select d1 a2", "inlay doc select d1 none"]),
        Command("doc undo", summary: "Undo the last edits.",
                args: [doc(), Arg("steps", .int, summary: "How many steps.", min: 1, max: 1000, default: 1)],
                result: [ResultField("undone", "[op kind]"), ResultField("can_undo", "bool"), ResultField("can_redo", "bool")],
                edits: true, handler: .doc, examples: ["inlay doc undo d1", "inlay doc undo d1 --steps 3"]),
        Command("doc redo", summary: "Redo undone edits.",
                args: [doc(), Arg("steps", .int, summary: "How many steps.", min: 1, max: 1000, default: 1)],
                result: [ResultField("redone", "[op kind]"), ResultField("can_undo", "bool"), ResultField("can_redo", "bool")],
                edits: true, handler: .doc, examples: ["inlay doc redo d1"]),
        Command("doc crop", summary: "Crop to a rect in document pixels (it may reach past the image, within the model's limits), or reset.",
                args: [doc(), Arg("rect", .rect, summary: "Crop rect x,y,w,h."), Arg("reset", .bool, summary: "Back to the whole image.", default: false)],
                groups: [ArgGroup(.exactlyOne, ["rect", "reset"])],
                result: [ResultField("crop", "rect"), ResultField("width", "int"), ResultField("height", "int")], edits: true, handler: .doc,
                examples: ["inlay doc crop d1 --rect 0,0,1200,800", "inlay doc crop d1 --reset"]),
        Command("doc erase", summary: "Erase an area, as Select & Crop then Delete does (an erase conceal).",
                args: [doc(), Arg("rect", .rect, summary: "Area x,y,w,h.", required: true)],
                result: [annotationResult], edits: true, handler: .doc, examples: ["inlay doc erase d1 --rect 20,20,300,40"]),
        Command("doc rotate", summary: "Rotate the document a quarter turn (undoable).",
                args: [doc(), Arg("direction", .enum, kind: .positional, summary: "Which way.", required: true, values: ["cw", "ccw"])],
                result: [ResultField("width", "int"), ResultField("height", "int")], edits: true, handler: .doc,
                examples: ["inlay doc rotate d1 cw"]),
        Command("doc rasterize", summary: "Bake annotations into the image. Clears undo; invalid_state if there are none.",
                args: [doc()],
                result: [ResultField("width", "int"), ResultField("height", "int"), ResultField("undo_cleared", "bool")],
                edits: true, handler: .doc, examples: ["inlay doc rasterize d1"]),
        Command("doc resize", summary: "Set the export scale.",
                args: [doc(), Arg("scale", .percent, summary: "Export scale, 25%–400%.", required: true, min: 25, max: 400)],
                result: [ResultField("output_scale", "number"), ResultField("output_size", "[w,h]")], edits: true, handler: .doc,
                examples: ["inlay doc resize d1 --scale 50%"]),
        Command("doc spotlight", summary: "Set the dim all spotlights share.",
                args: [doc(), Arg("darkness", .int, summary: "1 (light) to 9 (dark).", required: true, min: 1, max: 9)],
                result: [ResultField("darkness", "int")], edits: true, handler: .doc, examples: ["inlay doc spotlight d1 --darkness 7"]),
        Command("doc canvas", summary: "What shows past the image when annotations extend the canvas, for this document.",
                args: [doc(), Arg("fill", .enum, summary: "Canvas fill.", required: true, values: ["image-background", "transparent"])],
                result: [ResultField("fill", "string")], edits: true, handler: .doc, examples: ["inlay doc canvas d1 --fill transparent"]),
        Command("doc backdrop", summary: "Frame the screenshot on a backdrop (one undo step). Unspecified fields keep their values; the first starts from the last backdrop used.",
                args: [doc()] + backdropFlags, groups: backdropGroups,
                result: [ResultField("backdrop", "object|null")], edits: true, handler: .doc,
                examples: ["inlay doc backdrop d1 --preset sonoma --aspect 16:9 --padding 64",
                           "inlay doc backdrop d1 --gradient \"#A1C4FD,#C2E9FB\" --gradient-kind vertical",
                           "inlay doc backdrop d1 --desktop --blur 0.8 --no-balance", "inlay doc backdrop d1 --device phone --finish dark",
                           "inlay doc backdrop d1 --background builtin:ridges --background-finish risograph",
                           "inlay doc backdrop d1 --unsplash \"palm shadows\" --background-finish dither",
                           "inlay doc backdrop d1 --background-image ~/Pictures/beach.jpg --background-finish watercolor --finish-amount 80",
                           "inlay doc backdrop d1 --off"]),
        Command("doc export", summary: "Export the image a human would get from Copy or Save.",
                args: [doc(), out(),
                       Arg("format", .enum, summary: "Image format.", values: ["png", "jpeg", "heic"], default: "png"),
                       Arg("quality", .number, summary: "JPEG/HEIC quality.", min: 0, max: 1, defaultFrom: "app"),
                       stdout, base64, force],
                groups: [ArgGroup(.atMostOne, ["stdout", "base64"])],
                result: [ResultField("path", "path"), ResultField("width", "int"), ResultField("height", "int"), ResultField("bytes", "int"),
                         ResultField("format", "string"), ResultField("data", "string (base64, with --base64)"),
                         ResultField("warnings", "[string] (only when something was off, e.g. an unreadable backdrop picture drawn as its plain fill)")],
                handler: .doc, examples: ["inlay doc export d1 --out ./final.png", "inlay doc export d1 --format jpeg --quality 0.8 --stdout"]),
        Command("doc preview", summary: "A downscaled image for the agent's own eyes, optionally with a<N> labels and a grid in document pixels. Never copied or saved elsewhere.",
                args: [doc(),
                       Arg("max-side", .int, summary: "Longest side, in pixels.", min: 64, max: 8192, default: 1600),
                       Arg("labels", .bool, summary: "Tag each annotation with its id.", default: false),
                       Arg("grid", .int, summary: "A labelled grid every N document pixels.", min: 10, max: 100_000),
                       out("Write the preview here (default: the output directory)."), force],
                result: [ResultField("path", "path"), ResultField("width", "int"), ResultField("height", "int"),
                         ResultField("preview_scale", "number (preview px per document px)"),
                         ResultField("origin", "[x,y] (the document pixel at the preview's top-left; document = origin + preview / preview_scale)"),
                         ResultField("bytes", "int"), ResultField("warnings", "[string] (only when something was off, e.g. an unreadable backdrop picture drawn as its plain fill)")],
                handler: .doc, examples: ["inlay doc preview d1 --labels --grid 200 --out ./check.png"]),
        Command("doc copy", summary: "Copy the image to the clipboard.",
                args: [doc()], result: [ResultField("copied", "bool")], mutates: true, handler: .doc, examples: ["inlay doc copy d1"]),
        Command("doc save", summary: "Save the image: to --path, into --dir, or into the save folder with the file-name template and format.",
                args: [doc(), Arg("path", .path, summary: "Save to this file."), Arg("dir", .path, summary: "Save into this folder, named by the template."),
                       Arg("format", .enum, summary: "Image format.", values: ["auto", "png", "jpeg", "heic"], defaultFrom: "settings:save-format"),
                       force],
                groups: [ArgGroup(.atMostOne, ["path", "dir"])],
                result: [ResultField("path", "path"), ResultField("bytes", "int"), ResultField("format", "string"),
                         ResultField("warnings", "[string] (only when something was off, e.g. an unreadable backdrop picture drawn as its plain fill)")], mutates: true, handler: .doc,
                examples: ["inlay doc save d1", "inlay doc save d1 --path ./out/final.png --force"]),
        Command("doc pin", summary: "Pin the image on screen in a floating window (see pin for changing it after).",
                args: [doc()] + docPinArgs, result: [ResultField("pinned", "bool"), ResultField("pin", "pin id (p<N>)")], mutates: true, handler: .doc,
                examples: ["inlay doc pin d1", "inlay doc pin d1 --opacity 0.5 --click-through"]),
        Command("doc show", summary: "Put the document's editor on screen and activate the app.",
                args: [doc()], result: [ResultField("shown", "bool")], mutates: true, handler: .doc, examples: ["inlay doc show d1"]),
        Command("doc hide", summary: "Take the document's editor off screen.",
                args: [doc()], result: [ResultField("shown", "bool")], mutates: true, handler: .doc, examples: ["inlay doc hide d1"]),
        Command("doc close", summary: "Close the document (kept in capture history if that's on; --discard drops it).",
                args: [doc(), Arg("discard", .bool, summary: "Drop it from history too.", default: false)],
                result: [ResultField("closed", "bool"), ResultField("capture", "history_id|null")], mutates: true, handler: .doc,
                examples: ["inlay doc close d1", "inlay doc close d1 --discard"]),
    ]

    // MARK: - Settings

    /// The settable keys (spec §3.6), typed and enumerated. `settings set` sends the value as the
    /// key's JSON type (bool, number or string). Hotkeys and allow-command-line aren't here.
    public static let settings: [Arg] = [
        Arg("after-capture-show", .bool, summary: "Show the editor or card after a capture.", default: true),
        Arg("after-capture-copy", .bool, summary: "Copy each capture.", default: true),
        Arg("after-capture-save", .bool, summary: "Save each capture to the save folder.", default: false),
        Arg("area-presentation", .enum, summary: "What an area capture opens in.", values: ["editor", "thumbnail"], default: "thumbnail"),
        Arg("thumbnail-hide", .enum, summary: "When the card hides: a click outside it, or only its close button.",
            values: ["auto", "manual"], default: "auto"),
        Arg("thumbnail-auto-close", .enum, summary: "When the card closes by itself.", values: ["never", "5s", "10s", "30s", "60s"],
            default: "never"),
        Arg("capture-sound", .bool, summary: "Play the screen-capture sound.", default: false),
        Arg("save-format", .enum, summary: "Format for saved captures.", values: ["auto", "png", "jpeg", "heic"], default: "auto"),
        Arg("save-folder", .path, summary: "Where captures are saved.", default: "~/Desktop"),
        Arg("file-name-template", .string, summary: "strftime-style name for saved files.", default: "SCR-%Y%m%d-%T"),
        Arg("downscale-retina", .bool, summary: "Save Retina captures at 1×.", default: false),
        Arg("capture-cursor", .enum, summary: "Include the pointer in captures.", values: ["auto", "include", "exclude"], default: "exclude"),
        Arg("window-background", .enum, summary: "What window captures sit on.", values: ["wallpaper", "transparent", "solid", "trim-shadow"],
            default: "transparent"),
        Arg("window-solid-color", .color, summary: "The solid window background, #RRGGBB.", default: "#E9E9EB"),
        Arg("window-shadow", .bool, summary: "Window captures keep their shadow.", default: true),
        Arg("window-padding", .int, summary: "Points of space around window captures.", min: 0, max: 100, default: 0),
        Arg("hide-desktop-icons", .bool, summary: "Leave desktop icons out of screen and area captures.", default: false),
        Arg("crosshair-lines", .bool, summary: "Lines through the pointer while selecting an area.", default: false),
        Arg("all-in-one-mode", .enum, summary: "The mode All-in-One starts in.", values: ["area", "window", "fullscreen", "scrolling", "text"],
            default: "area"),
        Arg("extended-canvas", .enum, summary: "What an extended canvas shows past the image.", values: ["image-background", "transparent"],
            default: "image-background"),
        Arg("esc-copies", .bool, summary: "Esc in the editor copies before closing.", default: true),
        Arg("color-format", .enum, summary: "Format of colours copied in the editor.", values: ["hex", "hex-no-hash", "css-rgba", "rgb", "oklch"],
            default: "hex"),
        Arg("contrast-mode", .enum, summary: "Contrast measure.", values: ["wcag", "apca"], default: "wcag"),
        Arg("convert-to-srgb", .bool, summary: "Convert captures to sRGB.", default: true),
        Arg("ocr-language", .string, summary: "Recognition language (BCP-47), or auto to detect it.", keywords: ["auto"], default: "auto"),
        Arg("ocr-remove-line-breaks", .bool, summary: "Join recognized lines.", default: false),
        Arg("scroll-max-height", .int, summary: "Scrolling capture stops at this height, in pixels.", min: 1000, max: 200_000, default: 20_000),
        Arg("scroll-speed", .int, summary: "Auto-scroll step, 0 (gentle) to 3 (fast).", min: 0, max: 3, default: 2),
        Arg("keep-capture-history", .bool, summary: "Keep recent captures on disk for Restore Previous.", default: true),
        Arg("hide-menu-bar-icon", .bool, summary: "Hide the menu bar icon.", default: false),
        Arg("launch-at-login", .bool, summary: "Open Inlay at login.", default: false),
        Arg("notify-on-command-line-capture", .bool,
            summary: "Show a toast when a command-line capture is taken (off: command-line captures are silent).", default: false),
        Arg("keep-agent-skill", .bool,
            summary: "Install the agent skill for Claude Code and Codex (when set up) and refresh it at each launch.", default: true),
        Arg("learn-app-styles", .bool,
            summary: "Learn the look each app's captures are finished with and start the next in it (pinned styles apply either way).", default: true),
        Arg("pin-opacity", .int, summary: "A new pin's opacity, in percent.", min: 10, max: 100, default: 100),
        Arg("pin-click-through", .bool, summary: "New pins let clicks through to the app under them.", default: false),
    ]

    public static var settingKeys: [String] { settings.map(\.name) }

    static let settingsCommands: [Command] = [
        Command("settings list", summary: "Every settable key with its type, value and default.",
                result: [ResultField("settings", "[{key, type, value, default, values?, min?, max?}]")], handler: .system,
                examples: ["inlay settings list"]),
        Command("settings get", summary: "One setting's value.",
                args: [Arg("key", .enum, kind: .positional, summary: "The setting.", required: true, values: settingKeys)],
                result: [ResultField("key", "string"), ResultField("value", "bool|number|string")], handler: .system,
                examples: ["inlay settings get save-format"]),
        Command("settings set", summary: "Change a setting; VALUE is checked against the key's type.",
                args: [Arg("key", .enum, kind: .positional, summary: "The setting.", required: true, values: settingKeys),
                       Arg("value", .string, kind: .positional, summary: "The new value, typed per the key (see settings list).", required: true)],
                result: [ResultField("key", "string"), ResultField("value", "bool|number|string"), ResultField("previous", "bool|number|string")],
                mutates: true, handler: .system,
                examples: ["inlay settings set save-format png", "inlay settings set window-padding 24", "inlay settings set capture-sound true"]),
    ]

    // MARK: - CLI-only

    static let client: [Command] = [
        Command("describe", summary: "Print the command reference as JSON (no app needed), one command, readable Markdown, or the agent skill file.",
                args: [Arg("command", .string, kind: .positional, summary: "A command's words, e.g. doc add.", list: true),
                       Arg("skill", .bool, summary: "Print the agent skill file (SKILL.md).", default: false),
                       Arg("markdown", .bool, summary: "A readable Markdown reference.", default: false),
                       Arg("install", .enum, summary: "With --skill: write it into that agent's skills folder.", values: ["claude", "codex"],
                           requires: ["skill"]),
                       Arg("dir", .path, summary: "With --install: the skills folder to use instead.", requires: ["install"])],
                groups: [ArgGroup(.atMostOne, ["skill", "markdown"]), ArgGroup(.atMostOne, ["skill", "command"])],
                lane: .control, handler: .client, launchesApp: false, gated: false,
                examples: ["inlay describe", "inlay describe doc add", "inlay describe --markdown", "inlay describe --skill --install claude"]),
        Command("batch", summary: "Read JSON lines {\"cmd\":…,\"args\":…} from stdin and print one reply line per request.",
                args: [Arg("keep-going", .bool, summary: "Carry on after a failed request.", default: false)],
                handler: .client, gated: false, timeoutSeconds: WireLimits.longTimeoutSeconds,
                examples: ["inlay batch < steps.jsonl", "inlay batch --keep-going < steps.jsonl"]),
        Command("install", summary: "Symlink this CLI into ~/.local/bin (or --dir). Turn on Allow command-line control in Settings yourself.",
                args: [Arg("dir", .path, summary: "Folder for the link.", default: "~/.local/bin")],
                result: [ResultField("path", "path"), ResultField("target", "path"), ResultField("on_path", "bool"),
                         ResultField("path_line", "string (for ~/.zprofile)")],
                mutates: true, handler: .client, launchesApp: false, gated: false,
                examples: ["inlay install", "inlay install --dir ~/bin"]),
        Command("uninstall", summary: "Remove the link install made (only if it points into an Inlay bundle).",
                args: [Arg("dir", .path, summary: "Folder of the link.", default: "~/.local/bin")],
                result: [ResultField("removed", "bool"), ResultField("path", "path")],
                mutates: true, handler: .client, launchesApp: false, gated: false, examples: ["inlay uninstall"]),
        // The tools are the app commands above (MCP.swift); only app_launch launches the app.
        Command("mcp", summary: "Run as a Model Context Protocol server on stdin/stdout, for MCP clients: each app command is a tool (capture_window, doc_add, …). Started by the client, from its MCP config.",
                handler: .client, launchesApp: false, gated: false, timeoutSeconds: WireLimits.longTimeoutSeconds,
                examples: ["inlay mcp"]),
    ]

    // MARK: - Schema hash

    /// The whole table (commands, settings, global flags) as canonical JSON.
    public static var schemaJSON: JSON {
        ["protocol": JSON(protocolVersion),
         "commands": .array(all.map(\.json)),
         "settings": .array(settings.map(\.json)),
         "global_flags": .array(globalFlags.map(\.json))]
    }

    /// Hash of the command table, reported by `status` and `describe`; a CLI whose hash differs
    /// from the app's warns once on stderr.
    /// (Hashed straight from the values: the same bytes as `schemaJSON.serialized(sortedKeys: true)`,
    /// a test checks, without building that 68 KB string, which took ~1.5 ms of each `status`.)
    public static let schemaHash: String = {
        var h = CanonicalHash()
        h.add(schemaJSON)
        return SchemaHash.hex(h.value)
    }()
}

/// FNV-1a 64 over JSON written compactly with sorted keys, byte for byte as `JSON.serialized`.
struct CanonicalHash {
    private(set) var value: UInt64 = 0xcbf2_9ce4_8422_2325

    private mutating func byte(_ b: UInt8) {
        value ^= UInt64(b)
        value &*= 0x0000_0100_0000_01B3
    }

    private mutating func ascii(_ s: StaticString) {
        s.withUTF8Buffer { for b in $0 { byte(b) } }
    }

    private mutating func string(_ s: String) {
        byte(UInt8(ascii: "\""))
        var plain = true
        for b in s.utf8 where b < 0x20 || b == UInt8(ascii: "\"") || b == UInt8(ascii: "\\") || b == 0xE2 {
            plain = false
            break
        }
        if plain {
            for b in s.utf8 { byte(b) }
        } else {
            var escaped = ""
            JSON.writeString(s, into: &escaped)
            for b in escaped.utf8.dropFirst().dropLast() { byte(b) }
        }
        byte(UInt8(ascii: "\""))
    }

    mutating func add(_ json: JSON) {
        switch json {
        case .null: ascii("null")
        case .bool(let b): if b { ascii("true") } else { ascii("false") }
        case .number(let n): for b in JSON.format(n).utf8 { byte(b) }
        case .string(let s): string(s)
        case .array(let items):
            byte(UInt8(ascii: "["))
            for (i, item) in items.enumerated() {
                if i > 0 { byte(UInt8(ascii: ",")) }
                add(item)
            }
            byte(UInt8(ascii: "]"))
        case .object(let pairs):
            byte(UInt8(ascii: "{"))
            for (i, pair) in pairs.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }).enumerated() {
                if i > 0 { byte(UInt8(ascii: ",")) }
                string(pair.key)
                byte(UInt8(ascii: ":"))
                add(pair.value)
            }
            byte(UInt8(ascii: "}"))
        }
    }
}
