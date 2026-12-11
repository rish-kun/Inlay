import AppKit
import Annotations
import Editor
import ImageIO
import SnaplineUI
import UniformTypeIdentifiers

/// What the Store Images window reads from and writes to the app.
public struct StoreImageSources {
    public var brand: @MainActor () -> BrandKit
    public var saveBrand: @MainActor (BrandKit) -> Void
    /// Copies a chosen logo into Inlay's folder; its path.
    public var keepLogo: @MainActor (URL) -> String?
    public var template: @MainActor () -> StoreTemplate?
    public var saveTemplate: @MainActor (StoreTemplate) -> Void
    public var recents: @MainActor () async -> [CGImage]

    public init(settings brand: @escaping @MainActor () -> BrandKit, saveBrand: @escaping @MainActor (BrandKit) -> Void,
                keepLogo: @escaping @MainActor (URL) -> String?, template: @escaping @MainActor () -> StoreTemplate?,
                saveTemplate: @escaping @MainActor (StoreTemplate) -> Void, recents: @escaping @MainActor () async -> [CGImage]) {
        self.brand = brand
        self.saveBrand = saveBrand
        self.keepLogo = keepLogo
        self.template = template
        self.saveTemplate = saveTemplate
        self.recents = recents
    }
}

/// Store Images: screenshots made into store and social images at an exact size. One look (the
/// template) for the whole batch, the words per screenshot. Its own window rather than a Layout
/// kind: a layout makes one picture from many, this makes many pictures of one fixed size, and its
/// preview has to show that size's exact shape.
@MainActor
public final class StoreImageWindowController: NSObject, NSWindowDelegate {
    public private(set) static var current: StoreImageWindowController?

    struct Item {
        let id = UUID()
        var image: CGImage
        var thumbnail: CGImage
        var caption = ""
        var subcaption = ""
    }

    let window: NSWindow
    private let sources: StoreImageSources
    private let content = StoreContentView()
    let preview = StorePreviewView()
    let tray = StoreTray()
    let sidebar: StoreSidebar
    private(set) var items: [Item] = []
    private(set) var selected: UUID?
    private(set) var template: StoreTemplate
    private var brand: BrandKit
    private var rendering = false, dirty = false

    @discardableResult
    public static func show(images: [CGImage], sources: StoreImageSources) -> StoreImageWindowController {
        let c = current ?? StoreImageWindowController(sources: sources)
        current = c
        c.add(images)
        c.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        return c
    }

    private init(sources: StoreImageSources) {
        self.sources = sources
        brand = sources.brand()
        template = sources.template() ?? StoreTemplate()
        sidebar = StoreSidebar(template: template, brand: brand)
        window = StoreWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init()
        window.title = "Store Images"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 860, height: StoreSidebar.minHeight)
        window.delegate = self
        window.contentView = content
        [preview, tray, sidebar].forEach(content.addSubview)
        content.onLayout = { [weak self] in self?.layoutViews() }
        content.onDrop = { [weak self] images in self?.add(images) }
        sidebar.onTemplate = { [weak self] t, final in self?.templateChanged(t, final: final) }
        sidebar.onWords = { [weak self] caption, sub in self?.wordsChanged(caption, sub) }
        sidebar.onBrand = { [weak self] kit in self?.brandChanged(kit) }
        sidebar.keepLogo = { [weak self] url in self?.sources.keepLogo(url) }
        sidebar.onExport = { [weak self] in self?.exportAll() }
        tray.onSelect = { [weak self] id in self?.select(id) }
        tray.onRemove = { [weak self] id in self?.remove(id) }
        tray.onAdd = { [weak self] in self?.chooseFiles() }
        preview.onAdd = { [weak self] in self?.chooseFiles() }
        (window as? StoreWindow)?.onReturn = { [weak self] in self?.exportAll() }
        window.center()
        layoutViews()
        refresh()
    }

    // MARK: Screenshots

    func add(_ images: [CGImage]) {
        guard !images.isEmpty else { return }
        for image in images.prefix(20 - items.count) {
            let thumb = GuideCenter.downscale(image, toWidth: 240) ?? image
            items.append(Item(image: image, thumbnail: thumb))
        }
        if selected == nil { selected = items.first?.id }
        itemsChanged()
    }

    private func remove(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: i)
        if selected == id { selected = items.indices.contains(i) ? items[i].id : items.last?.id }
        itemsChanged()
    }

    func select(_ id: UUID?) {
        selected = id
        itemsChanged()
    }

    private func itemsChanged() {
        tray.show(items.map { ($0.id, $0.thumbnail) }, selected: selected)
        let item = items.first { $0.id == selected }
        sidebar.showWords(caption: item?.caption ?? "", subcaption: item?.subcaption ?? "", enabled: item != nil)
        refresh()
    }

    private func wordsChanged(_ caption: String, _ sub: String) {
        guard let i = items.firstIndex(where: { $0.id == selected }) else { return }
        items[i].caption = caption
        items[i].subcaption = sub
        refresh()
    }

    private func templateChanged(_ t: StoreTemplate, final: Bool) {
        template = t
        if final { sources.saveTemplate(t) }
        refresh()
    }

    private func brandChanged(_ kit: BrandKit) {
        brand = kit
        sources.saveBrand(kit)
        refresh()
    }

    private func chooseFiles() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .image]
        open.allowsMultipleSelection = true
        open.message = "Choose screenshots to make into store images."
        open.beginSheetModal(for: window) { [weak self] r in
            MainActor.assumeIsolated {
                guard r == .OK else { return }
                self?.add(open.urls.compactMap(StoreImageWindowController.load))
            }
        }
    }

    nonisolated static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: Preview

    /// The template with the brand applied when it's on.
    var effectiveTemplate: StoreTemplate {
        template.brand ? brand.applied(to: template, explicit: sidebar.explicit) : template
    }

    private func inputs(for item: Item) -> StoreRenderer.Inputs {
        let t = effectiveTemplate
        return StoreRenderer.Inputs(shot: StoreShot(image: item.image, caption: item.caption, subcaption: item.subcaption), template: t,
                                    brand: t.brand ? brand : nil, logo: t.brand ? StoreFiles.logo(brand) : nil)
    }

    private func refresh() {
        let t = effectiveTemplate
        let n = items.count
        sidebar.readout.text = "\(t.width) × \(t.height) px" + (n == 0 ? "" : n == 1 ? " · 1 image" : " · \(n) images")
        sidebar.setExport(enabled: n > 0)
        preview.aspect = CGSize(width: t.width, height: t.height)
        dirty = true
        renderPreview()
    }

    /// One render at a time, at the preview's own pixel size: the full-size layout drawn smaller,
    /// so the words wrap exactly as they will in the export.
    private func renderPreview() {
        guard dirty, !rendering else { return }
        dirty = false
        guard let item = items.first(where: { $0.id == selected }) else { preview.image = nil; return }
        let t = effectiveTemplate
        let fit = preview.fitSize(for: CGSize(width: t.width, height: t.height))
        let k = min(1, fit.width * window.backingScaleFactor / CGFloat(t.width))
        let job = inputs(for: item)
        rendering = true
        Task.detached(priority: .userInitiated) {
            let image = StoreFiles.render(job, scale: k)?.image
            await MainActor.run { [weak self] in
                guard let self else { return }
                rendering = false
                if let image { preview.image = image }
                renderPreview()
            }
        }
    }

    // MARK: Export

    private func exportAll() {
        guard !items.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        panel.message = "Choose a folder for the \(items.count == 1 ? "image" : "\(items.count) images") (named store-01, store-02 …)."
        panel.beginSheetModal(for: window) { [weak self] r in
            MainActor.assumeIsolated {
                guard r == .OK, let dir = panel.url, let self else { return }
                self.write(to: dir)
            }
        }
    }

    private func write(to dir: URL) {
        let t = effectiveTemplate
        let preset = StorePreset.all.first { $0.width == t.width && $0.height == t.height }?.id ?? "\(t.width)x\(t.height)"
        let jobs = items.map { inputs(for: $0) }
        sidebar.setExport(enabled: false)
        Task.detached(priority: .userInitiated) {
            var written: [URL] = []
            for (i, job) in jobs.enumerated() {
                guard let r = StoreFiles.render(job) else { continue }
                let url = dir.appending(path: StoreFiles.fileName(i, preset: preset))
                if (try? StoreFiles.write(r.image, to: url)) != nil { written.append(url) }
            }
            let done = written
            await MainActor.run { [weak self] in
                self?.sidebar.setExport(enabled: true)
                if done.count == jobs.count {
                    Toast.show(done.count == 1 ? "Exported 1 image" : "Exported \(done.count) images", kind: .success,
                               action: Toast.Action("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(done) })
                } else {
                    Toast.show("Couldn't export \(jobs.count - done.count) of the images", kind: .error)
                }
            }
        }
    }

    // MARK: Window

    private func layoutViews() {
        let b = content.bounds
        let side = StoreSidebar.width, trayH: CGFloat = 108
        sidebar.frame = CGRect(x: b.width - side, y: 0, width: side, height: b.height)
        let mainW = b.width - side
        preview.frame = CGRect(x: 0, y: 40, width: mainW, height: b.height - 40 - trayH)
        tray.frame = CGRect(x: 0, y: b.height - trayH, width: mainW, height: trayH)
        content.mainWidth = mainW
        content.trayTop = tray.frame.minY
        content.needsDisplay = true
        dirty = true
        renderPreview()
    }

    public func windowWillClose(_ notification: Notification) {
        sidebar.closePopovers()
        if Self.current === self { Self.current = nil }
    }

    #if SNAPLINE_SELFTEST
    public var windowForSelfTest: NSWindow { window }
    public func setForSelfTest(template t: StoreTemplate, captions: [(String, String)], select: Int = 0) {
        template = t
        sidebar.configure(t)
        for (i, c) in captions.enumerated() where items.indices.contains(i) { items[i].caption = c.0; items[i].subcaption = c.1 }
        selected = items.indices.contains(select) ? items[select].id : nil
        itemsChanged()
    }
    public func settleForSelfTest() async {
        for _ in 0..<100 where rendering || dirty { try? await Task.sleep(for: .milliseconds(30)) }
    }
    public func showBrandForSelfTest() { sidebar.showBrandEditor() }
    #endif
}

/// Return exports; Esc closes.
private final class StoreWindow: NSWindow {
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

/// The window's background, the tray's band, and a drop target for screenshots.
@MainActor
final class StoreContentView: NSView {
    var onLayout: (() -> Void)?
    var onDrop: (([CGImage]) -> Void)?
    var mainWidth: CGFloat = 0
    var trayTop: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); onLayout?() }

    override func draw(_ dirtyRect: NSRect) {
        SLTheme.canvasBackground.setFill()
        bounds.fill()
        SLTheme.windowBackground.setFill()
        NSRect(x: mainWidth, y: 0, width: bounds.width - mainWidth, height: bounds.height).fill()
        NSRect(x: 0, y: trayTop, width: mainWidth, height: bounds.height - trayTop).fill()
        SLTheme.separator.setFill()
        let px = 1 / (window?.backingScaleFactor ?? 2)
        NSRect(x: mainWidth, y: 0, width: px, height: bounds.height).fill()
        NSRect(x: 0, y: trayTop, width: mainWidth, height: px).fill()
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    private func urls(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { urls(sender).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let images = urls(sender).compactMap(StoreImageWindowController.load)
        onDrop?(images)
        return !images.isEmpty
    }
}

/// The selected screenshot as it will be exported, at the size's exact shape, with a soft edge so
/// a white image still reads against the canvas.
@MainActor
final class StorePreviewView: NSView {
    var onAdd: (() -> Void)?
    var image: CGImage? { didSet { needsDisplay = true; updateEmpty() } }
    var aspect = CGSize(width: 1320, height: 2868) { didSet { needsDisplay = true } }
    private let emptyLabel = SLLabel("Drop screenshots here", style: .body)
    private let addButton = SLButton(title: "Choose Screenshots…")

    override init(frame: NSRect) {
        super.init(frame: frame)
        emptyLabel.color = SLTheme.info
        addButton.onPress = { [weak self] in self?.onAdd?() }
        [emptyLabel, addButton].forEach(addSubview)
        updateEmpty()
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    private func updateEmpty() {
        emptyLabel.isHidden = image != nil
        addButton.isHidden = image != nil
    }

    func fitSize(for size: CGSize) -> CGSize {
        let room = bounds.insetBy(dx: 40, dy: 28)
        let k = min(room.width / max(size.width, 1), room.height / max(size.height, 1))
        return CGSize(width: max(size.width * k, 1), height: max(size.height * k, 1))
    }

    override func layout() {
        super.layout()
        let l = emptyLabel.intrinsicContentSize, w = max(addButton.intrinsicContentSize.width, 150)
        emptyLabel.frame = CGRect(x: (bounds.width - l.width) / 2, y: bounds.midY - 30, width: l.width, height: l.height)
        addButton.frame = CGRect(x: (bounds.width - w) / 2, y: bounds.midY, width: w, height: SLTheme.controlHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let s = fitSize(for: aspect)
        let r = CGRect(x: ((bounds.width - s.width) / 2).rounded(), y: ((bounds.height - s.height) / 2).rounded(), width: s.width.rounded(), height: s.height.rounded())
        guard let image else {
            // The size's outline, dashed, until there's a screenshot to show in it.
            let p = NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8)
            p.setLineDash([5, 4], count: 2, phase: 0)
            SLTheme.toolbarDivider.setStroke()
            p.lineWidth = 1
            p.stroke()
            return
        }
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 24, color: SLTheme.tileShadow.cgColor)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(r)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}

/// The screenshots in the batch: click one to see and caption it; right-click or its badge removes it.
@MainActor
final class StoreTray: NSView {
    var onSelect: ((UUID) -> Void)?
    var onRemove: ((UUID) -> Void)?
    var onAdd: (() -> Void)?
    private var tiles: [(id: UUID, image: CGImage, rect: CGRect)] = []
    private var selected: UUID?
    private var hover: Int?
    private var addRect = CGRect.zero
    static let tileH: CGFloat = 72

    override var isFlipped: Bool { true }

    func show(_ items: [(UUID, CGImage)], selected: UUID?) {
        self.selected = selected
        var x: CGFloat = 20
        tiles = items.map { id, image in
            let w = min(max(Self.tileH * CGFloat(image.width) / CGFloat(max(image.height, 1)), 40), 140)
            defer { x += w + 12 }
            return (id, image, CGRect(x: x, y: 18, width: w, height: Self.tileH))
        }
        addRect = CGRect(x: x, y: 18, width: 56, height: Self.tileH)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel("Screenshots, \(items.count)")
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let h = tiles.firstIndex { $0.rect.contains(p) }
        if h != hover { hover = h; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hover = nil; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if addRect.contains(p) { onAdd?(); return }
        guard let t = tiles.first(where: { $0.rect.contains(p) }) else { return }
        if removeRect(t.rect).insetBy(dx: -4, dy: -4).contains(p), tiles.firstIndex(where: { $0.id == t.id }) == hover {
            onRemove?(t.id)
        } else {
            onSelect?(t.id)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard let t = tiles.first(where: { $0.rect.contains(p) }) else { return nil }
        let m = NSMenu()
        let target = GuideMenuTarget { [weak self] in self?.onRemove?(t.id) }
        let item = NSMenuItem(title: "Remove", action: #selector(GuideMenuTarget.run(_:)), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        m.addItem(item)
        return m
    }

    private func removeRect(_ r: CGRect) -> CGRect { CGRect(x: r.maxX - 18, y: r.minY - 6, width: 22, height: 22) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (i, t) in tiles.enumerated() {
            let path = NSBezierPath(roundedRect: t.rect, xRadius: 6, yRadius: 6)
            ctx.saveGState()
            path.addClip()
            ctx.translateBy(x: t.rect.minX, y: t.rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            let k = max(t.rect.width / CGFloat(t.image.width), t.rect.height / CGFloat(t.image.height))
            let w = CGFloat(t.image.width) * k, h = CGFloat(t.image.height) * k
            ctx.draw(t.image, in: CGRect(x: (t.rect.width - w) / 2, y: (t.rect.height - h) / 2, width: w, height: h))
            ctx.restoreGState()
            if t.id == selected {
                let ring = NSBezierPath(roundedRect: t.rect.insetBy(dx: -3, dy: -3), xRadius: 8.5, yRadius: 8.5)
                ring.lineWidth = 2
                SLTheme.accent.setStroke()
                ring.stroke()
            } else {
                SLTheme.surfaceHairline.setStroke()
                path.lineWidth = 1
                path.stroke()
            }
            if i == hover {
                let r = removeRect(t.rect)
                SLTheme.hudBackground.setFill()
                NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)).fill()
                SLIcon.close.image(pointSize: 10, color: SLTheme.hudText).draw(in: r.insetBy(dx: 6, dy: 6))
            }
        }
        // The Add tile: a dashed outline with a plus.
        let add = NSBezierPath(roundedRect: addRect, xRadius: 6, yRadius: 6)
        add.setLineDash([4, 3], count: 2, phase: 0)
        SLTheme.toolbarDivider.setStroke()
        add.lineWidth = 1
        add.stroke()
        let plus = NSBezierPath()
        plus.move(to: NSPoint(x: addRect.midX - 7, y: addRect.midY)); plus.line(to: NSPoint(x: addRect.midX + 7, y: addRect.midY))
        plus.move(to: NSPoint(x: addRect.midX, y: addRect.midY - 7)); plus.line(to: NSPoint(x: addRect.midX, y: addRect.midY + 7))
        plus.lineWidth = 1.5
        plus.lineCapStyle = .round
        SLTheme.info.setStroke()
        plus.stroke()
    }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}
