import AppKit
import Imaging
import Layouts
import SnaplineUI
import UniformTypeIdentifiers

/// One side of a pair: the pixels, their pixels per point, and a name for the window's readout.
public struct CompareInput: @unchecked Sendable {
    public var image: CGImage
    public var scale: CGFloat
    public var name: String
    public init(image: CGImage, scale: CGFloat, name: String = "") {
        self.image = image
        self.scale = scale
        self.name = name
    }
}

/// Before and after: a pair shown side by side, stacked, under a slider, as a difference or as an
/// onion skin; then copied, saved, or opened in the editor as a document (so a backdrop and
/// annotations work on it). The preview on the left, the options down the right, like New Layout.
/// One window at a time; asking again shows the new pair in it.
@MainActor
public final class CompareWindowController: NSObject, NSWindowDelegate {
    public private(set) static var current: CompareWindowController?
    /// The options the last window ended with (all but the divider), for the next one this session.
    private static var lastOptions: CompareOptions?

    let window: NSWindow
    private let content = CompareContentView()
    let preview = ComparePreviewView()
    let sidebar: CompareSidebar
    private let titleLabel = SLLabel("Compare", style: .title)
    private var before: CompareInput
    private var after: CompareInput
    /// Light copies for the live slider and onion skin (a 6K pair would weigh on every drag).
    private var beforeProxy: CGImage
    private var afterProxy: CGImage
    private(set) var options: CompareOptions
    private let onEdit: (CGImage, CGFloat) -> Void
    /// The per-pixel differences for the pair and alignment shown; made once, then every
    /// threshold change only regroups them.
    private var prepared: PreparedDiff?
    private var preparing = false
    // One preview render at a time; a change while one runs asks for another after it.
    private var rendering = false
    private var dirty = false
    private var busy = false
    private(set) var lastDiff: DiffResult?

    /// Opens the window with this pair (or shows it in the one open) and brings it forward.
    /// `onEdit` gets the finished picture and its pixels per point.
    @discardableResult
    public static func show(before: CompareInput, after: CompareInput, mode: CompareMode? = nil,
                            onEdit: @escaping (CGImage, CGFloat) -> Void) -> CompareWindowController {
        if let c = current {
            c.setPair(before, after)
            if let mode { c.optionsChanged { $0.mode = mode } }
            c.window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return c
        }
        let c = CompareWindowController(before: before, after: after, mode: mode, onEdit: onEdit)
        current = c
        c.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        return c
    }

    private init(before: CompareInput, after: CompareInput, mode: CompareMode?, onEdit: @escaping (CGImage, CGFloat) -> Void) {
        self.before = before
        self.after = after
        self.onEdit = onEdit
        beforeProxy = Self.proxy(before)
        afterProxy = Self.proxy(after)
        var o = Self.lastOptions ?? CompareOptions(mode: .slider)
        if let mode { o.mode = mode }
        o.position = 0.5
        o.scale = max(before.scale, after.scale)
        options = o
        sidebar = CompareSidebar(options: o)
        window = CompareWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Compare"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 820, height: CompareSidebar.minHeight)
        window.delegate = self
        window.contentView = content
        if let w = window as? CompareWindow {
            w.onReturn = { [weak self] in self?.edit() }
            w.onArrow = { [weak self] step in self?.nudge(step) ?? false }
        }
        titleLabel.color = SLTheme.info
        [preview, sidebar, titleLabel].forEach(content.addSubview)
        content.onLayout = { [weak self] in self?.layoutViews() }
        sidebar.onChange = { [weak self] edit in self?.optionsChanged(edit) }
        sidebar.onSwap = { [weak self] in self?.swap() }
        sidebar.onCopy = { [weak self] in self?.copy() }
        sidebar.onSave = { [weak self] in self?.save() }
        sidebar.onSaveGIF = { [weak self] in self?.saveGIF() }
        sidebar.onEdit = { [weak self] in self?.edit() }
        preview.onPosition = { [weak self] p, final in self?.moveDivider(p, final: final) }
        window.center()
        layoutViews()
        refresh(prepare: true)
    }

    static func proxy(_ input: CompareInput) -> CGImage {
        LayoutFiles.proxy(LayoutImage(image: input.image, scale: input.scale), maxSide: 2800).image
    }

    // MARK: Pair and options

    func setPair(_ b: CompareInput, _ a: CompareInput) {
        before = b
        after = a
        beforeProxy = Self.proxy(b)
        afterProxy = Self.proxy(a)
        options.scale = max(b.scale, a.scale)
        options.position = 0.5
        refresh(prepare: true)
    }

    private func swap() {
        setPair(after, before)
    }

    private func optionsChanged(_ edit: (inout CompareOptions) -> Void) {
        let old = options
        edit(&options)
        var keep = options
        keep.position = 0.5
        Self.lastOptions = keep
        sidebar.configure(options)
        // A new alignment lines the pixels up differently: the differences are taken again.
        refresh(prepare: options.diff.alignment != old.diff.alignment)
    }

    private func moveDivider(_ p: Double, final: Bool) {
        options.position = min(max(p, 0), 1)
        preview.setPosition(options.position)
    }

    /// Arrow keys move the divider by a twentieth (Slider) or step the opacity (Onion Skin).
    private func nudge(_ step: Int) -> Bool {
        switch options.mode {
        case .slider:
            moveDivider(options.position + Double(step) * 0.05, final: true)
            return true
        case .onion:
            optionsChanged { $0.opacity = min(max((($0.opacity + Double(step) * 0.1) * 10).rounded() / 10, 0), 1) }
            return true
        default:
            return false
        }
    }

    // MARK: Preview

    private func refresh(prepare: Bool) {
        sidebar.configure(options)
        if prepare { prepared = nil; startPreparing() }
        updateReadout()
        if options.mode == .slider || options.mode == .onion {
            let g = DiffGeometry(before: size(before.image), after: size(after.image), alignment: options.diff.alignment)
            preview.showOverlay(before: beforeProxy, after: afterProxy, geometry: g, scale: options.scale, options: options)
            // The stats for the readout still need the diff.
            if prepared != nil { regroupForReadout() }
            return
        }
        dirty = true
        renderPreview()
    }

    private func size(_ image: CGImage) -> CGSize { CGSize(width: image.width, height: image.height) }

    private func startPreparing() {
        guard !preparing else { return }
        preparing = true
        let b = before.image, a = after.image, align = options.diff.alignment
        Task.detached(priority: .userInitiated) {
            let p = ImageDiff.prepare(b, a, alignment: align)
            await MainActor.run { [weak self] in
                guard let self else { return }
                preparing = false
                // The pair or alignment changed meanwhile: take them again.
                guard before.image === b, after.image === a, options.diff.alignment == align else { startPreparing(); return }
                prepared = p
                if options.mode == .difference { dirty = true; renderPreview() } else { regroupForReadout() }
            }
        }
    }

    /// The diff's numbers for the readout, without drawing (Slider, Onion Skin, and the stacked modes).
    private func regroupForReadout() {
        guard let p = prepared else { return }
        let o = options.diff
        Task.detached(priority: .userInitiated) {
            let d = ImageDiff.regions(p, options: o)
            await MainActor.run { [weak self] in
                guard let self, prepared === p, options.diff == o else { return }
                lastDiff = d
                updateReadout()
            }
        }
    }

    private func renderPreview() {
        guard dirty, !rendering else { return }
        if options.mode == .difference, prepared == nil { preview.isBusy = true; return }   // drawn once the diff is ready
        dirty = false
        rendering = true
        let fit = max(preview.bounds.width, preview.bounds.height) * window.backingScaleFactor
        let b = before.image, a = after.image, o = options, p = prepared
        let full = CompareRenderer.size(before: size(b), after: size(a), options: o)
        Task.detached(priority: .userInitiated) {
            let r = CompareRenderer.render(before: b, after: a, options: o, prepared: p, fit: max(fit, 400))
            let d = r?.diff ?? p.map { ImageDiff.regions($0, options: o.diff) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                rendering = false
                preview.isBusy = false
                // Only shown if it's still the mode on screen (Slider and Onion Skin draw live).
                if options.mode == o.mode, !o.mode.overlays || o.mode == .difference {
                    preview.showRendered(r?.image, points: CGSize(width: full.width / o.scale, height: full.height / o.scale),
                                         transparent: o.background == .transparent)
                }
                if let d, before.image === b, after.image === a { lastDiff = d; updateReadout() }
                renderPreview()
            }
        }
    }

    private func updateReadout() {
        let bs = size(before.image), as_ = size(after.image)
        let full = CompareRenderer.size(before: bs, after: as_, options: options)
        let k = options.scale.rounded() == options.scale ? "\(Int(options.scale))x" : String(format: "%.2fx", options.scale)
        let sizeLine = "\(Int(full.width)) × \(Int(full.height)) px · \(k)"
        let changes: String
        if bs != as_ {
            changes = "Sizes differ: \(Int(bs.width)) × \(Int(bs.height)) and \(Int(as_.width)) × \(Int(as_.height))"
        } else if let d = lastDiff, d.geometry.canvas == DiffGeometry(before: bs, after: as_, alignment: options.diff.alignment).canvas {
            changes = d.regions.isEmpty ? "No changes found"
                : "\(d.regions.count) change\(d.regions.count == 1 ? "" : "s") · \(Self.percent(d.changedPercent)) of pixels"
        } else {
            changes = "Comparing…"
        }
        sidebar.setReadout(sizeLine, changes)
        sidebar.setBusy(busy)
    }

    static func percent(_ p: Double) -> String {
        if p == 0 { return "0%" }
        if p < 0.01 { return "under 0.01%" }
        return p < 10 ? String(format: "%.2f%%", p) : String(format: "%.1f%%", p)
    }

    // MARK: Output

    /// The full-size picture as shown, off the main thread.
    private func finalPicture(_ done: @escaping @MainActor (CGImage?) -> Void) {
        guard !busy else { return }
        busy = true
        updateReadout()
        let b = before.image, a = after.image, o = options, p = prepared
        Task.detached(priority: .userInitiated) {
            let image = CompareRenderer.render(before: b, after: a, options: o, prepared: p)?.image
            await MainActor.run { [weak self] in
                self?.busy = false
                self?.updateReadout()
                done(image)
            }
        }
    }

    func copy() {
        finalPicture { image in
            guard let image else { Toast.show("Couldn't make the picture", kind: .error); return }
            Task {
                let ok = await Output.copy(image)
                Toast.show(ok ? "Copied" : "Couldn't copy the image", kind: ok ? nil : .error)
            }
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Before and After.png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { self?.writePNG(to: url) }
        }
    }

    private func writePNG(to url: URL) {
        let scale = options.scale
        finalPicture { image in
            guard let image else { Toast.show("Couldn't make the picture", kind: .error); return }
            Task.detached(priority: .userInitiated) {
                let ok = (try? ImageEncoder.write(image, as: .png, downscaleTo1x: false, scale: scale, to: url)) != nil
                await MainActor.run { Toast.show(ok ? "Saved" : "Couldn't save the image", kind: ok ? nil : .error) }
            }
        }
    }

    private func saveGIF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = "Before and After.gif"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { self?.writeGIF(to: url) }
        }
    }

    private func writeGIF(to url: URL) {
        guard !busy else { return }
        busy = true
        updateReadout()
        let b = before.image, a = after.image, o = options
        Task.detached(priority: .userInitiated) {
            let ok = CompareSweep.writeGIF(before: b, after: a, options: o, to: url) != nil
            await MainActor.run { [weak self] in
                self?.busy = false
                self?.updateReadout()
                Toast.show(ok ? "Saved GIF" : "Couldn't save the GIF", kind: ok ? nil : .error)
            }
        }
    }

    func edit() {
        let scale = options.scale
        finalPicture { [weak self] image in
            guard let self else { return }
            guard let image else { Toast.show("Couldn't make the picture", kind: .error); return }
            window.orderOut(nil)
            onEdit(image, scale)
            window.close()
        }
    }

    // MARK: Window

    private func layoutViews() {
        let b = content.bounds
        let side = CompareSidebar.width
        let main = CGRect(x: 0, y: 0, width: b.width - side, height: b.height)
        sidebar.frame = CGRect(x: main.maxX, y: 0, width: side, height: b.height)
        let t = titleLabel.intrinsicContentSize
        titleLabel.frame = CGRect(x: (main.midX - t.width / 2).rounded(), y: 14, width: t.width, height: t.height)
        preview.frame = CGRect(x: 0, y: 40, width: main.width, height: b.height - 40)
    }

    public func windowDidResize(_ notification: Notification) {
        layoutViews()
        guard !options.mode.overlays || options.mode == .difference else { return }
        dirty = true
        renderPreview()
    }

    public func windowWillClose(_ notification: Notification) {
        if Self.current === self { Self.current = nil }
    }

    #if SNAPLINE_SELFTEST
    public var windowForSelfTest: NSWindow { window }
    public func setOptionsForSelfTest(_ edit: (inout CompareOptions) -> Void) { optionsChanged(edit) }
    public func setPositionForSelfTest(_ p: Double) { moveDivider(p, final: true) }
    /// Waits for the diff and the preview to be drawn.
    public func settleForSelfTest() async {
        for _ in 0..<200 where preparing || rendering || dirty || lastDiff == nil { try? await Task.sleep(for: .milliseconds(30)) }
    }
    /// The full-size picture with the options shown, as Edit would hand it over.
    public func pictureForSelfTest() -> CGImage? {
        CompareRenderer.render(before: before.image, after: after.image, options: options, prepared: prepared)?.image
    }
    #endif
}

/// Return opens the picture in the editor; Esc closes; ← → move the divider (or the opacity).
private final class CompareWindow: NSWindow {
    var onReturn: (() -> Void)?
    var onArrow: ((Int) -> Bool)?
    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
        if [36, 76].contains(event.keyCode), plain { onReturn?(); return }
        if plain, event.keyCode == 123 || event.keyCode == 124, onArrow?(event.keyCode == 123 ? -1 : 1) == true { return }
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) { performClose(nil) }
}

/// The window's plain background.
@MainActor
final class CompareContentView: NSView {
    var onLayout: (() -> Void)?
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        onLayout?()
    }
    override func draw(_ dirtyRect: NSRect) {
        SLTheme.windowBackground.setFill()
        bounds.fill()
    }
}
