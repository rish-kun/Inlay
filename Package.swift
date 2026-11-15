// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [.swiftLanguageMode(.v6)]

let package = Package(
    name: "Snapline",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Snapline", targets: ["Snapline"]),
    ],
    targets: [
        .executableTarget(name: "Snapline", dependencies: ["AppShell", "Capture", "Recognition"], swiftSettings: settings),
        .target(name: "AppShell", dependencies: ["Capture", "Overlay", "Editor", "Imaging", "Annotations", "SnaplineUI", "Recognition", "Pin", "ScrollCapture"], swiftSettings: settings),
        .target(name: "Editor", dependencies: ["Annotations", "Imaging", "SnaplineUI", "Recognition"], swiftSettings: settings),
        // Shottr-style custom-drawn controls; AppKit only.
        .target(name: "SnaplineUI", swiftSettings: settings),
        .target(name: "Overlay", dependencies: ["Capture", "Imaging", "SnaplineUI"], swiftSettings: settings),
        .target(name: "Capture", dependencies: ["Imaging"], swiftSettings: settings),
        .target(name: "Annotations", dependencies: ["Imaging"], swiftSettings: settings),
        .target(name: "Imaging", swiftSettings: settings),
        // Scrolling capture: frame matching, stitching and the capture session.
        .target(name: "ScrollCapture", dependencies: ["Capture", "Imaging", "SnaplineUI"], swiftSettings: settings),
        // Floating pinned screenshots.
        .target(name: "Pin", dependencies: ["Editor", "SnaplineUI"], swiftSettings: settings),
        // Vision OCR and QR detection.
        .target(name: "Recognition", swiftSettings: settings),
        // Test-only helpers; not part of any product, never linked into the app.
        .target(name: "TestSupport", swiftSettings: settings),

        .testTarget(name: "ImagingTests", dependencies: ["Imaging", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "CaptureTests", dependencies: ["Capture", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "OverlayTests", dependencies: ["Overlay", "TestSupport", "Imaging"], swiftSettings: settings),
        .testTarget(name: "AnnotationsTests", dependencies: ["Annotations", "Imaging", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "EditorTests", dependencies: ["Editor", "Annotations", "Imaging", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "SnaplineUITests", dependencies: ["SnaplineUI"], swiftSettings: settings),
        .testTarget(name: "PinTests", dependencies: ["Pin"], swiftSettings: settings),
        .testTarget(name: "ScrollCaptureTests", dependencies: ["ScrollCapture", "TestSupport", "Imaging"], swiftSettings: settings),
        .testTarget(name: "RecognitionTests", dependencies: ["Recognition", "TestSupport"], swiftSettings: settings),
        .testTarget(name: "AppShellTests", dependencies: ["AppShell", "Capture", "Overlay", "TestSupport", "Recognition"], swiftSettings: settings),
    ]
)
