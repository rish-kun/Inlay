import AppKit
import Annotations
import Imaging

extension EditorWindowController {
    /// Canvas keys: Tab copies the hex colour under the cursor; Shottr's tool letters;
    /// Delete removes the selection; Return applies a pending crop; Esc clears crop/selection.
    func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch event.keyCode {
        case 48 where mods.isEmpty:
            guard let c = hoverColor else { return true }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ColorFormat.hex.string(c), forType: .string)
            return true
        case 51, 117:
            delete(nil)
            return true
        case 36, 76:
            commitCrop()
            return true
        case 53:
            if pendingCrop != nil { setPendingCrop(nil); return true }
            if selectedID != nil { select(nil); return true }
            // Shottr: Esc copies (if enabled) and closes.
            if escCopies { copyImage(nil) }
            window?.performClose(nil)
            return true
        default:
            break
        }
        if mods.isEmpty, let ch = event.charactersIgnoringModifiers?.first, let tool = Tool.forKey(ch), Self.implemented(.tool(tool)) {
            currentTool = tool
            return true
        }
        return false
    }
}
