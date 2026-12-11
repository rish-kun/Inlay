// Backdrop backgrounds beyond colour: built-in scenes drawn in code, a photo of the user's, an
// Unsplash photo (the one flag that connects to the network), and finishes that treat the
// background alone (risograph, oil, fluted glass…), never the screenshot. Shared by `doc backdrop`,
// `layout` and `mockup`.

extension Commands {
    /// `BuiltinBackground` raw values.
    public static let backgroundScenes = ["dunes", "ridges", "clouds", "paper", "aurora", "bloom"]
    /// `BackgroundFinish.Kind` raw values.
    public static let backgroundFinishes = ["risograph", "newsprint", "halftone", "dither", "oil", "watercolor", "ink", "fluted-glass",
                                            "cinematic", "soft-blur"]

    static let backgroundImageArg = Arg("background-image", .path,
                                        summary: "A photo of yours as the background, scaled to cover (copied into Inlay's background store, so the document keeps it if the file moves).")
    static let unsplashArg = Arg("unsplash", .string,
                                 summary: "An Unsplash photo as the background: a search (\"palm shadows\" takes the top landscape result), id:PHOTO_ID, or a photo's unsplash.com link. The only flag that connects to the network; the reply's attribution must be shown with the image.")
    static let backgroundFinishArg = Arg("background-finish", .enum,
                                         summary: "A finish for the background only (never the screenshot, device or annotations): risograph, newsprint, halftone, dither (one-bit), oil, watercolor, ink (ink wash), fluted-glass, cinematic (a film grade), soft-blur, or none.",
                                         values: ["none"] + backgroundFinishes)
    static let finishAmountArg = Arg("finish-amount", .number, summary: "How strongly the background finish shows, 0–100 (each finish has its own default).",
                                     min: 0, max: 100)
}
