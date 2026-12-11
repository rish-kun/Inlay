import AppKit
import Annotations
import SnaplineUI

/// The Unsplash tab: a sheet over the editor with a search, a few curated topics and a grid of
/// photos, each credited to its photographer. It connects only while it's open (and not before
/// it opens: nothing is fetched ahead); picking a photo downloads it, tells Unsplash it was used,
/// and makes it the background, keeping the sheet open so others can be tried. With no access key
/// in this build it says so, quietly, and connects to nothing.
@MainActor
final class UnsplashBrowser: NSWindowController, NSWindowDelegate {
    /// Applies a picked photo; true once it's the background.
    var onPick: ((UnsplashPhoto) async -> Bool)?
    /// The sheet closed.
    var onClose: (() -> Void)?

    private let client: UnsplashClient?
    let search = SLTextField("", placeholder: "Search Unsplash")
    let topics = SLSegmentedBar(items: UnsplashClient.topics.map { SLSegmentedBar.Item(icon: .document, toolTip: $0.title, title: $0.title) },
                                mode: .selectOne)
    let status = SLLabel("", style: .info)
    let retry = SLButton(title: "Try Again")
    let more = SLButton(title: "More Photos")
    let done = SLButton(title: "Done", style: .primary)
    let credit = BackdropCreditLink()
    private let homepage = BackdropCreditLink()
    private let grid = FlippedView()
    private let scroll = NSScrollView()
    private(set) var tiles: [UnsplashTile] = []
    /// What the grid shows: a topic's slug or a search, and the pages loaded.
    private var source: (topic: String?, query: String?) = ("wallpapers", nil)
    private var page = 1
    private var loading: Task<Void, Never>?
    private var thumbs: [Task<Void, Never>] = []

    static let size = NSSize(width: 640, height: 560)
    static let columns = 3

    init(client: UnsplashClient?) {
        self.client = client
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered, defer: true)
        panel.title = "Unsplash"
        panel.contentView = SheetBackground(frame: NSRect(origin: .zero, size: Self.size))
        super.init(window: panel)
        panel.delegate = self
        build()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Opens over `parent` as a sheet, and loads the first topic (the first connection).
    func begin(on parent: NSWindow) {
        guard let window else { return }
        parent.beginSheet(window)
        guard client != nil else { showUnconfigured(); return }
        topics.selectedIndex = 0
        load(reset: true)
        window.makeFirstResponder(search)
    }

    /// No access key in this build: a quiet note, nothing to search, nothing connects.
    func showUnconfigured() {
        show(status: UnsplashError.notConfigured.message + " Scenes and your own photos work as usual.", retry: false)
        for v in [search, topics, homepage, more] as [NSView] { v.isHidden = true }
    }

    func close(_ sender: Any? = nil) {
        loading?.cancel()
        thumbs.forEach { $0.cancel() }
        thumbs = []
        if let window, let parent = window.sheetParent { parent.endSheet(window) } else { window?.close() }
        onClose?()
    }

    // MARK: Layout

    private func build() {
        guard let content = window?.contentView else { return }
        search.onCommit = { [weak self] text in self?.searchFor(text) }
        topics.showsTitles = true
        topics.onChange = { [weak self] i in self?.pickTopic(i) }
        retry.onPress = { [weak self] in self?.load(reset: self?.tiles.isEmpty ?? true) }
        more.onPress = { [weak self] in self?.load(reset: false) }
        done.onPress = { [weak self] in self?.close() }
        homepage.show(PhotoCredit(source: "unsplash", photoID: "", photographer: "", photographerURL: "",
                                  photoURL: UnsplashClient.homepage.absoluteString))
        homepage.text = "Photos from Unsplash"
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        for v in [search, topics, scroll, status, retry, done, credit, homepage] as [NSView] { content.addSubview(v) }
        grid.addSubview(more)
        retry.isHidden = true
        more.isHidden = true
        credit.show(nil)
        let w = Self.size.width, h = Self.size.height, inset: CGFloat = 16
        search.frame = CGRect(x: inset, y: h - inset - 26, width: w - 2 * inset, height: 26)
        let tw = topics.intrinsicContentSize
        topics.frame = CGRect(x: inset, y: search.frame.minY - 12 - tw.height, width: tw.width, height: tw.height)
        let footer: CGFloat = 52
        scroll.frame = CGRect(x: inset, y: footer, width: w - 2 * inset, height: topics.frame.minY - 12 - footer)
        let ds = done.intrinsicContentSize
        done.frame = CGRect(x: w - inset - max(ds.width, 72), y: (footer - ds.height) / 2, width: max(ds.width, 72), height: ds.height)
        homepage.frame = CGRect(x: inset, y: footer / 2 - 1, width: 220, height: 16)
        credit.frame = CGRect(x: inset, y: footer / 2 - 17, width: done.frame.minX - inset - 12, height: 16)
        status.frame = CGRect(x: inset, y: scroll.frame.midY, width: w - 2 * inset, height: 18)
        status.alignment = .center
        let rs = retry.intrinsicContentSize
        retry.frame = CGRect(x: (w - rs.width) / 2, y: status.frame.minY - 12 - rs.height, width: rs.width, height: rs.height)
    }

    private func layoutTiles() {
        let width = scroll.contentSize.width, gap: CGFloat = 12
        let tw = ((width - gap * CGFloat(Self.columns - 1)) / CGFloat(Self.columns)).rounded(.down)
        let th = (tw * 2 / 3).rounded() + UnsplashTile.captionHeight
        let rows = (tiles.count + Self.columns - 1) / Self.columns
        let moreHeight: CGFloat = more.isHidden ? 0 : 44
        let height = max(scroll.contentSize.height, CGFloat(rows) * (th + gap) + moreHeight)
        grid.frame = CGRect(x: 0, y: 0, width: width, height: height)
        for (i, t) in tiles.enumerated() {
            t.frame = CGRect(x: CGFloat(i % Self.columns) * (tw + gap), y: CGFloat(i / Self.columns) * (th + gap), width: tw, height: th)
        }
        let ms = more.intrinsicContentSize
        more.frame = CGRect(x: (width - ms.width) / 2, y: CGFloat(rows) * (th + gap) + 4, width: ms.width, height: ms.height)
    }

    private func show(status text: String?, retry showRetry: Bool) {
        status.text = text ?? ""
        status.isHidden = text == nil
        retry.isHidden = !showRetry
    }

    // MARK: Loading

    private func pickTopic(_ i: Int) {
        source = (UnsplashClient.topics[i].slug, nil)
        load(reset: true)
    }

    private func searchFor(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q != source.query else { return }
        source = (nil, q)
        topics.selectedIndex = nil
        load(reset: true)
    }

    /// The first page of what's chosen (`reset`), or the next one.
    func load(reset: Bool) {
        guard let client else { return }
        loading?.cancel()
        if reset {
            thumbs.forEach { $0.cancel() }
            thumbs = []
            tiles.forEach { $0.removeFromSuperview() }
            tiles = []
            page = 1
            more.isHidden = true
            layoutTiles()
            show(status: "Loading photos…", retry: false)
        } else {
            page += 1
            more.isEnabled = false
        }
        let source = source, page = page
        loading = Task { [weak self] in
            let result: Result<[UnsplashPhoto], UnsplashError>
            do throws(UnsplashError) {
                if let q = source.query {
                    result = .success(try await client.search(q, page: page))
                } else {
                    result = .success(try await client.topic(source.topic ?? "wallpapers", page: page))
                }
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            self.more.isEnabled = true
            switch result {
            case .success(let photos):
                self.add(photos)
                self.more.isHidden = photos.count < 24
                if self.tiles.isEmpty {
                    self.show(status: source.query.map { "No photos for “\($0)”." } ?? "No photos here right now.", retry: false)
                } else {
                    self.show(status: nil, retry: false)
                }
            case .failure(let error):
                if reset { self.show(status: error.message, retry: true) } else { self.page -= 1 }
            }
            self.layoutTiles()
        }
    }

    private func add(_ photos: [UnsplashPhoto]) {
        guard let client else { return }
        for p in photos where !tiles.contains(where: { $0.photo.id == p.id }) {
            let tile = UnsplashTile(photo: p)
            tile.onPress = { [weak self, weak tile] in
                guard let self, let tile else { return }
                self.pick(tile)
            }
            tiles.append(tile)
            grid.addSubview(tile)
            // Thumbnails are loaded for the photos listed, never ahead of them.
            thumbs.append(Task { [weak tile] in
                guard let data = try? await client.thumbnail(p), !Task.isCancelled,
                      let image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                tile?.image = image
            })
        }
    }

    private func pick(_ tile: UnsplashTile) {
        guard let onPick, !tile.isApplying else { return }
        tile.isApplying = true
        Task { [weak self] in
            let ok = await onPick(tile.photo)
            guard let self else { return }
            tile.isApplying = false
            if ok {
                for t in self.tiles { t.isSelected = t === tile }
                self.credit.show(tile.photo.credit)
            } else {
                Toast.show("Couldn't use that photo. Try another.", kind: .info)
            }
        }
    }

    // MARK: Keys

    override func cancelOperation(_ sender: Any?) { close() }

    func windowShouldClose(_ sender: NSWindow) -> Bool { close(); return false }
}

/// One photo in the grid: its thumbnail (its own average colour until that loads) and, under
/// it, its photographer, as Unsplash asks wherever a photo is offered.
@MainActor
final class UnsplashTile: SLControl {
    static let captionHeight: CGFloat = 20
    let photo: UnsplashPhoto
    var image: CGImage? { didSet { needsDisplay = true } }
    var isSelected = false { didSet { needsDisplay = true } }
    var isApplying = false { didSet { needsDisplay = true } }

    init(photo: UnsplashPhoto) {
        self.photo = photo
        super.init(frame: .zero)
        toolTip = photo.summary.map { "\($0), by \(photo.photographer)" } ?? "Photo by \(photo.photographer)"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var accessibilityKind: NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { photo.credit.text }

    private var placeholder: NSColor {
        guard let hex = photo.color?.dropFirst(), hex.count == 6, let v = UInt32(hex, radix: 16) else { return SLTheme.controlFill }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let picture = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - Self.captionHeight)
        let path = CGPath(roundedRect: picture, cornerWidth: SLTheme.cornerRadius, cornerHeight: SLTheme.cornerRadius, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(placeholder.cgColor)
        ctx.fill(picture)
        if let image {
            // Flipped view: draw the image upright.
            ctx.saveGState()
            let r = BackdropRenderer.aspectFill(CGSize(width: image.width, height: image.height), in: picture)
            ctx.translateBy(x: 0, y: r.maxY + r.minY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .high
            ctx.draw(image, in: r)
            ctx.restoreGState()
        }
        if isApplying || isHovered {
            ctx.setFillColor(CGColor(gray: 0, alpha: isApplying ? 0.35 : 0.08))
            ctx.fill(picture)
        }
        ctx.restoreGState()
        if isApplying {
            let text = NSAttributedString(string: "Downloading…", attributes: [.font: SLTheme.smallFont, .foregroundColor: NSColor.white])
            let s = text.size()
            text.draw(at: CGPoint(x: picture.midX - s.width / 2, y: picture.midY - s.height / 2))
        }
        if isSelected || showsKeyFocus {
            ctx.addPath(CGPath(roundedRect: picture.insetBy(dx: 1, dy: 1), cornerWidth: SLTheme.cornerRadius - 1, cornerHeight: SLTheme.cornerRadius - 1, transform: nil))
            ctx.setLineWidth(2)
            ctx.setStrokeColor(SLTheme.cgColor(showsKeyFocus ? SLTheme.focusRing : SLTheme.accent, in: self))
            ctx.strokePath()
        }
        let caption = NSAttributedString(string: photo.photographer, attributes: [.font: SLTheme.smallFont, .foregroundColor: SLTheme.info])
        caption.draw(with: CGRect(x: 2, y: picture.maxY + 4, width: bounds.width - 4, height: 14), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// The sheet's own background, in the window colour of whichever appearance it's drawn in.
final class SheetBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        SLTheme.windowBackground.setFill()
        dirtyRect.fill()
    }
}

/// A plain view whose y runs down, for the grid's rows.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
