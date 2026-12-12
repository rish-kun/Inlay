import AppKit
import Annotations
import Imaging
import SnaplineUI

extension EditorWindowController {
    /// Canvas keys: Tab copies the hex colour under the cursor; Shottr's tool letters;
    /// Delete removes the selection; Return applies a pending crop; Esc clears crop/selection.
    func handleKeyUp(_ event: NSEvent) {
        if (event.keyCode == 18 || event.keyCode == 19), rulerTemporary {
            rulerTemporary = false
            updateRuler()
        }
    }

    /// Puts `c` on the clipboard in the user's colour format and says so.
    func copyColor(_ c: RGBA8?) {
        guard let c else { return }
        let text = preferences.colorFormat.string(c)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        Toast.show("Copied \(text)", swatch: NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1))
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Letters by what they type on the user's layout; other keys by position.
        let letter = SLKeys.letter(characters: event.charactersIgnoringModifiers, keyCode: event.keyCode)
        switch event.keyCode {
        case 48 where mods.isEmpty:
            copyColor(hoverColor)
            return true
        case 48 where mods == .option:
            // ⌥Tab: the keyboard into the options panel (View ▸ Focus Tool Options).
            focusToolOptions(nil)
            return true
        case 48 where mods == .shift:
            // Shift-Tab: the darkest colour near the pointer — the text colour.
            copyColor(hoverPoint.flatMap { ColorTools.darkest(baseImage, around: $0, convertToSRGB: preferences.convertToSRGB) })
            return true
        case _ where letter == "c" && mods.isEmpty && currentTool == .crop && pendingCrop != nil:
            // C in Select & Crop with a selection: its average colour (otherwise C is Counter).
            copyColor(pendingCrop.flatMap { ColorTools.average(baseImage, in: $0, convertToSRGB: preferences.convertToSRGB) })
            return true
        case 51, 117:
            delete(nil)
            return true
        case 36, 76:
            // Return imprints a showing ruler; otherwise it applies a pending crop.
            if showsRuler { imprintRuler() } else { commitCrop() }
            return true
        case 18...19 where mods.isEmpty && currentTool != .spotlight:
            // 1 and 2: horizontal and vertical ruler; held with another tool, a temporary one.
            if event.isARepeat { return true }
            rulerAxis = event.keyCode == 18 ? .horizontal : .vertical
            if currentTool != .ruler { rulerTemporary = true }
            updateRuler()
            return true
        case 123...126 where showsRuler && mods.isEmpty:
            nudgeRuler(keyCode: event.keyCode)
            return true
        case _ where letter == "p" && mods.isEmpty:
            setRulerUnits(points: !rulerInPoints)
            return true
        case 53:
            cancelGesture()
            if pendingCrop != nil { setPendingCrop(nil); return true }
            if selectedID != nil { select(nil); return true }
            // Shottr: Esc copies (if enabled) and closes. Redacting first (Settings ▸ Privacy) takes
            // a moment, so the window closes once the copy is made.
            if escCopies, redactsBeforeOutput {
                redactingFirst { [weak self] in
                    self?.copyImageThenClose()
                    self?.window?.performClose(nil)
                }
                return true
            }
            if escCopies { copyImage(nil) }
            window?.performClose(nil)
            return true
        default:
            break
        }
        // With the spotlight tool, 1–9 set how dark the spotlight dim is.
        if mods.isEmpty, currentTool == .spotlight, let ch = event.charactersIgnoringModifiers?.first,
           let n = ch.wholeNumberValue, (1...9).contains(n) {
            if n != editorDocument.spotlightDarkness { apply(.spotlightDarkness(old: editorDocument.spotlightDarkness, new: n)) }
            return true
        }
        if mods.isEmpty, let letter, let tool = Tool.forKey(letter) {
            currentTool = tool
            return true
        }
        return false
    }
}
