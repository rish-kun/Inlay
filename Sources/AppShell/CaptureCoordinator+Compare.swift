import AppKit
import Capture
import Editor
import Layouts

// Before and after in the app: the Compare window, opened from two cards (Compare on a fanned-out
// pair), the two latest captures, two open documents, Capture After, or `inlay diff --open`. What
// it makes opens in an editor like a capture, and is kept like one.

extension CaptureCoordinator {
    /// Opens the Compare window with the pair (or shows it in the one open).
    func openCompare(before: CompareInput, after: CompareInput, mode: CompareMode? = nil) {
        CompareWindowController.show(before: before, after: after, mode: mode) { [weak self] image, scale in
            self?.openLayout(image, scale: scale)
        }
    }

    /// Compare Last Two Captures: the two newest kept captures, older one first.
    func compareLastTwo() async {
        guard settings.keepCaptureHistory else { Toast.show("Comparing captures needs capture history, in Settings ▸ General"); return }
        do throws(CLIError) {
            let after = try await cliLoadHistory("latest"), before = try await cliLoadHistory("latest~1")
            openCompare(before: CompareInput(image: before.image, scale: before.scale, name: before.id),
                        after: CompareInput(image: after.image, scale: after.scale, name: after.id))
        } catch {
            Toast.show("There aren't two captures to compare yet")
        }
    }

    /// Two open editors, the front one as after: what the human usually means by "this, against that".
    func compareOpenDocuments() {
        let open = openEditors.map(\.editor).filter { $0.window?.isVisible == true }
        let ordered = NSApp.orderedWindows.compactMap { w in open.first { $0.window === w } }
        guard ordered.count >= 2 else { Toast.show("Open two captures to compare them"); return }
        let after = ordered[0], before = ordered[1]
        openCompare(before: CompareInput(image: before.baseImage, scale: before.scriptScale),
                    after: CompareInput(image: after.baseImage, scale: after.scriptScale))
    }

    /// Capture After: the latest capture's area (or window) taken again, quietly, and the two
    /// opened in the Compare window. Without one remembered this run, the previous area against
    /// the newest kept capture.
    func captureAfter() async {
        guard settings.keepCaptureHistory, history != nil else {
            Toast.show("Capture After needs capture history, in Settings ▸ General")
            return
        }
        var area: CaptureArea?, beforeID: String?
        if let e = CaptureAreas.of(self).entries.last(where: { $0.history != nil }) {
            (area, beforeID) = (e.area, e.history)
        } else if let last = settings.lastArea {
            (area, beforeID) = (CaptureArea(rect: last.cgRect, displayID: last.displayID), "latest")
        }
        guard let area, let beforeID else { Toast.show("Take a capture first, then Capture After"); return }
        do throws(CLIError) {
            let before = try await cliLoadHistory(beforeID)
            var request = CLICaptureRequest(kind: area.windowID == nil ? .area : .window)
            if let id = area.windowID { request.window = .id(id) } else { request.rect = area.rect }
            let shot = try await cliCapture(request)
            CaptureAreas.of(self).record(area, doc: nil, history: shot.historyID)
            openCompare(before: CompareInput(image: before.image, scale: before.scale, name: before.id),
                        after: CompareInput(image: shot.image, scale: shot.scale, name: shot.historyID ?? "after"))
        } catch {
            switch error.code {
            case .permissionDenied: Toast.show("Inlay needs Screen Recording permission", kind: .error)
            case .busy: Toast.show("Inlay is busy with another capture")
            default: Toast.show(error.message, kind: .error)
            }
        }
    }
}
