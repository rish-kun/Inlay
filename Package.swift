// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [.swiftLanguageMode(.v6)]

let package = Package(
    name: "Snapline",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Inlay", targets: ["Inlay"]),
        // The `inlay` command line. Not called `inlay`: on a case-insensitive disk it would collide with
        // the app's `Inlay` binary. build-app.sh copies it to Inlay.app/Contents/Helpers/inlay.
        .executable(name: "InlayCLI", targets: ["InlayCLI"]),
    ],
    targets: [
        .executableTarget(name: "Inlay", dependencies: ["AppShell", "Capture", "Recognition"], swiftSettings: settings),
        .target(name: "AppShell", dependencies: ["Capture", "Overlay", "Editor", "Imaging", "Annotations", "SnaplineUI", "Recognition", "Pin", "ScrollCapture", "InlayProtocol", "Layouts", "Recording", "Publish"], swiftSettings: settings),
        .target(name: "Editor", dependencies: ["Recording", "Annotations", "Imaging", "SnaplineUI", "Recognition", "Layouts"], swiftSettings: settings),
        // Shottr-style custom-drawn controls; AppKit only.
        .target(name: "SnaplineUI", swiftSettings: settings),
        .target(name: "Overlay", dependencies: ["Capture", "Imaging", "SnaplineUI"], swiftSettings: settings),
        .target(name: "Capture", dependencies: ["Imaging"], swiftSettings: settings),
        .target(name: "Annotations", dependencies: ["Imaging"], swiftSettings: settings),
        .target(name: "Imaging", swiftSettings: settings),
        // Layouts: several images composed into one (grid, masonry, row, column, stack).
        .target(name: "Layouts", dependencies: ["Annotations", "Imaging"], swiftSettings: settings),
        // Scrolling capture: frame matching, stitching and the capture session.
        .target(name: "ScrollCapture", dependencies: ["Capture", "Imaging", "SnaplineUI"], swiftSettings: settings),
        // Screen recording: ScreenCaptureKit → MP4, click and key overlays, GIF and trim export, and its windows.
        .target(name: "Recording", dependencies: ["Annotations", "Capture", "Imaging", "SnaplineUI"], swiftSettings: settings),
        // Guides (step-by-step how-tos from captures) and store and social images: their models, exports and windows.
        .target(name: "Publish", dependencies: ["Annotations", "Imaging", "SnaplineUI", "Editor"], swiftSettings: settings),
        // Floating pinned screenshots.
        .target(name: "Pin", dependencies: ["Editor", "SnaplineUI"], swiftSettings: settings),
        // Vision OCR and QR detection.
        .target(name: "Recognition", swiftSettings: settings),
        // The capture library: a SQLite (FTS5) search index and on-device descriptions (title,
        // summary, tags) from Vision and Apple's Foundation Models. Not wired into the app yet.
        .target(name: "Library", dependencies: ["Recognition"], swiftSettings: settings,
                linkerSettings: [.linkedLibrary("sqlite3")]),
        // The CLI's wire format and command table, shared by the CLI and the app. Foundation-free.
        .target(name: "InlayProtocol", swiftSettings: settings),
        // The thin `inlay` client: parses, sends one request to the running app, prints the reply. Foundation-free.
        // SwiftPM links Foundation into every executable; -dead_strip_dylibs drops it again (nothing uses it),
        // which saves ~2 ms of start-up per call.
        .executableTarget(name: "InlayCLI", dependencies: ["InlayProtocol"], swiftSettings: settings,
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-dead_strip_dylibs"])]),
        // Test-only helpers; not part of any product, never linked into the app.
        .target(name: "TestSupport", swiftSettings: settings),

        .testTarget(name: "ImagingTests", dependencies: ["Imaging", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "CaptureTests", dependencies: ["Capture", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "OverlayTests", dependencies: ["Overlay", "TestSupport", "Imaging"], swiftSettings: settings),
        .testTarget(name: "AnnotationsTests", dependencies: ["Annotations", "Imaging", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "EditorTests", dependencies: ["Editor", "Annotations", "Imaging", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "SnaplineUITests", dependencies: ["SnaplineUI"], swiftSettings: settings),
        .testTarget(name: "PinTests", dependencies: ["Pin"], swiftSettings: settings),
        .testTarget(name: "ScrollCaptureTests", dependencies: ["ScrollCapture", "Capture", "TestSupport", "Imaging"], swiftSettings: settings),
        .testTarget(name: "LibraryTests", dependencies: ["Library", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "RecognitionTests", dependencies: ["Recognition", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "InlayProtocolTests", dependencies: ["InlayProtocol"], swiftSettings: settings),
        .testTarget(name: "LayoutsTests", dependencies: ["Layouts", "Annotations", "Imaging", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "RecordingTests", dependencies: ["Annotations", "Recording", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "PublishTests", dependencies: ["Publish", "Annotations", "Imaging", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "AppShellTests", dependencies: ["AppShell", "Capture", "Overlay", "TestSupport", "Recognition"], swiftSettings: settings),
    ]
)
