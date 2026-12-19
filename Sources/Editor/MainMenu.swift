import AppKit

/// The app's main menu, built in code (a SwiftPM app has no nib). Editor items are
/// nil-targeted, so the key editor window's controller handles them.
@MainActor
public enum MainMenu {
    public static func install() {
        let main = NSMenu()
        main.addItem(submenu("Inlay", [
            item("About Inlay", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", Selector(("showSettings:")), ","),
            .separator(),
            item("Quit Inlay", #selector(NSApplication.terminate(_:)), "q"),
        ]))
        main.addItem(submenu("File", [
            item("Copy Image", #selector(EditorWindowController.copyImage(_:)), "c", [.command, .shift]),
            item("Save", #selector(EditorWindowController.saveImage(_:)), "s"),
            item("Save As…", #selector(EditorWindowController.saveImageAs(_:)), "s", [.command, .shift]),
            item("Export Animation…", #selector(EditorWindowController.exportAnimation(_:))),
            item("Pin to Screen", #selector(EditorWindowController.pinImage(_:)), "p"),
            .separator(),
            item("Open File…", Selector(("openImageFile:")), "o", [.command, .shift]),
            item("Open From Clipboard", Selector(("openFromClipboard:")), "v", [.command, .shift]),
            item("Previous Capture", #selector(EditorWindowController.previousCapture(_:)), "["),
            item("Next Capture", #selector(EditorWindowController.nextCapture(_:)), "]"),
            // This document against the one open behind it, in the Compare window (the app answers it).
            item("Compare With Previous Window", Selector(("compareOpenDocuments:"))),
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ]))
        main.addItem(submenu("Edit", [
            item("Undo", #selector(EditorWindowController.editorUndo(_:)), "z"),
            item("Redo", #selector(EditorWindowController.editorRedo(_:)), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Delete", #selector(NSText.delete(_:)), "\u{8}", []),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("Copy Text (OCR)", #selector(EditorWindowController.recognizeTextInImage(_:)), "t", [.command, .shift]),
            .separator(),
            item("Reset Crop", #selector(EditorWindowController.resetCrop(_:)), ""),
        ]))
        let resize = NSMenu(title: "Resize")
        for percent in [25, 33, 50, 100, 200, 400] {
            let i = item("\(percent)%", #selector(EditorWindowController.resizeImage(_:)))
            i.tag = percent
            resize.addItem(i)
        }
        let resizeItem = NSMenuItem(title: "Resize", action: nil, keyEquivalent: "")
        resizeItem.submenu = resize
        main.addItem(submenu("Image", [
            item("Rotate Clockwise", #selector(EditorWindowController.rotateClockwise(_:)), "r"),
            item("Rotate Counterclockwise", #selector(EditorWindowController.rotateCounterclockwise(_:)), "r", [.command, .shift]),
            .separator(),
            resizeItem,
            item("Rasterize", #selector(EditorWindowController.rasterize(_:)), "r", [.command, .option]),
            .separator(),
            item("Effects…", #selector(EditorWindowController.showEffects(_:))),
            item("Clear Effects", #selector(EditorWindowController.clearEffects(_:))),
            .separator(),
            item("Redact Sensitive Info", #selector(EditorWindowController.redactSensitiveInfo(_:)), "b", [.command, .shift]),
        ]))
        main.addItem(submenu("View", [
            item("Zoom In", #selector(EditorWindowController.zoomIn(_:)), "+"),
            item("Zoom Out", #selector(EditorWindowController.zoomOut(_:)), "-"),
            item("Fit", #selector(EditorWindowController.zoomToFit(_:)), "1"),
            item("100%", #selector(EditorWindowController.zoomToActualSize(_:)), "0"),
            item("Zoom to Selection", #selector(EditorWindowController.zoomToSelection(_:)), "2"),
            .separator(),
            item("Hide Tool Options", #selector(EditorWindowController.toggleToolOptions(_:)), "o", [.command, .option]),
            item("Focus Tool Options", #selector(EditorWindowController.focusToolOptions(_:)), "\t", [.option]),
        ]))
        NSApp.mainMenu = main
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        top.submenu = menu
        return top
    }

    private static func item(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        return i
    }
}
