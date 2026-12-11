// `inlay mockup`: screenshots shown on devices (a laptop, a phone, a tablet, a display, a browser
// window), arranged together in one new document, with where each screen landed.

extension Commands {
    /// Device kinds, as `DeviceFrame.Kind`'s raw values.
    public static let deviceKinds = ["laptop", "phone", "tablet", "display", "browser"]
    /// `DeviceScene.Preset`'s raw values.
    public static let mockupPresets = ["auto", "single", "laptop-phone", "tablet-phone", "laptop-tablet-phone", "side-by-side", "staircase", "rise"]

    static let mockups: [Command] = [
        Command("mockup", summary: "Show screenshots on devices, together in one new document: a laptop with a phone in front of its corner, phones side by side or stepping down, a laptop, tablet and phone, one device rising from the bottom edge. Devices keep their real proportions. Documents come first, in the order given, then files; per-image flags (device, finish, tilt, perspective, scale, offset, fit) take one value for all or one per image in that order. Returns the new document and each screen's frame and corners.",
                args: [Arg("doc", .docID, summary: "A document to show: its crop goes on the screen and its annotations draw over the device, so one reaching past the crop breaks out. Repeat the flag or separate ids with commas.",
                           list: true),
                       Arg("file", .path, summary: "An image file to show (e.g. an iPhone screenshot). Repeat the flag or separate paths with commas.", list: true),
                       Arg("device", .enum, summary: "The device for each image; auto picks from its shape (tall: phone, 3:4: tablet, wide: laptop).",
                           values: ["auto"] + deviceKinds, default: "auto", list: true),
                       Arg("finish", .enum, summary: "Light (silver) or dark devices; a browser window's title bar.", values: ["light", "dark"], default: "light",
                           list: true),
                       Arg("preset", .enum, summary: "The arrangement; auto picks from the devices (one: single; laptop + phone: laptop-phone; tablet + phone: tablet-phone; laptop, tablet and phone: laptop-tablet-phone; else side-by-side).",
                           values: mockupPresets, default: "auto"),
                       Arg("tilt", .number, summary: "Degrees each device turns, clockwise.", min: -30, max: 30, default: 0, list: true),
                       Arg("perspective", .enum, summary: "A subtle 3D turn: the named side recedes.", values: ["none", "left", "right", "back"], default: "none",
                           list: true),
                       Arg("scale", .number, summary: "Each device's size against its real one (e.g. 1.2 for a larger phone).", min: 0.2, max: 3, default: 1, list: true),
                       Arg("offset", .points, summary: "Nudges, \"dx,dy dx,dy …\" one per image, in fractions of the device's own width and height (y down).",
                           minCount: 1),
                       Arg("fit", .enum, summary: "fill covers the screen (a tall picture keeps its top); fit shows it whole on bars of its edge colour.",
                           values: ["fill", "fit"], default: "fill", list: true),
                       Arg("background", .string, summary: "transparent, a backdrop preset (coral, sonoma, … black; not desktop), a built-in scene builtin:NAME (dunes, ridges, clouds, paper, aurora, bloom), a colour #RRGGBB, or a gradient #RRGGBB,#RRGGBB.",
                           default: "sky"),
                       Arg("background-image", .path, summary: "A picture to put behind the devices, scaled to cover (instead of --background)."),
                       unsplashArg, backgroundFinishArg, finishAmountArg,
                       Arg("aspect", .enum, summary: "Aspect ratio of the picture (auto hugs the devices; rise defaults to 4:5 or wider).", values: backdropAspects,
                           default: "auto"),
                       Arg("padding", .number, summary: "Room round the devices, in percent of their larger extent.", min: 0, max: 40, default: 8),
                       Arg("shadow", .number, summary: "Shadow strength.", min: 0, max: 1, default: 0.6),
                       Arg("width", .int, summary: "The picture's width in pixels (default: as sharp as the screenshots allow, at least 2400 on the long side).",
                           min: 200, max: 12_000),
                       Arg("show", .bool, summary: "Open the new document in a visible editor and activate the app (otherwise it stays hidden).", default: false),
                       Arg("out", .path, summary: "Also export the new document here (a file, or a folder for the default name)."),
                       Arg("force", .bool, summary: "Overwrite an existing --out file.", default: false)],
                groups: [ArgGroup(.atLeastOne, ["doc", "file"]), ArgGroup(.atMostOne, ["background", "background-image", "unsplash"])],
                result: [ResultField("doc", "doc_id"), ResultField("width", "int (pixels)"), ResultField("height", "int (pixels)"),
                         ResultField("preset", "string (auto resolved)"),
                         ResultField("devices", "[{source: doc id or file path, device, finish, frame: rect, screen: rect, screen_corners: [[x,y] ×4: top-left, top-right, bottom-right, bottom-left]}] in input order, pixels in the new document"),
                         ResultField("attribution", "{text, photographer, photographer_url, photo_url, source, photo_id} (with --unsplash: show it with the image)"),
                         ResultField("export", "{path, width, height, bytes, format} (with --out)")],
                mutates: true, handler: .doc,
                examples: ["inlay mockup --doc d1 --file ~/Desktop/phone.png --out ./devices.png",
                           "inlay mockup --doc d1 --device laptop --background builtin:dunes --background-finish oil",
                           "inlay mockup --doc d1 --doc d2 --device laptop,phone --finish dark --background dusk",
                           "inlay mockup --file a.png,b.png,c.png --device phone --preset staircase --background monterey",
                           "inlay mockup --file phone.png --preset rise --tilt -8 --aspect 4:5",
                           "inlay mockup --doc d1 --device laptop --perspective left --background transparent"]),
    ]
}
