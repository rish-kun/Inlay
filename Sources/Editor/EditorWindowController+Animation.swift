import Annotations
import AppKit
import Recording
import SnaplineUI
import UniformTypeIdentifiers

extension EditorWindowController {
    @objc func exportAnimation(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        finishTextEditing()
        let sheet = AnimationSheet(editor: self)
        window.beginSheet(sheet) { [sheet] _ in sheet.job?.cancel() }
    }
}

/// Keep the options and Cancel in place while exporting. No timer: each encoded frame
/// reports its own progress, and the sheet owns the task for as long as it is open.
@MainActor
final class AnimationSheet: NSPanel {
    private weak var editor: EditorWindowController?
    private let format = SLRadioGroup(options: ["MP4", "GIF"])
    private let speed = SLRadioGroup(options: ["Relaxed", "Normal", "Quick"], selected: 1)
    private let zoom = SLCheckbox(title: "Slow push-in", isOn: true)
    private let status = SLLabel("", style: .info)
    private let save = SLButton(title: "Export…", style: .primary)
    private let cancel = SLButton(title: "Cancel")
    private(set) var job: Task<Void, Never>?

    init(editor: EditorWindowController) {
        self.editor = editor
        let bounds = CGRect(x: 0, y: 0, width: 380, height: 244)
        super.init(contentRect: bounds, styleMask: [.titled], backing: .buffered, defer: true)
        title = "Export Animation"
        let view = SheetBackground(frame: bounds)
        contentView = view
        func place(_ v: NSView, _ x: CGFloat, _ y: CGFloat) {
            v.frame = CGRect(origin: CGPoint(x: x, y: y), size: v.intrinsicContentSize)
            view.addSubview(v)
        }
        place(SLLabel("Format"), 20, 205)
        place(format, 92, 203)
        place(SLLabel("Speed"), 20, 169)
        place(speed, 92, 167)
        place(zoom, 92, 131)
        status.maxWidth = 340
        if editor.editorDocument.annotations.contains(where: { $0.shape.isConceal }) {
            status.text = "The opening shows what’s under redactions. Use Image ▸ Rasterize first to keep those pixels hidden."
        } else if editor.preferences.redaction.beforeOutput {
            status.text = "Automatic redaction applies to Copy and Save only. The animation shows the original screenshot."
        } else if editor.editorDocument.annotations.isEmpty {
            status.text = "With no annotations, the animation holds on the screenshot after the optional zoom."
        } else {
            status.text = "The screenshot appears first, then each annotation in order."
        }
        status.frame = CGRect(x: 20, y: 60, width: 340, height: 60)
        view.addSubview(status)
        place(save, 360 - save.intrinsicContentSize.width, 18)
        place(cancel, save.frame.minX - 10 - cancel.intrinsicContentSize.width, 18)
        cancel.onPress = { [weak self] in self?.cancelOperation(nil) }
        save.onPress = { [weak self] in self?.chooseDestination() }
    }

    override func cancelOperation(_ sender: Any?) {
        if let job {
            job.cancel()
            cancel.isEnabled = false
            status.text = "Cancelling…"
        } else {
            sheetParent?.endSheet(self)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 { cancelOperation(nil); return true }
        if event.keyCode == 36, save.isEnabled { save.performPress(); return true }
        return super.performKeyEquivalent(with: event)
    }

    private func chooseDestination() {
        guard let editor, job == nil, attachedSheet == nil else { return }
        let type: AnimationExporter.Format = format.selectedIndex == 0 ? .mp4 : .gif
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type == .mp4 ? .mpeg4Movie : .gif]
        panel.nameFieldStringValue = editor.actions.fileName() + "." + type.rawValue
        panel.beginSheetModal(for: self) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.start(type, to: url)
        }
    }

    private func start(_ type: AnimationExporter.Format, to url: URL) {
        let pace: AnimationPlan.Speed = [.relaxed, .normal, .quick][speed.selectedIndex]
        let push = zoom.isOn
        for v in [format, speed, zoom, save] as [SLControl] { v.isEnabled = false }
        status.text = "Preparing animation…"
        job = Task { [weak self] in
            guard let self else { return }
            defer { job = nil }
            do {
                guard let source = await editor?.animationSource() else {
                    throw RecordingError("The backdrop picture is still loading. Try again in a moment.")
                }
                _ = try await AnimationExporter.export(source, to: url, format: type, zoom: push, speed: pace) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self, self.job?.isCancelled == false else { return }
                        self.status.text = "Exporting animation… \(Int(fraction * 100))%"
                    }
                }
                sheetParent?.endSheet(self)
                Toast.show("Animation saved", action: .init("Reveal") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                })
            } catch {
                sheetParent?.endSheet(self)
                if !Task.isCancelled { Toast.show(error.localizedDescription, kind: .error) }
            }
        }
    }
}
