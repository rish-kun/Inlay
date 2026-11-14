import AppKit
import Annotations
import Imaging
import os

/// What the editor's Copy/Save/Save As/Pin buttons do; supplied by the app shell.
public struct EditorActions {
    public var copy: @MainActor (CGImage) -> Void
    public var save: @MainActor (CGImage) -> Void
    public var saveAs: @MainActor (CGImage) -> Void
    public var pin: @MainActor (CGImage) -> Void

    public init(copy: @escaping @MainActor (CGImage) -> Void, save: @escaping @MainActor (CGImage) -> Void,
                saveAs: @escaping @MainActor (CGImage) -> Void, pin: @escaping @MainActor (CGImage) -> Void) {
        self.copy = copy
        self.save = save
        self.saveAs = saveAs
        self.pin = pin
    }
}

/// Shottr-style editor: toolbar on top, canvas, contextual options bar at the bottom.
@MainActor
public final class EditorWindowController: NSWindowController, NSWindowDelegate {
    public private(set) var editorDocument: EditorDocument
    public var currentTool: Tool = .arrow { didSet { toolChanged() } }
    public var currentStyle: AnnotationStyle = .default
    public var onClose: (() -> Void)?

    let baseImage: CGImage
    let scale: CGFloat
    let escCopies: Bool
    let actions: EditorActions
    let canvas: CanvasView
    let scrollView = NSScrollView()
    let optionsBar = OptionsBar()
    let topBar = EditorToolbar()
    private var hoverColor: RGBA8?
    private let openedAt = ContinuousClock.now
    private static let perfLog = Logger(subsystem: "dev.snapline.Snapline", category: "perf")
    private static var openCount = 0

    public init(image: CGImage, scale: CGFloat, escCopies: Bool, actions: EditorActions) {
        baseImage = image
        self.scale = scale
        self.escCopies = escCopies
        self.actions = actions
        editorDocument = EditorDocument(imageSize: CGSize(width: image.width, height: image.height), scale: scale)
        canvas = CanvasView(image: image, scale: scale)

        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 260)
        super.init(window: window)
        window.delegate = self
        buildLayout(in: window)
        wire()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Layout

    private func buildLayout(in window: NSWindow) {
        let toolbar = NSToolbar(identifier: "SnaplineEditor")
        toolbar.delegate = topBar
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar

        let clip = CenteringClipView()
        scrollView.contentView = clip
        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.1
        scrollView.maxMagnification = 16
        scrollView.backgroundColor = .underPageBackgroundColor
        scrollView.drawsBackground = true

        let content = NSView()
        for v in [scrollView, optionsBar] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: content.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: optionsBar.topAnchor),
            optionsBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            optionsBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            optionsBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
    }

    private func wire() {
        topBar.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .copy: copyImage(nil)
            case .save: saveImage(nil)
            case .pin: pinImage(nil)
            }
        }
        topBar.onTool = { [weak self] tool in self?.currentTool = tool }
        optionsBar.onStyleChange = { [weak self] style in self?.currentStyle = style }
        canvas.onHover = { [weak self] p in self?.hover(p) }
        canvas.onKey = { [weak self] e in self?.handleKey(e) ?? false }
        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: scrollView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.magnificationChanged() }
        }
    }

    /// Opens the window sized to the image (at most 80% of the screen under the cursor).
    public func show() {
        guard let window else { return }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let chrome = window.frameRect(forContentRect: CGRect(x: 0, y: 0, width: 100, height: 100)).height - 100 + OptionsBar.height
        let maxW = visible.width * 0.8, maxH = visible.height * 0.8 - chrome
        let img = canvas.bounds.size
        let fit = min(1, maxW / img.width, maxH / img.height)
        let content = CGSize(width: max(520, img.width * fit), height: max(200, img.height * fit) + OptionsBar.height)
        window.setContentSize(content)
        window.setFrameOrigin(CGPoint(x: visible.midX - window.frame.width / 2, y: visible.midY - window.frame.height / 2))
        scrollView.magnification = fit
        magnificationChanged()

        Self.openCount += 1
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        window.makeFirstResponder(canvas)
        NSApp.activate()
        let opened = openedAt
        DispatchQueue.main.async {
            let d = ContinuousClock.now - opened
            let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
            Self.perfLog.notice("editor-open-ms=\(ms, format: .fixed(precision: 1), privacy: .public)")
        }
    }

    public func windowWillClose(_ notification: Notification) {
        Self.openCount -= 1
        if Self.openCount <= 0 {
            Self.openCount = 0
            NSApp.setActivationPolicy(.accessory)
        }
        onClose?()
        // Closing an editor frees tens of MB; hand the now-empty malloc pages back to
        // the system so the idle footprint actually returns to idle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    // MARK: - Document

    public func apply(_ op: EditOp) {
        editorDocument.apply(op)
        canvas.sync(with: editorDocument)
        updateInfo()
    }

    /// The final image: crop plus annotations, at native pixels.
    public func exportImage() -> CGImage? {
        Exporter.render(base: baseImage, document: editorDocument, scale: scale)
    }

    private func toolChanged() {
        topBar.select(currentTool)
        optionsBar.configure(tool: currentTool, style: currentStyle)
    }

    private func hover(_ p: CGPoint) {
        hoverColor = PixelReader.color(baseImage, at: p)
        updateInfo()
    }

    private func updateInfo() {
        let c = hoverColor.map { RGBAColor(r: Double($0.r) / 255, g: Double($0.g) / 255, b: Double($0.b) / 255, a: 1) }
        topBar.setInfo(color: c, hex: hoverColor.map { ColorFormat.hex.string($0) },
                       size: editorDocument.cropRect.size, zoom: scrollView.magnification)
    }

    private func magnificationChanged() {
        canvas.setMagnification(scrollView.magnification, backingScale: window?.backingScaleFactor ?? 2)
        updateInfo()
    }

    // MARK: - Keyboard

    /// Tab copies the hex colour under the cursor.
    func handleKey(_ event: NSEvent) -> Bool {
        if event.keyCode == 48, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty, let c = hoverColor {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ColorFormat.hex.string(c), forType: .string)
            return true
        }
        return false
    }

    // MARK: - Menu actions

    @objc func copyImage(_ sender: Any?) { if let img = exportImage() { actions.copy(img) } }
    @objc func saveImage(_ sender: Any?) { if let img = exportImage() { actions.save(img) } }
    @objc func saveImageAs(_ sender: Any?) { if let img = exportImage() { actions.saveAs(img) } }
    @objc func pinImage(_ sender: Any?) { if let img = exportImage() { actions.pin(img) } }

    /// ⌘C copies the image (text views handle their own ⌘C first).
    @objc func copy(_ sender: Any?) { copyImage(sender) }

    @objc func editorUndo(_ sender: Any?) {
        editorDocument.undo()
        canvas.sync(with: editorDocument)
        updateInfo()
    }

    @objc func editorRedo(_ sender: Any?) {
        editorDocument.redo()
        canvas.sync(with: editorDocument)
        updateInfo()
    }

    @objc func resetCrop(_ sender: Any?) {
        let full = CGRect(origin: .zero, size: editorDocument.imageSize)
        if editorDocument.cropRect != full { apply(.crop(old: editorDocument.cropRect, new: full)) }
    }

    @objc func zoomIn(_ sender: Any?) { setZoom(scrollView.magnification * 1.25) }
    @objc func zoomOut(_ sender: Any?) { setZoom(scrollView.magnification / 1.25) }
    @objc func zoomToActualSize(_ sender: Any?) { setZoom(1) }

    @objc func zoomToFit(_ sender: Any?) {
        let visible = scrollView.contentSize, img = canvas.bounds.size
        setZoom(min(visible.width / img.width, visible.height / img.height))
    }

    /// Fits the given image-pixel rect (selection or pending crop); no-op without one.
    func zoom(toImageRect r: CGRect?) {
        guard let r, r.width > 0, r.height > 0 else { return }
        let viewRect = canvas.viewRect(fromImage: r)
        scrollView.magnify(toFit: viewRect)
        magnificationChanged()
    }

    @objc func zoomToSelection(_ sender: Any?) { zoom(toImageRect: selectionRect()) }

    /// Overridden by the tool layer (Task 11): the selected annotation or pending crop.
    func selectionRect() -> CGRect? { nil }

    private func setZoom(_ m: CGFloat) {
        let clamped = min(max(m, scrollView.minMagnification), scrollView.maxMagnification)
        scrollView.setMagnification(clamped, centeredAt: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
        magnificationChanged()
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(editorUndo(_:)): editorDocument.canUndo
        case #selector(editorRedo(_:)): editorDocument.canRedo
        case #selector(pinImage(_:)): false   // phase 2
        default: true
        }
    }
}

/// Keeps a editorDocument smaller than the viewport centred.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView else { return r }
        if r.width > doc.frame.width { r.origin.x = (doc.frame.width - r.width) / 2 }
        if r.height > doc.frame.height { r.origin.y = (doc.frame.height - r.height) / 2 }
        return r
    }
}
