// `inlay store-image`: App Store and social images at their exact pixel sizes (a screenshot on a
// device or a framed card, a headline and a subline, a background, the brand's logo and
// watermark), and `inlay brand …`, the brand kit those use. Quiet: files only, no window.

extension Commands {
    /// `StorePreset.all`'s ids (a custom size is WxH).
    public static let storePresets = ["appstore-6.9", "appstore-6.5", "ipad-13", "mac", "x", "linkedin", "producthunt", "og"]
    static let storeDevices = ["auto", "none", "phone", "tablet", "laptop", "display", "browser"]
    static let fontWeights = ["regular", "medium", "semibold", "bold", "heavy"]
    static let logoCorners = ["none", "top-left", "top-right", "bottom-left", "bottom-right"]
    static let brandShape = "{colors: [#RRGGBB], logo: path|null, logo_corner, font: string|null, weight: string|null, caption_color: #RRGGBB|null, align: string|null, caption_position: string|null, watermark: string|null, watermark_opacity: number}"

    static let storeCommands: [Command] = [
        Command("store-image", summary: "Make App Store or social images at their exact pixel size: each screenshot on a device (or a framed card) with a headline and subline above or below, on a background, optionally with the brand kit's colours, type, logo and watermark. Several inputs make a batch with one look, numbered files. Documents come first, then files.",
                args: [Arg("doc", .docID, summary: "A document to use (its crop, with annotations drawn over). Repeat or separate ids with commas.", list: true),
                       Arg("file", .path, summary: "An image file to use (e.g. a simulator screenshot). Repeat or separate paths with commas.", list: true),
                       Arg("preset", .string, summary: "The size: appstore-6.9 (1320×2868), appstore-6.5 (1284×2778), ipad-13 (2064×2752), mac (2880×1800), x (1600×900), linkedin (1200×627), producthunt (1270×760), og (1200×630), or WxH (200 to 8000 each).",
                           required: true),
                       Arg("caption", .string, summary: "The headline (up to three lines; it shrinks to fit)."),
                       Arg("subcaption", .string, summary: "The line under the headline, quieter."),
                       Arg("caption-position", .enum, summary: "Words above or below the device.", values: ["top", "bottom"], default: "top"),
                       Arg("align", .enum, summary: "How the words align.", values: ["left", "center", "right"], default: "center"),
                       Arg("weight", .enum, summary: "The headline's weight.", values: fontWeights, default: "bold"),
                       Arg("caption-size", .number, summary: "The headline's size in pixels (default: picked from the canvas, about 7% of its short side).",
                           min: 12, max: 600),
                       Arg("caption-color", .string, summary: "The words' colour #RRGGBB, or auto (white or near-black, whichever reads on the background).",
                           default: "auto"),
                       Arg("font", .string, summary: "A font family installed on the Mac, e.g. \"Avenir Next\" (default: the system font)."),
                       Arg("device", .enum, summary: "The device the screenshot is shown on; auto picks from its shape; none shows it as a framed card.",
                           values: storeDevices, default: "auto"),
                       Arg("finish", .enum, summary: "Light (silver) or dark device.", values: ["light", "dark"], default: "light"),
                       Arg("background", .string, summary: "A backdrop preset (coral, sonoma, …), builtin:NAME (dunes, ridges, clouds, paper, aurora, bloom), #RRGGBB, or #RRGGBB,#RRGGBB (default: the brand's colours with --brand, else sky)."),
                       backgroundImageArg, unsplashArg, backgroundFinishArg, finishAmountArg,
                       Arg("brand", .bool, summary: "Use the brand kit (inlay brand get): its colours as the background, its font, weight, caption colour and placement where no flag says otherwise, and its logo and watermark.",
                           default: false),
                       Arg("out", .path, summary: "A file (one input; several get -1, -2 … before the extension) or a folder ending in / (files named store-01-PRESET.png …). Default: the output folder."),
                       Arg("force", .bool, summary: "Overwrite existing files.", default: false)],
                groups: [ArgGroup(.atLeastOne, ["doc", "file"]), ArgGroup(.atMostOne, ["background", "background-image", "unsplash"])],
                result: [ResultField("preset", "string"), ResultField("width", "int (pixels)"), ResultField("height", "int (pixels)"),
                         ResultField("images", "[{source: doc id or file path, path, bytes, device, headline: rect|null, device_frame: rect}] in input order"),
                         ResultField("attribution", "{text, photographer, photographer_url, photo_url, source, photo_id} (with --unsplash: show it with the images)")],
                mutates: true, handler: .doc, timeoutSeconds: 120,
                examples: ["inlay store-image --file home.png --preset appstore-6.9 --caption \"Plan your week in minutes\" --subcaption \"Every task in one calm timeline\" --out ./store/",
                           "inlay store-image --doc d1 --preset x --device laptop --background sonoma --caption \"Screenshots, finished\" --out ./x.png",
                           "inlay store-image --file a.png,b.png,c.png --preset appstore-6.5 --brand --caption \"Your week, sorted\" --out ./shots/",
                           "inlay store-image --doc d2 --preset og --device none --caption-position bottom --align left --caption \"Inlay 0.4\"",
                           "inlay store-image --file mac.png --preset 1920x1080 --background builtin:dunes --background-finish risograph"]),
        Command("brand get", summary: "The brand kit store-image --brand uses (Settings): colours, logo, type, caption style, watermark.",
                result: [ResultField("brand", brandShape)], handler: .system, examples: ["inlay brand get"]),
        Command("brand set", summary: "Change the brand kit; flags not given keep their value. Colours are a list (the first two make the brand background); a logo file is copied into Inlay's folder.",
                args: [Arg("colors", .string, summary: "Up to five colours, \"#RRGGBB,#RRGGBB\" (\"\" clears them)."),
                       Arg("logo", .path, summary: "A logo image (PNG with transparency is best); none removes it."),
                       Arg("logo-corner", .enum, summary: "Where the logo sits.", values: logoCorners),
                       Arg("font", .string, summary: "A font family (\"\" for the system font)."),
                       Arg("weight", .enum, summary: "The headline's weight.", values: fontWeights),
                       Arg("caption-color", .string, summary: "The words' colour #RRGGBB, or auto."),
                       Arg("align", .enum, summary: "How the words align.", values: ["left", "center", "right"]),
                       Arg("caption-position", .enum, summary: "Words above or below the device.", values: ["top", "bottom"]),
                       Arg("watermark", .string, summary: "A small line of text in a bottom corner, e.g. a URL (\"\" removes it)."),
                       Arg("watermark-opacity", .number, summary: "How strongly the watermark shows, 0 to 1.", min: 0, max: 1),
                       Arg("reset", .bool, summary: "Start from an empty kit before applying the other flags.", default: false)],
                result: [ResultField("brand", brandShape)], mutates: true, handler: .system,
                examples: ["inlay brand set --colors \"#0B1B3F,#3A5BD9\" --font \"Avenir Next\" --weight heavy",
                           "inlay brand set --logo ~/Desktop/logo.png --logo-corner top-left --watermark example.com --watermark-opacity 0.4",
                           "inlay brand set --reset"]),
    ]
}
