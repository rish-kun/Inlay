import AppKit
import Annotations
import Editor
import SnaplineUI

/// What the Guide window asks of the app.
public struct GuideWindowActions {
    /// Opens a step in the editor (it writes the result back when the editor closes).
    public var edit: @MainActor (_ guide: String, _ step: UUID) -> Void
    /// The backdrop an image export can sit on (the user's last).
    public var backdrop: @MainActor () -> Backdrop
    public init(edit: @escaping @MainActor (String, UUID) -> Void, backdrop: @escaping @MainActor () -> Backdrop = { Backdrop.default }) {
        self.edit = edit
        self.backdrop = backdrop
    }
}

/// The Guide window: the guide's title, its steps in order (thumbnail, caption to edit, annotate,
/// remove, drag to reorder) and Export. It follows `GuideCenter`, so a step a capture adds, or one
/// an agent adds, appears while it's open. One window; it shows one guide at a time, the others a
/// menu away.
@MainActor
public final class GuideWindowController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    public private(set) static var current: GuideWindowController?

    let window: NSWindow
    let center: GuideCenter
    private let actions: GuideWindowActions
    private(set) var guideID: String?
    private let content = GuideContentView()
    let titleField = NSTextField()
    private let status = SLLabel("", style: .info)
    private let recordDot = GuideRecordingDot()
    let recordButton = SLButton(title: "Resume")
    let exportButton = SLButton(title: "Export…", style: .primary)
    private let more = SLIconButton(icon: .more, toolTip: "More")
    private let scroll = NSScrollView()
    let list = GuideStepList()
    private let emptyTitle = SLLabel("No steps yet", style: .body)
    private let emptyBody = SLLabel("While the guide is on, each capture you take becomes the next step.", style: .info)
    private let popover = SLPopover()
    private var observer: NSObjectProtocol?
    static let width: CGFloat = 720

    @discardableResult
    public static func show(center: GuideCenter, guide: String? = nil, actions: GuideWindowActions, offerExport: Bool = false) -> GuideWindowController {
        let c = current ?? GuideWindowController(center: center, actions: actions)
        current = c
        c.showGuide(guide ?? center.resolve(nil)?.id)
        c.window.makeKeyAndOrderFront(nil)
        // Nothing focused: the title shouldn't open selected, as if it asked to be retyped.
        c.window.makeFirstResponder(nil)
        NSApp.activate()
        if offerExport { DispatchQueue.main.async { c.showExport() } }
        return c
    }

    private init(center: GuideCenter, actions: GuideWindowActions) {
        self.center = center
        self.actions = actions
        window = GuideWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Guide"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 420)
        window.delegate = self
        window.contentView = content
        (window as? GuideWindow)?.onExport = { [weak self] in self?.showExport() }

        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.font = .systemFont(ofSize: 20, weight: .semibold)
        titleField.textColor = SLTheme.label
        titleField.placeholderString = "Untitled guide"
        titleField.lineBreakMode = .byTruncatingTail
        titleField.cell?.usesSingleLineMode = true
        titleField.delegate = self
        titleField.setAccessibilityLabel("Guide title")

        recordButton.onPress = { [weak self] in self?.toggleRecording() }
        exportButton.onPress = { [weak self] in self?.showExport() }
        more.onPress = { [weak self] in self?.showMore() }
        emptyTitle.alignment = .center
        emptyBody.alignment = .center
        emptyBody.maxWidth = 320

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        scroll.contentView.postsBoundsChangedNotifications = true
        list.onMove = { [weak self] step, to in
            guard let self, let id = guideID else { return }
            center.move(id, step: step, to: to)
        }
        list.onCaption = { [weak self] step, text in
            guard let self, let id = guideID else { return }
            center.setCaption(id, step: step, text)
        }
        list.onEdit = { [weak self] step in
            guard let self, let id = guideID else { return }
            actions.edit(id, step)
        }
        list.onRemove = { [weak self] step in
            guard let self, let id = guideID else { return }
            center.removeStep(id, step: step)
        }
        list.thumbnail = { [weak self] step in
            guard let self, let id = guideID else { return nil }
            return await center.thumbnail(id, step: step)
        }
        [scroll, emptyTitle, emptyBody, titleField, recordDot, status, recordButton, exportButton, more].forEach(content.addSubview)
        content.onLayout = { [weak self] in self?.layoutViews() }
        observer = NotificationCenter.default.addObserver(forName: GuideCenter.didChange, object: center, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        window.center()
    }

    // MARK: Showing

    func showGuide(_ id: String?) {
        guideID = id
        reload()
    }

    private var guide: Guide? { guideID.flatMap { center.guide($0) } }

    func reload() {
        // The guide shown was deleted: the next one, or none.
        if guideID != nil, guide == nil { guideID = center.resolve(nil)?.id }
        let g = guide
        if titleField.currentEditor() == nil { titleField.stringValue = g?.title ?? "" }
        titleField.isEditable = g != nil
        let on = g != nil && g?.id == center.activeID
        let count = g?.steps.count ?? 0
        let steps = count == 1 ? "1 step" : "\(count) steps"
        status.text = g == nil ? "No guide" : on ? "\(steps) · Adding captures" : steps
        recordDot.isHidden = !on
        recordButton.title = on ? "Pause" : "Resume"
        recordButton.isHidden = g == nil
        recordButton.toolTip = on ? "Stop adding captures to this guide" : "Add the next captures to this guide"
        exportButton.isEnabled = count > 0
        window.title = g?.title ?? "Guide"
        list.show(g?.steps ?? [], guide: g?.id)
        emptyTitle.isHidden = count > 0
        emptyBody.isHidden = count > 0
        emptyBody.text = on || g == nil ? "While the guide is on, each capture you take becomes the next step."
            : "Resume the guide to add the next captures as steps."
        layoutViews()
    }

    private func layoutViews() {
        let b = content.bounds
        let pad: CGFloat = 24
        // The header: the title under the traffic lights, its status beneath; actions on the right.
        let exportW = max(exportButton.intrinsicContentSize.width, 84), recordW = max(recordButton.intrinsicContentSize.width, 76)
        let h = SLTheme.controlHeight
        more.frame = CGRect(x: b.width - pad - h, y: 48, width: h, height: h)
        exportButton.frame = CGRect(x: more.frame.minX - 8 - exportW, y: 48, width: exportW, height: h)
        recordButton.frame = CGRect(x: exportButton.frame.minX - 8 - recordW, y: 48, width: recordW, height: h)
        let titleRight = (recordButton.isHidden ? exportButton.frame.minX : recordButton.frame.minX) - 16
        titleField.frame = CGRect(x: pad - 2, y: 40, width: max(titleRight - pad, 80), height: 28)
        let dotW: CGFloat = recordDot.isHidden ? 0 : 14
        recordDot.frame = CGRect(x: pad, y: 74, width: 8, height: 8)
        status.frame = CGRect(x: pad + dotW, y: 70, width: max(titleRight - pad - dotW, 40), height: 16)
        let top: CGFloat = 100
        scroll.frame = CGRect(x: 0, y: top, width: b.width, height: b.height - top)
        list.frame.size.width = scroll.contentSize.width
        list.relayout()
        let mid = top + (b.height - top) / 2 - 24
        let tw = emptyTitle.intrinsicContentSize, bw = emptyBody.intrinsicContentSize
        emptyTitle.frame = CGRect(x: (b.width - tw.width) / 2, y: mid, width: tw.width, height: tw.height)
        emptyBody.frame = CGRect(x: (b.width - bw.width) / 2, y: mid + 26, width: bw.width, height: bw.height)
        content.headerBottom = top - 1
        content.needsDisplay = true
    }

    // MARK: Actions

    private func toggleRecording() {
        guard let id = guideID else { return }
        if center.activeID == id { center.end() } else { center.resume(id) }
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let id = guideID, (obj.object as? NSTextField) === titleField else { return }
        center.rename(id, to: titleField.stringValue)
        titleField.stringValue = guide?.title ?? ""
    }

    private func showMore() {
        if popover.isShown { popover.close(); return }
        var rows: [SLMenuPanel.Row] = []
        let others = center.all.filter { $0.id != guideID }.prefix(8)
        for g in others {
            rows.append(.item(title: g.title, shortcut: g.steps.count == 1 ? "1 step" : "\(g.steps.count) steps", checked: nil) { [weak self] in
                self?.showGuide(g.id)
            })
        }
        if !others.isEmpty { rows.append(.separator) }
        rows.append(.item(title: "New Guide", shortcut: nil, checked: nil) { [weak self] in
            guard let self else { return }
            showGuide(center.start().id)
            window.makeFirstResponder(titleField)
        })
        if guideID != nil {
            rows.append(.item(title: "Delete Guide…", shortcut: nil, checked: nil) { [weak self] in
                DispatchQueue.main.async { self?.confirmDelete() }
            })
        }
        let menu = SLMenuPanel(rows: rows)
        menu.onActivate = { [weak self] in self?.popover.close() }
        popover.show(content: menu, relativeTo: more, edge: .below)
    }

    private func confirmDelete() {
        guard let g = guide else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \u{201C}\(g.title)\u{201D}?"
        alert.informativeText = g.steps.isEmpty ? "The guide is removed." : "Its \(g.steps.count == 1 ? "step" : "\(g.steps.count) steps") and their pictures are removed. Exported files are kept."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] r in
            MainActor.assumeIsolated {
                guard r == .alertFirstButtonReturn, let self else { return }
                self.center.delete(g.id)
                Toast.show("Guide deleted", kind: .info)
            }
        }
    }

    // MARK: Export

    private var lastFormat: GuideFiles.Format = .image
    private var lastBackdrop = false
    private var lastLayout: GuideExporter.PDFLayout = .pages

    func showExport() {
        guard let g = guide, !g.steps.isEmpty else { return }
        if popover.isShown { popover.close(); return }
        let panel = GuideExportPanel(format: lastFormat, backdrop: lastBackdrop, layout: lastLayout)
        panel.onExport = { [weak self] format, backdrop, layout in
            guard let self else { return }
            lastFormat = format
            lastBackdrop = backdrop
            lastLayout = layout
            popover.close()
            save(g, format: format, backdrop: backdrop ? actions.backdrop() : nil, layout: layout)
        }
        popover.show(content: panel, relativeTo: exportButton, edge: .below)
    }

    private func save(_ g: Guide, format: GuideFiles.Format, backdrop: Backdrop?, layout: GuideExporter.PDFLayout) {
        let panel = NSSavePanel()
        let base = g.title.replacingOccurrences(of: "/", with: "-")
        switch format {
        case .image: panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = base + ".png"
        case .pdf: panel.allowedContentTypes = [.pdf]; panel.nameFieldStringValue = base + ".pdf"
        case .markdown:
            panel.nameFieldStringValue = base
            panel.message = "Inlay makes a folder with guide.md and the step pictures."
        }
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] r in
            MainActor.assumeIsolated {
                guard r == .OK, let url = panel.url, let self else { return }
                self.exportButton.isEnabled = false
                Task { @MainActor in
                    defer { self.exportButton.isEnabled = true }
                    do throws(GuideFiles.Failure) {
                        // The save panel already asked about replacing a file.
                        let written = try await GuideFiles.export(self.center, guide: g, format: format, to: url, replace: true,
                                                                  pdfLayout: layout, backdrop: backdrop)
                        Toast.show("Guide exported", kind: .success, action: Toast.Action("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([format == .markdown ? written.files.first ?? url : url])
                        })
                    } catch {
                        Toast.show(error == .exists(url) ? "A file is in the way" : "Couldn't export the guide", kind: .error)
                    }
                }
            }
        }
    }

    // MARK: Window

    public func windowWillClose(_ notification: Notification) {
        popover.close()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if Self.current === self { Self.current = nil }
    }

    #if SNAPLINE_SELFTEST
    public var windowForSelfTest: NSWindow { window }
    public func showExportForSelfTest() { showExport() }
    public var popoverWindowForSelfTest: NSWindow? { window.childWindows?.first }
    #endif
}

/// ⌘E exports; Esc closes.
private final class GuideWindow: NSWindow {
    var onExport: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "e" {
            onExport?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func cancelOperation(_ sender: Any?) { performClose(nil) }
}

/// The window's background and the hairline under the header.
@MainActor
final class GuideContentView: NSView {
    var onLayout: (() -> Void)?
    var headerBottom: CGFloat = 0
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        onLayout?()
    }
    override func draw(_ dirtyRect: NSRect) {
        SLTheme.windowBackground.setFill()
        bounds.fill()
        SLTheme.separator.setFill()
        let px = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: 0, y: headerBottom, width: bounds.width, height: px).fill()
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

/// A small red dot beside the status while captures are being added, as a recording light.
@MainActor
final class GuideRecordingDot: NSView {
    override func draw(_ dirtyRect: NSRect) {
        SLTheme.statusError.setFill()
        NSBezierPath(ovalIn: bounds).fill()
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

/// The export options: the format, then what only that format needs, then Export….
@MainActor
final class GuideExportPanel: NSView {
    var onExport: ((GuideFiles.Format, Bool, GuideExporter.PDFLayout) -> Void)?
    private let formats = SLDropdown(options: GuideFiles.Format.allCases.map(\.title))
    private let backdrop = SLCheckbox(title: "Backdrop behind the guide")
    private let layout = SLDropdown(options: ["One step per page", "Steps flowing"])
    private let note = SLLabel("", style: .info)
    private let export = SLButton(title: "Export…", style: .primary)
    private let formatLabel = SLLabel("Format", style: .small)
    private let width: CGFloat = 280

    init(format: GuideFiles.Format, backdrop on: Bool, layout l: GuideExporter.PDFLayout) {
        super.init(frame: NSRect(x: 0, y: 0, width: 280, height: 132))
        formats.select(GuideFiles.Format.allCases.firstIndex(of: format) ?? 0, fromUser: false)
        backdrop.isOn = on
        layout.select(l == .flow ? 1 : 0, fromUser: false)
        formatLabel.color = SLTheme.info
        note.maxWidth = width - 32
        formats.onChange = { [weak self] _ in self?.update() }
        export.onPress = { [weak self] in
            guard let self else { return }
            onExport?(GuideFiles.Format.allCases[formats.selectedIndex], backdrop.isOn, layout.selectedIndex == 1 ? .flow : .pages)
        }
        [formatLabel, formats, backdrop, layout, note, export].forEach(addSubview)
        update()
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { NSSize(width: width, height: 132) }

    private func update() {
        let f = GuideFiles.Format.allCases[formats.selectedIndex]
        backdrop.isHidden = f != .image
        layout.isHidden = f != .pdf
        note.isHidden = f != .markdown
        note.text = "A folder with guide.md and the step pictures."
        let p: CGFloat = 16, h = SLTheme.controlHeight
        formatLabel.frame = CGRect(x: p, y: p + 4, width: 70, height: 16)
        formats.frame = CGRect(x: p + 72, y: p, width: width - 2 * p - 72, height: h)
        let row = CGRect(x: p, y: p + h + 12, width: width - 2 * p, height: h)
        backdrop.frame = row
        layout.frame = CGRect(x: p + 72, y: row.minY, width: width - 2 * p - 72, height: h)
        note.frame = CGRect(x: p, y: row.minY + 4, width: width - 2 * p, height: 16)
        let ew = max(export.intrinsicContentSize.width, 96)
        export.frame = CGRect(x: width - p - ew, y: 132 - p - h, width: ew, height: h)
    }
}
