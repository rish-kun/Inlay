import AppKit
import Annotations
import Editor
import Foundation
import Publish
import SnaplineUI

// Guides and Store Images in the app: the guide store each coordinator uses, captures becoming
// steps while a guide is on, the menu-bar rows, and the two windows.

extension CaptureCoordinator {
    private static var guideCenters: [ObjectIdentifier: GuideCenter] = [:]

    /// The guides. The app's (one with a capture history) keeps them in Application Support;
    /// tests and self-test builds get a temporary folder of their own, so they never touch the user's.
    var guides: GuideCenter {
        get {
            let key = ObjectIdentifier(self)
            if let c = Self.guideCenters[key] { return c }
            let c = history != nil ? GuideCenter.shared
                : GuideCenter(store: GuideStore(directory: FileManager.default.temporaryDirectory.appending(path: "inlay-guides-\(UUID().uuidString)")))
            Self.guideCenters[key] = c
            return c
        }
        set { Self.guideCenters[ObjectIdentifier(self)] = newValue }
    }

    /// A capture the human took while a guide is on: its next step, said in a toast.
    /// Returns whether it was added.
    @discardableResult
    func addToGuide(_ image: CGImage, scale: CGFloat) -> Bool {
        let center = guides
        guard center.active != nil, center.add(image, scale: scale) != nil, let g = center.active else { return false }
        Toast.show("Step \(g.steps.count) added to \(g.title)", kind: .success,
                   action: Toast.Action("Show Guide") { [weak self] in self?.showGuide(g.id) })
        return true
    }

    // MARK: Windows

    func showGuide(_ id: String? = nil) {
        GuideWindowController.show(center: guides, guide: id, actions: guideActions())
    }

    func startGuide() {
        let g = guides.start()
        Toast.show("Guide on: each capture becomes a step", kind: .info, action: Toast.Action("Show Guide") { [weak self] in self?.showGuide(g.id) })
    }

    /// Ends the guide that's on and opens its window ready to export.
    func endGuide() {
        guard let g = guides.end() else { return }
        GuideWindowController.show(center: guides, guide: g.id, actions: guideActions(), offerExport: !g.steps.isEmpty)
    }

    private func guideActions() -> GuideWindowActions {
        GuideWindowActions(edit: { [weak self] guideID, stepID in self?.editGuideStep(guideID, stepID) },
                           backdrop: { [weak self] in self?.settings.lastBackdrop ?? Backdrop.default })
    }

    /// A step in the editor, as it was left (its annotations still editable). Closing the editor
    /// writes the result back into the step.
    func editGuideStep(_ guideID: String, _ stepID: UUID) {
        let center = guides
        guard let guide = center.guide(guideID), let step = guide.steps.first(where: { $0.id == stepID }),
              let original = center.store.original(guideID, step: stepID) else { return }
        let document = (try? Data(contentsOf: center.store.documentURL(guideID, step: stepID)))
            .flatMap { try? JSONDecoder().decode(EditorDocument.Snapshot.self, from: $0) }
        let editor = openEditor(original, scale: CGFloat(step.scale), historyID: nil, restoring: document.map { ($0, [:]) })
        let closing = editor.onClose
        editor.onClose = { [weak editor] in
            if let editor, let image = editor.exportImage() {
                let snapshot = try? JSONEncoder().encode(editor.historyState().document)
                center.replace(guideID, step: stepID, image: image, original: original, document: snapshot)
            }
            closing?()
        }
    }

    func showStoreImages(_ images: [CGImage] = []) {
        StoreImageWindowController.show(images: images, sources: StoreImageSources(
            settings: { [weak self] in self?.settings.brandKit ?? BrandKit() },
            saveBrand: { [weak self] kit in self?.settings.brandKit = kit },
            keepLogo: { [weak self] url in try? self?.settings.keepBrandLogo(url) },
            template: { [weak self] in self?.settings.storeTemplate },
            saveTemplate: { [weak self] t in self?.settings.storeTemplate = t },
            recents: { [weak self] in await self?.recentCapturesForLayout(limit: 6).map(\.image) ?? [] }))
    }
}

extension StatusMenu {
    /// Guide rows: Start Guide, or while one is on, its window and End Guide.
    static func guideRows(_ coordinator: CaptureCoordinator?) -> [SLMenuPanel.Row] {
        guard let coordinator else { return [] }
        if let g = coordinator.guides.active {
            let steps = g.steps.count == 1 ? "1 step" : "\(g.steps.count) steps"
            return [.item(title: "Show Guide", shortcut: steps, checked: nil) { coordinator.showGuide(g.id) },
                    .item(title: "End Guide…", shortcut: nil, checked: nil) { coordinator.endGuide() }]
        }
        return [.item(title: "Start Guide", shortcut: nil, checked: nil) { coordinator.startGuide() }]
    }
}
