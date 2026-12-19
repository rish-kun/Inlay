import AppKit
import ApplicationServices
import Capture
import Editor
import Imaging
import InlayProtocol
import Overlay
import SnaplineUI

// status, app.*, permissions.request, cancel, displays.list, windows.list and settings.* (spec §3.3, §3.6).

extension CLIHandlers {
    static var system: [String: CLIHandler] {
        [
            "status": { _, ctx throws(CLIError) in
                ["running": true, "app_version": .string(appVersion), "protocol": JSON(protocolVersion),
                 "schema_hash": .string(Commands.schemaHash),
                 "cli_enabled": .bool(CLIServer.enabledOverride ?? ctx.settings.allowCommandLine),
                 "permissions": ["screen_recording": .bool(Permissions.screenCaptureGranted),
                                 "accessibility": .bool(AXIsProcessTrusted())],
                 "busy": .bool(ctx.coordinator.busy), "docs": JSON(ctx.sessions.count), "pid": JSON(Int(getpid()))]
            },
            "app.launch": { _, _ throws(CLIError) in
                ["running": true, "launched": false, "app_version": .string(appVersion)]
            },
            "app.quit": { _, _ throws(CLIError) in
                // After the reply has gone out; quitting keeps open editors in history, as always.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
                return ["quitting": true]
            },
            "app.settings": { req, ctx throws(CLIError) in
                let tabs = ["general", "capture", "hotkeys", "styles", "advanced"]
                let tab = req.argString("tab") ?? "general"
                guard let index = tabs.firstIndex(of: tab) else { throw .usage("Unknown tab \(tab).") }
                guard let hotkeys = ctx.coordinator.hotkeys else { throw .invalidState("Settings can't open yet.") }
                SettingsWindowController.show(hotkeys: hotkeys)
                let bar = NSApp.windows.first { $0.title == "Settings" }?.contentView.flatMap { findTabBar(in: $0) }
                bar?.select(index, fromUser: true)
                return ["tab": .string(bar == nil ? "general" : tab)]
            },
            "permissions.request": { req, _ throws(CLIError) in
                let which = req.argString("permission") ?? ""
                let granted: Bool, opened: Bool
                switch which {
                case "screen-recording":
                    granted = Permissions.screenCaptureGranted
                    if !granted { Permissions.requestScreenCapture(); Permissions.openScreenCaptureSettings() }
                    opened = !granted
                case "accessibility":
                    granted = AXIsProcessTrusted()
                    if !granted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                    opened = !granted
                default:
                    throw .usage("Unknown permission \(which): screen-recording or accessibility.")
                }
                return ["permission": .string(which), "granted": .bool(granted), "opened": .bool(opened),
                        "message": .string(granted ? "Already granted." : "Opened System Settings; the user has to turn Inlay on there.")]
            },
            "cancel": { _, _ throws(CLIError) in
                ["cancelled": .bool(CLIServer.active?.cancelRunning() ?? false)]
            },
            "displays.list": { _, _ throws(CLIError) in
                let displays = displaysJSON()
                return ["coordinates": .string(coordinateConvention), "count": JSON(displays.count), "displays": .array(displays)]
            },
            "windows.list": { req, _ throws(CLIError) in
                let all = CLIWindowList.windows(allLayers: req.argBool("all") ?? false)
                let windows = CLIWindowList.filter(all, app: req.argString("app"), title: req.argString("title"))
                return ["coordinates": .string(coordinateConvention), "windows": .array(windows.map { JSON(CLIWindowList.json($0)) })]
            },
            "settings.list": { _, ctx throws(CLIError) in
                ["settings": .array(Commands.settings.map { arg in
                    var o: [(String, JSON)] = [("key", .string(arg.name)), ("type", .string(arg.type.rawValue)),
                                               ("value", CLISettings.get(arg.name, ctx.settings)), ("default", arg.defaultValue ?? .null)]
                    if !arg.values.isEmpty { o.append(("values", .array(arg.values.map { .string($0) }))) }
                    if let min = arg.min { o.append(("min", .number(min))) }
                    if let max = arg.max { o.append(("max", .number(max))) }
                    return JSON(o)
                })]
            },
            "settings.get": { req, ctx throws(CLIError) in
                let key = req.argString("key") ?? ""
                guard Commands.settings.contains(where: { $0.name == key }) else { throw .usage("Unknown setting \(key).", hint: "inlay settings list") }
                return ["key": .string(key), "value": CLISettings.get(key, ctx.settings)]
            },
            "settings.set": { req, ctx throws(CLIError) in
                let key = req.argString("key") ?? ""
                guard let arg = Commands.settings.first(where: { $0.name == key }) else {
                    throw .usage("Unknown setting \(key).", hint: "inlay settings list")
                }
                let previous = CLISettings.get(key, ctx.settings)
                let value = try CLISettings.coerce(req["value"] ?? .null, for: arg)
                try CLISettings.set(key, value, ctx.settings, coordinator: ctx.coordinator)
                return ["key": .string(key), "value": CLISettings.get(key, ctx.settings), "previous": previous]
            },
        ]
    }

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? Commands.version
    }

    /// How every screen coordinate the CLI takes and gives is measured.
    static let coordinateConvention =
        "global points; origin at the top-left of the main display; y grows down; other displays may have negative x or y. --display N makes --rect relative to that display's top-left."

    /// The `displays list` index (1-based, as `--display N` takes it) of the display with this id.
    @MainActor static func displayIndex(id: CGDirectDisplayID) -> Int? {
        NSScreen.screens.firstIndex { DisplayInfo(screen: $0).id == id }.map { $0 + 1 }
    }

    @MainActor static func displaysJSON() -> [JSON] {
        let primaryHeight = DisplayInfo.primaryHeight
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.enumerated().map { i, screen in
            let d = DisplayInfo(screen: screen)
            let frame = ScreenGeometry.appKitToCG(screen.frame, primaryHeight: primaryHeight)
            let visible = ScreenGeometry.appKitToCG(screen.visibleFrame, primaryHeight: primaryHeight)
            return ["index": JSON(i + 1), "id": JSON(Int(d.id)), "name": .string(screen.localizedName),
                    "main": .bool(d.id == CGMainDisplayID()), "has_mouse": .bool(NSMouseInRect(mouse, screen.frame, false)),
                    "frame": CLIGeometry.json(frame), "visible_frame": CLIGeometry.json(visible),
                    "scale": .number(Double(d.scale)),
                    "pixel_size": [JSON(Int((frame.width * d.scale).rounded())), JSON(Int((frame.height * d.scale).rounded()))]]
        }
    }

    @MainActor private static func findTabBar(in view: NSView) -> SLTabBar? {
        if let bar = view as? SLTabBar { return bar }
        for sub in view.subviews { if let bar = findTabBar(in: sub) { return bar } }
        return nil
    }
}

/// `settings` keys (kebab-case, `Commands.settings`) against `Settings`.
@MainActor
enum CLISettings {
    static func get(_ key: String, _ s: Settings) -> JSON {
        switch key {
        case "after-capture-show": .bool(s.afterCaptureShow)
        case "after-capture-copy": .bool(s.afterCaptureCopy)
        case "after-capture-save": .bool(s.afterCaptureSave)
        case "area-presentation": .string(s.areaPresentation.rawValue)
        case "thumbnail-hide": .string(s.thumbnailHide.rawValue)
        case "thumbnail-auto-close": .string(s.thumbnailAutoClose == .never ? "never" : "\(s.thumbnailAutoClose.rawValue)s")
        case "capture-sound": .bool(s.captureSound)
        case "haptic-feedback": .bool(s.hapticFeedback)
        case "save-format": .string(s.saveFormat.rawValue)
        case "save-folder": .string(s.saveFolder.path)
        case "file-name-template": .string(s.fileNameTemplate)
        case "downscale-retina": .bool(s.downscaleRetina)
        case "capture-cursor": .string(s.captureCursor.rawValue)
        case "window-background": .string(kebab(s.windowBackground.rawValue))
        case "window-solid-color": .string(s.windowSolidColor)
        case "window-shadow": .bool(s.windowShadow)
        case "window-padding": JSON(s.windowPadding)
        case "hide-desktop-icons": .bool(s.hideDesktopIcons)
        case "crosshair-lines": .bool(s.crosshairLines)
        case "all-in-one-mode": .string(s.allInOneMode.rawValue)
        case "extended-canvas": .string(kebab(s.extendedCanvas.rawValue))
        case "esc-copies": .bool(s.escCopies)
        case "color-format": .string(colorFormatNames[s.colorFormat] ?? s.colorFormat.rawValue)
        case "contrast-mode": .string(s.contrastMode.rawValue)
        case "convert-to-srgb": .bool(s.convertToSRGB)
        case "ocr-language": .string(s.ocrLanguage ?? "auto")
        case "ocr-remove-line-breaks": .bool(s.ocrRemoveLineBreaks)
        case "scroll-max-height": JSON(s.scrollMaxHeight)
        case "scroll-speed": JSON(s.scrollSpeed)
        case "keep-capture-history": .bool(s.keepCaptureHistory)
        case "hide-menu-bar-icon": .bool(s.hideMenuBarIcon)
        case "launch-at-login": .bool(s.launchAtLogin)
        case "notify-on-command-line-capture": .bool(s.notifyOnCommandLineCapture)
        case "keep-agent-skill": .bool(s.keepAgentSkill)
        case "learn-app-styles": .bool(s.learnAppStyles)
        case "pin-opacity": JSON(s.pinOpacity)
        case "pin-click-through": .bool(s.pinClickThrough)
        default: .null
        }
    }

    static func set(_ key: String, _ v: JSON, _ s: Settings, coordinator: CaptureCoordinator) throws(CLIError) {
        func raw<T: RawRepresentable>(_ make: (String) -> T?) throws(CLIError) -> T where T.RawValue == String {
            guard let str = v.string, let value = make(camel(str)) else { throw .usage("\(key) can't be \(v.serialized()).") }
            return value
        }
        switch key {
        case "after-capture-show": s.afterCaptureShow = v.bool!
        case "after-capture-copy": s.afterCaptureCopy = v.bool!
        case "after-capture-save": s.afterCaptureSave = v.bool!
        case "area-presentation": s.areaPresentation = try raw(AreaPresentation.init(rawValue:))
        case "thumbnail-hide": s.thumbnailHide = try raw(ThumbnailHide.init(rawValue:))
        case "thumbnail-auto-close":
            let seconds = v.string == "never" ? 0 : Int(v.string?.dropLast() ?? "") ?? -1
            guard let value = ThumbnailAutoClose(rawValue: seconds) else { throw .usage("thumbnail-auto-close can't be \(v.serialized()).") }
            s.thumbnailAutoClose = value
        case "capture-sound": s.captureSound = v.bool!
        case "haptic-feedback": s.hapticFeedback = v.bool!
        case "save-format": s.saveFormat = try raw(SaveFormat.init(rawValue:))
        case "save-folder":
            let path = (v.string! as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { throw .notFound("No folder \(path).") }
            s.saveFolder = URL(fileURLWithPath: path)
        case "file-name-template": s.fileNameTemplate = v.string!
        case "downscale-retina": s.downscaleRetina = v.bool!
        case "capture-cursor": s.captureCursor = try raw(CaptureCursor.init(rawValue:))
        case "window-background": s.windowBackground = try raw(WindowBackground.init(rawValue:))
        case "window-solid-color":
            guard let str = v.string, str.count == 7, RGBA8(hex: str) != nil else { throw .usage("window-solid-color takes #RRGGBB.") }
            s.windowSolidColor = str.uppercased()
        case "window-shadow": s.windowShadow = v.bool!
        case "window-padding": s.windowPadding = v.int!
        case "hide-desktop-icons": s.hideDesktopIcons = v.bool!
        case "crosshair-lines": s.crosshairLines = v.bool!
        case "all-in-one-mode": s.allInOneMode = try raw(CaptureMode.init(rawValue:))
        case "extended-canvas": s.extendedCanvas = try raw(ExtendedCanvas.init(rawValue:))
        case "esc-copies": s.escCopies = v.bool!
        case "color-format":
            guard let value = colorFormatNames.first(where: { $0.value == v.string })?.key else { throw .usage("color-format can't be \(v.serialized()).") }
            s.colorFormat = value
        case "contrast-mode": s.contrastMode = try raw(ContrastMode.init(rawValue:))
        case "convert-to-srgb": s.convertToSRGB = v.bool!
        case "ocr-language": s.ocrLanguage = v.string == "auto" ? nil : v.string
        case "ocr-remove-line-breaks": s.ocrRemoveLineBreaks = v.bool!
        case "scroll-max-height": s.scrollMaxHeight = v.int!
        case "scroll-speed": s.scrollSpeed = v.int!
        case "keep-capture-history":
            s.keepCaptureHistory = v.bool!
            // As the Settings checkbox: turning it off deletes what was kept.
            if !v.bool! { coordinator.clearCaptureHistory() }
        case "hide-menu-bar-icon": s.hideMenuBarIcon = v.bool!
        case "launch-at-login":
            guard LoginItem.set(v.bool!) else { throw .internal("macOS refused to change the login item.") }
            s.launchAtLogin = v.bool!
        case "notify-on-command-line-capture": s.notifyOnCommandLineCapture = v.bool!
        case "keep-agent-skill": s.keepAgentSkill = v.bool!
        case "learn-app-styles": s.learnAppStyles = v.bool!
        case "pin-opacity": s.pinOpacity = v.int!
        case "pin-click-through": s.pinClickThrough = v.bool!
        default:
            throw .usage("Unknown setting \(key).", hint: "inlay settings list")
        }
    }

    /// The value as the key's JSON type: a bool, a whole number in range, one of the values, or text.
    /// Strings are accepted for every type (`settings set KEY VALUE` from a shell).
    nonisolated static func coerce(_ v: JSON, for arg: Arg) throws(CLIError) -> JSON {
        let bad = CLIError.usage("\(arg.name) can't be \(v.serialized()).", hint: "inlay settings list")
        switch arg.type {
        case .bool:
            if let b = v.bool { return .bool(b) }
            switch v.string?.lowercased() {
            case "true", "yes", "on", "1": return true
            case "false", "no", "off", "0": return false
            default: throw bad
            }
        case .int, .number:
            guard let n = v.double ?? v.string.flatMap(Double.init), n.rounded() == n || arg.type == .number else { throw bad }
            if let min = arg.min, n < min { throw .usage("\(arg.name) is at least \(Int(min)).") }
            if let max = arg.max, n > max { throw .usage("\(arg.name) is at most \(Int(max)).") }
            return .number(n)
        case .enum:
            guard let str = v.string, arg.values.contains(str) else {
                throw .usage("\(arg.name) is one of \(arg.values.joined(separator: ", ")).")
            }
            return .string(str)
        default:
            if let str = v.string {
                if !arg.keywords.isEmpty, arg.keywords.contains(str) { return .string(str) }
                return .string(str)
            }
            if let n = v.double { return .string(JSON.number(n).serialized()) }
            throw bad
        }
    }

    private static let colorFormatNames: [ColorFormat: String] = [
        .hex: "hex", .hexNoHash: "hex-no-hash", .cssRGBA: "css-rgba", .rgb: "rgb", .oklch: "oklch",
    ]

    /// `trimShadow` → `trim-shadow`.
    nonisolated static func kebab(_ s: String) -> String {
        s.reduce(into: "") { out, c in
            if c.isUppercase { out += "-" + c.lowercased() } else { out.append(c) }
        }
    }

    /// `trim-shadow` → `trimShadow`.
    nonisolated static func camel(_ s: String) -> String {
        let parts = s.split(separator: "-")
        guard let first = parts.first else { return s }
        return String(first) + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }
}
