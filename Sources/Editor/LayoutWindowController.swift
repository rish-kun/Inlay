import AppKit
import Annotations
import Layouts
import SnaplineUI
import UniformTypeIdentifiers

/// What the layout window can draw on besides the images it's given.
public struct LayoutSources {
    /// Recent captures, newest first (Capture History), for the Add popover.
    public var recents: @MainActor () async -> [LayoutImage]
    /// The background a new layout starts with (the last backdrop's fill, say); nil: transparent.
    public var defaultFill: Backdrop.Fill?
    public init(recents: @escaping @MainActor () async -> [LayoutImage] = { [] }, defaultFill: Backdrop.Fill? = nil) {
        self.recents = recents
        self.defaultFill = defaultFill
    }
}

/// New Layout: several images composed into one, then opened in the editor like a capture. A
/// live preview on the left, the images in order below it (drag to reorder, drop more in), the
/// options on the right. One window at a time; asking again adds the new images to it.
@MainActor
public final class LayoutWindowController: NSObject, NSWindowDelegate {
    public private(set) static var current: LayoutWindowController?
    /// The options the last layout window ended with, for the next one this session.
    private static var lastOptions: LayoutOptions?

    struct Item {
        let id = UUID()
        let image: LayoutImage
        /// A light copy for the live preview.
        let proxy: LayoutImage
        let thumbnail: CGImage
    }

    let window: NSWindow
    private let content = LayoutContentView()
    let preview = LayoutPreviewView()
    let tray = LayoutTray()
    private let trayScroll = NSScrollView()
    let sidebar: LayoutSidebar
    private let titleLabel = SLLabel("New Layout", style: .title)
    private let sources: LayoutSources
    private let onCreate: (CGImage, CGFloat) -> Void
    private(set) var items: [Item] = []
    private var options: LayoutOptions
    private let addPopover = SLPopover()
    // One preview render at a time; a change while one runs asks for another after it.
    private var rendering = false
    private var dirty = false
    private var creating = false

    /// Opens the window with `images` (or adds them to the one open) and brings it forward.
    /// `onCreate` gets the finished picture and its pixels per point.
    @discardableResult
    public static func show(images: [LayoutImage], sources: LayoutSources = LayoutSources(),
                            onCreate: @escaping (CGImage, CGFloat) -> Void) -> LayoutWindowController {
        let c = current ?? LayoutWindowController(sources: sources, onCreate: onCreate)
        current = c
        c.add(images)
        c.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        return c
    }

    private init(sources: LayoutSources, onCreate: @escaping (CGImage, CGFloat) -> Void) {
        self.sources = sources
        self.onCreate = onCreate
        var o = Self.lastOptions ?? LayoutOptions()
        if Self.lastOptions == nil, let fill = sources.defaultFill, !fill.isPicture { o.background = .fill(fill) }
        options = o
        sidebar = LayoutSidebar(options: o)
        window = LayoutWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "New Layout"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 820, height: LayoutSidebar.minHeight)
        window.delegate = self
        window.contentView = content
        (window as? LayoutWindow)?.onReturn = { [weak self] in self?.create() }

        titleLabel.color = SLTheme.info
        trayScroll.drawsBackground = false
        trayScroll.hasHorizontalScroller = true
        trayScroll.autohidesScrollers = true
        trayScroll.horizontalScrollElasticity = .allowed
        trayScroll.verticalScrollElasticity = .none
        trayScroll.documentView = tray
        [preview, trayScroll, sidebar, titleLabel].forEach(content.addSubview)
        content.onLayout = { [weak self] in self?.layoutViews() }
        content.onDrop = { [weak self] images in self?.add(images) }
        content.onDragHighlight = { [weak self] on in self?.preview.dropHighlight = on }

        sidebar.onChange = { [weak self] o, _ in self?.optionsChanged(o) }
        sidebar.onCreate = { [weak self] in self?.create() }
        sidebar.onCancel = { [weak self] in self?.window.performClose(nil) }
        tray.onReorder = { [weak self] order in self?.reorder(order) }
        tray.onRemove = { [weak self] id in self?.remove(id) }
        tray.onAdd = { [weak self] anchor in self?.showAdd(from: anchor) }
        preview.onAdd = { [weak self] anchor in self?.showAdd(from: anchor) }
        window.center()
        layoutViews()
        refresh()
    }

    // MARK: Images

    func add(_ images: [LayoutImage]) {
        let room = LayoutEngine.maxImages - items.count
        guard room > 0, !images.isEmpty else { return }
        items += images.prefix(room).map { img in
            Item(image: img, proxy: LayoutFiles.proxy(img, maxSide: 1400), thumbnail: Self.thumbnail(img.image))
        }
        itemsChanged()
    }

    private func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        itemsChanged()
    }

    private func reorder(_ order: [UUID]) {
        items = order.compactMap { id in items.first { $0.id == id } }
        refresh()
    }

    private func itemsChanged() {
        tray.setItems(items.map { LayoutTray.Item(id: $0.id, thumbnail: $0.thumbnail, aspect: CGFloat($0.image.image.width) / CGFloat(max($0.image.image.height, 1))) })
        layoutViews()
        refresh()
    }

    /// About 128 px tall, for the tray.
    static func thumbnail(_ image: CGImage) -> CGImage {
        let k = min(1, 128 / CGFloat(max(image.height, 1)), 264 / CGFloat(max(image.width, 1)))
        let w = max(Int(CGFloat(image.width) * k), 1), h = max(Int(CGFloat(image.height) * k), 1)
        guard k < 1, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    // MARK: Options and preview

    private func optionsChanged(_ o: LayoutOptions) {
        options = o
        Self.lastOptions = o
        refresh()
    }

    /// The full picture's size, and a new preview drawn (soon, off the main thread).
    private func refresh() {
        let originals = items.map(\.image)
        if originals.isEmpty {
            sidebar.setReadout("")
        } else {
            let plan = LayoutEngine.plan(sizes: originals.map { CGSize(width: $0.image.width, height: $0.image.height) },
                                         scales: originals.map(\.scale), options: options)
            let k = plan.scale.rounded() == plan.scale ? "\(Int(plan.scale))x" : String(format: "%.2fx", plan.scale)
            sidebar.setReadout("\(Int(plan.canvas.width)) × \(Int(plan.canvas.height)) px · \(k) · \(items.count) image\(items.count == 1 ? "" : "s")")
        }
        sidebar.setCreate(enabled: !items.isEmpty, busy: creating)
        preview.isEmpty = items.isEmpty
        dirty = true
        renderPreview()
    }

    private func renderPreview() {
        guard dirty, !rendering else { return }
        dirty = false
        guard !items.isEmpty else { preview.show(nil, transparent: false); return }
        rendering = true
        let proxies = items.map(\.proxy), o = options
        let fit = max(preview.bounds.width, preview.bounds.height) * (window.backingScaleFactor)
        Task.detached(priority: .userInitiated) {
            let r = LayoutRenderer.render(proxies, options: o, fit: max(fit, 400))
            await MainActor.run { [weak self] in
                guard let self else { return }
                rendering = false
                if case .transparent = o.background { preview.show(r?.image, transparent: true) } else { preview.show(r?.image, transparent: false) }
                renderPreview()
            }
        }
    }

    // MARK: Create

    func create() {
        guard !items.isEmpty, !creating else { return }
        creating = true
        sidebar.setCreate(enabled: true, busy: true)
        let originals = items.map(\.image), o = options
        Task.detached(priority: .userInitiated) {
            let r = LayoutRenderer.render(originals, options: o)
            await MainActor.run { [weak self] in
                guard let self else { return }
                creating = false
                guard let r else {
                    sidebar.setCreate(enabled: true)
                    Toast.show("Couldn't make the layout", kind: .error)
                    return
                }
                window.orderOut(nil)
                onCreate(r.image, r.plan.scale)
                window.close()
            }
        }
    }

    // MARK: Adding

    private func showAdd(from anchor: NSView) {
        if addPopover.isShown { addPopover.close(); return }
        // The recents are read first (a few small files): the popover takes its size once, when it opens.
        Task { [weak self, weak anchor, sources] in
            let recents = await sources.recents()
            guard let self, let anchor, anchor.window != nil, !addPopover.isShown else { return }
            let panel = LayoutAddPanel()
            panel.setRecents(recents)
            panel.onPick = { [weak self] img in self?.add([img]) }
            panel.onChooseFiles = { [weak self] in
                self?.addPopover.close()
                self?.chooseFiles()
            }
            addPopover.show(content: panel, relativeTo: anchor, edge: .above)
        }
    }

    private func chooseFiles() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.png, .jpeg, .heic, .gif, .tiff, .image]
        open.allowsMultipleSelection = true
        open.message = "Choose images to add to the layout."
        open.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { self?.add(open.urls.compactMap(LayoutFiles.load)) }
        }
    }

    // MARK: Window

    private func layoutViews() {
        let b = content.bounds
        let side = LayoutSidebar.width
        let trayHeight: CGFloat = 96
        let main = CGRect(x: 0, y: 0, width: b.width - side, height: b.height)
        sidebar.frame = CGRect(x: main.maxX, y: 0, width: side, height: b.height)
        let titleSize = titleLabel.intrinsicContentSize
        titleLabel.frame = CGRect(x: (main.midX - titleSize.width / 2).rounded(), y: 14, width: titleSize.width, height: titleSize.height)
        preview.frame = CGRect(x: 0, y: 40, width: main.width, height: b.height - 40 - trayHeight)
        trayScroll.frame = CGRect(x: 0, y: b.height - trayHeight, width: main.width, height: trayHeight)
        tray.frame = CGRect(x: 0, y: 0, width: max(tray.contentWidth, trayScroll.contentSize.width), height: trayHeight)
        content.trayTop = trayScroll.frame.minY
        content.mainWidth = main.width
        content.needsDisplay = true
    }

    public func windowDidResize(_ notification: Notification) {
        layoutViews()
        dirty = true
        renderPreview()
    }

    public func windowWillClose(_ notification: Notification) {
        addPopover.close()
        if Self.current === self { Self.current = nil }
    }

    #if SNAPLINE_SELFTEST
    /// Self-test: the options, as if picked.
    public func setOptionsForSelfTest(_ o: LayoutOptions) {
        sidebar.configure(o)
        optionsChanged(o)
    }
    /// Self-test: waits for the preview to be drawn.
    public func settleForSelfTest() async {
        for _ in 0..<100 where rendering || dirty { try? await Task.sleep(for: .milliseconds(30)) }
    }
    public var windowForSelfTest: NSWindow { window }
    public var itemCountForSelfTest: Int { items.count }
    /// Self-test: the Add popover open over the tray's Add tile, with these recents.
    public func showAddForSelfTest() { showAdd(from: tray.subviews.first { $0 is LayoutAddTile } ?? tray) }
    #endif
}

/// Return makes the layout; Esc closes the window.
private final class LayoutWindow: NSWindow {
    var onReturn: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        if [36, 76].contains(event.keyCode), event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
            onReturn?()
            return
        }
        super.keyDown(with: event)
    }
    override func cancelOperation(_ sender: Any?) { performClose(nil) }
}

/// The window's content: the plain background, the tray's band, and a drop target for images.
@MainActor
final class LayoutContentView: NSView {
    var onLayout: (() -> Void)?
    var onDrop: (([LayoutImage]) -> Void)?
    var onDragHighlight: ((Bool) -> Void)?
    var trayTop: CGFloat = 0
    var mainWidth: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func draw(_ dirtyRect: NSRect) {
        SLTheme.windowBackground.setFill()
        bounds.fill()
        // The tray's band sits on the bar colour, a hairline above it.
        SLTheme.barBackground.setFill()
        NSRect(x: 0, y: trayTop, width: mainWidth, height: bounds.height - trayTop).fill()
        SLTheme.separator.setFill()
        NSRect(x: 0, y: trayTop, width: mainWidth, height: 1 / (window?.backingScaleFactor ?? 2)).fill()
    }

    private static func images(from pb: NSPasteboard) -> [LayoutImage] {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL] ?? []
        if !urls.isEmpty { return urls.compactMap(LayoutFiles.load) }
        guard let ns = NSImage(pasteboard: pb), let img = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        return [LayoutImage(image: img, scale: max(1, (CGFloat(img.width) / max(ns.size.width, 1)).rounded()))]
    }

    private static func hasImages(_ pb: NSPasteboard) -> Bool {
        pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]])
            || pb.canReadItem(withDataConformingToTypes: [UTType.png.identifier, UTType.tiff.identifier])
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard Self.hasImages(sender.draggingPasteboard) else { return [] }
        onDragHighlight?(true)
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { onDragHighlight?(false) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDragHighlight?(false)
        let images = Self.images(from: sender.draggingPasteboard)
        guard !images.isEmpty else { return false }
        onDrop?(images)
        return true
    }
}

/// The live preview: the picture fitted into the canvas area (on a checkerboard when it's
/// transparent), or, with no images yet, a line saying how to add some.
@MainActor
final class LayoutPreviewView: NSView {
    var onAdd: ((NSView) -> Void)?
    var isEmpty = true { didSet { if isEmpty != oldValue { updateEmpty() } } }
    var dropHighlight = false { didSet { if dropHighlight != oldValue { needsDisplay = true } } }
    private let picture = CALayer()
    private let checker = CALayer()
    private var image: CGImage?
    private let emptyTitle = SLLabel("Drop images here", style: .title)
    private let emptyHint = SLLabel("Or add recent captures and files.", style: .small)
    private let addButton = SLButton(title: "Add Images…")
    static let margin: CGFloat = 32

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        checker.isHidden = true
        picture.contentsGravity = .resizeAspect
        picture.minificationFilter = .trilinear
        layer?.addSublayer(checker)
        layer?.addSublayer(picture)
        emptyHint.color = SLTheme.info
        addButton.onPress = { [weak self] in
            guard let self else { return }
            onAdd?(addButton)
        }
        [emptyTitle, emptyHint, addButton].forEach(addSubview)
        updateEmpty()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { false }

    func show(_ image: CGImage?, transparent: Bool) {
        self.image = image
        picture.contents = image
        checker.isHidden = !transparent || image == nil
        placePicture()
    }

    private func updateEmpty() {
        [emptyTitle, emptyHint, addButton].forEach { $0.isHidden = !isEmpty }
        picture.isHidden = isEmpty
        if isEmpty { checker.isHidden = true }
        needsLayout = true
    }

    /// The picture's rect: fitted inside the margin, never enlarged past its own pixels.
    private func placePicture() {
        guard let image else { return }
        let area = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        let scale = window?.backingScaleFactor ?? 2
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let k = min(area.width / max(size.width, 1), area.height / max(size.height, 1))
        let w = (size.width * k).rounded(), h = (size.height * k).rounded()
        let r = CGRect(x: (bounds.midX - w / 2).rounded(), y: (bounds.midY - h / 2).rounded(), width: w, height: h)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = r
        checker.frame = r
        if !checker.isHidden { checker.backgroundColor = NSColor(patternImage: Self.checkerTile(in: self)).cgColor }
        CATransaction.commit()
    }

    static func checkerTile(in view: NSView) -> NSImage {
        let light = SLTheme.cgColor(SLTheme.checkerLight, in: view), dark = SLTheme.cgColor(SLTheme.checkerDark, in: view)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setFillColor(light)
            ctx.fill(r)
            ctx.setFillColor(dark)
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            ctx.fill(CGRect(x: 8, y: 8, width: 8, height: 8))
            return true
        }
    }

    override func layout() {
        super.layout()
        placePicture()
        let t = emptyTitle.intrinsicContentSize, h = emptyHint.intrinsicContentSize, a = addButton.intrinsicContentSize
        let top = (bounds.midY - (t.height + 6 + h.height + 16 + a.height) / 2).rounded()
        emptyTitle.frame = CGRect(x: (bounds.midX - t.width / 2).rounded(), y: top, width: t.width, height: t.height)
        emptyHint.frame = CGRect(x: (bounds.midX - h.width / 2).rounded(), y: top + t.height + 6, width: h.width, height: h.height)
        addButton.frame = CGRect(x: (bounds.midX - a.width / 2).rounded(), y: emptyHint.frame.maxY + 16, width: a.width, height: a.height)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        placePicture()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        SLTheme.canvasBackground.setFill()
        bounds.fill()
        if dropHighlight {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 10), xRadius: 10, yRadius: 10)
            path.lineWidth = 2
            SLTheme.accent.setStroke()
            path.stroke()
        }
    }
}

/// The Add popover: recent captures to click in, and Choose Files….
@MainActor
final class LayoutAddPanel: NSView {
    var onPick: ((LayoutImage) -> Void)?
    var onChooseFiles: (() -> Void)?
    private let title = SLLabel("Recent Captures", style: .small)
    private let note = SLLabel("Loading…", style: .small)
    private let choose = SLButton(title: "Choose Files…")
    private var tiles: [LayoutRecentTile] = []
    static let width: CGFloat = 300
    static let perRow = 3
    static let tile = CGSize(width: 84, height: 60)

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 120))
        title.color = SLTheme.info
        note.color = SLTheme.info
        choose.onPress = { [weak self] in self?.onChooseFiles?() }
        [title, note, choose].forEach(addSubview)
        relayout()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { frame.size }

    func setRecents(_ images: [LayoutImage]) {
        tiles.forEach { $0.removeFromSuperview() }
        tiles = images.map { img in
            let t = LayoutRecentTile(image: img)
            t.onPress = { [weak self, weak t] in
                guard let self, let t, !t.added else { return }
                t.added = true
                onPick?(img)
            }
            addSubview(t)
            return t
        }
        note.text = images.isEmpty ? "No recent captures." : ""
        relayout()
    }

    private func relayout() {
        let pad: CGFloat = 12
        title.frame = CGRect(x: pad, y: pad, width: Self.width - 2 * pad, height: 16)
        var y = title.frame.maxY + 8
        if tiles.isEmpty {
            note.frame = CGRect(x: pad, y: y, width: Self.width - 2 * pad, height: 16)
            y = note.frame.maxY + 12
        } else {
            let gap = ((Self.width - 2 * pad - CGFloat(Self.perRow) * Self.tile.width) / CGFloat(Self.perRow - 1)).rounded(.down)
            for (i, t) in tiles.enumerated() {
                t.frame = CGRect(x: pad + CGFloat(i % Self.perRow) * (Self.tile.width + gap), y: y + CGFloat(i / Self.perRow) * (Self.tile.height + gap),
                                 width: Self.tile.width, height: Self.tile.height)
            }
            y += CGFloat((tiles.count + Self.perRow - 1) / Self.perRow) * (Self.tile.height + gap) - gap + 12
            note.frame = .zero
        }
        let c = choose.intrinsicContentSize
        choose.frame = CGRect(x: Self.width - pad - c.width, y: y, width: c.width, height: c.height)
        setFrameSize(NSSize(width: Self.width, height: choose.frame.maxY + pad))
    }
}

/// A recent capture in the Add popover; once added it dims and shows a check.
@MainActor
final class LayoutRecentTile: SLControl {
    let thumbnail: CGImage
    var added = false { didSet { needsDisplay = true } }

    init(image: LayoutImage) {
        thumbnail = LayoutWindowController.thumbnail(image.image)
        super.init(frame: .zero)
        toolTip = "\(image.image.width) × \(image.image.height) px"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var accessibilityKind: NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { added ? "Capture, added" : "Add capture, \(toolTip ?? "")" }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(SLTheme.cgColor(SLTheme.canvasBackground, in: self))
        ctx.fill(r)
        let s = CGSize(width: thumbnail.width, height: thumbnail.height)
        let k = max(r.width / s.width, r.height / s.height)
        ctx.interpolationQuality = .high
        ctx.setAlpha(added ? 0.45 : 1)
        ctx.draw(thumbnail, in: CGRect(x: r.midX - s.width * k / 2, y: r.midY - s.height * k / 2, width: s.width * k, height: s.height * k))
        if isPressed { ctx.setFillColor(NSColor.black.withAlphaComponent(0.15).cgColor); ctx.fill(r) }
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setLineWidth(isHovered && !added ? 2 : 0.5)
        ctx.setStrokeColor(SLTheme.cgColor(isHovered && !added ? SLTheme.accent : SLTheme.surfaceHairline, in: self))
        ctx.strokePath()
        if added {
            let badge = CGRect(x: r.midX - 11, y: r.midY - 11, width: 22, height: 22)
            ctx.setFillColor(SLTheme.cgColor(SLTheme.accent, in: self))
            ctx.fillEllipse(in: badge)
            SLIcon.check.draw(in: badge.insetBy(dx: 4, dy: 4), color: SLTheme.onAccent, context: ctx)
        }
    }
}
