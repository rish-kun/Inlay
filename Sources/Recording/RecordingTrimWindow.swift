import AppKit
import AVFoundation
import SnaplineUI
import UniformTypeIdentifiers

/// Trim and Export: the recording plays above a filmstrip with in and out handles; below, the
/// format (MP4 or GIF) and its few options, the size the file will be, and Export. Space plays and
/// pauses (looping the trimmed part), I and O set the in and out points at the playhead. Nothing
/// runs while it sits still: the playhead follows the player only while it plays.
@MainActor
public final class RecordingTrimWindow: NSObject, NSWindowDelegate {
    public enum Format: Int, Sendable { case mp4, gif }

    public struct Defaults: Sendable {
        public var format: Format
        public var gifFPS: Int
        public var gifWidth: Int?
        public var folder: URL
        /// The file name to offer, without its extension.
        public var name: String
        public init(format: Format = .mp4, gifFPS: Int = 15, gifWidth: Int? = 640, folder: URL, name: String) {
            self.format = format
            self.gifFPS = gifFPS
            self.gifWidth = gifWidth
            self.folder = folder
            self.name = name
        }
    }

    private static var open: [RecordingTrimWindow] = []
    /// Told of each finished export: the file and its format.
    public var onExported: (@MainActor (URL, Format) -> Void)?

    let window: NSWindow
    let root: TrimRootView
    let video: URL
    private var defaults: Defaults
    private let player: AVPlayer
    private var observer: Any?
    private var endWatch: NSObjectProtocol?
    private(set) var range: TrimRange
    private var info: (duration: Double, width: Int, height: Int, hasAudio: Bool, bytes: Int)
    private var estimateTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?

    /// Opens the window for `video` (one per file: a second request brings the first forward).
    @discardableResult
    public static func show(video: URL, defaults: Defaults, appearance: NSAppearance? = nil) async -> RecordingTrimWindow? {
        if let w = open.first(where: { $0.video == video }) {
            w.window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return w
        }
        guard let i = try? await VideoExporter.info(video) else { return nil }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: video.path)[.size] as? Int) ?? 0
        let w = RecordingTrimWindow(video: video, info: (i.duration, i.width, i.height, i.hasAudio, bytes), defaults: defaults)
        open.append(w)
        if let appearance { w.window.appearance = appearance }
        w.window.center()
        w.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        w.loadFilmstrip()
        w.refreshEstimate()
        return w
    }

    private init(video: URL, info: (duration: Double, width: Int, height: Int, hasAudio: Bool, bytes: Int), defaults: Defaults) {
        self.video = video
        self.info = info
        self.defaults = defaults
        range = TrimRange(duration: info.duration)
        player = AVPlayer(url: video)
        player.actionAtItemEnd = .pause
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        root = TrimRootView(player: player, name: video.lastPathComponent, hasAudio: info.hasAudio, defaults: defaults,
                            videoSize: CGSize(width: info.width, height: info.height))
        super.init()
        window.title = "Trim and Export"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 600, height: 440)
        window.delegate = self
        window.contentView = root
        root.timeline.duration = info.duration
        root.timeline.range = range
        root.onPlay = { [weak self] in self?.togglePlay() }
        root.onSetIn = { [weak self] in self?.setPoint(start: true) }
        root.onSetOut = { [weak self] in self?.setPoint(start: false) }
        root.onExport = { [weak self] in self?.chooseDestination() }
        root.onOptionsChange = { [weak self] in self?.refreshEstimate() }
        root.timeline.onRangeChange = { [weak self] r, editingStart in
            guard let self else { return }
            range = r
            seek(to: editingStart ? r.start : r.end)
            refreshEstimate()
        }
        root.timeline.onScrub = { [weak self] t in self?.seek(to: t) }
        endWatch = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.looped() }
        }
        root.setTime(0, range: range)
    }

    // MARK: Playing

    private var isPlaying: Bool { player.rate > 0 }

    private func togglePlay() {
        if isPlaying { pause(); return }
        let now = player.currentTime().seconds
        if now < range.start || now >= range.end - 0.05 { seek(to: range.start) }
        player.play()
        root.setPlaying(true)
        // The playhead follows the player only while it plays: a still window costs nothing.
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.played(to: t.seconds) }
        }
    }

    private func pause() {
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        root.setPlaying(false)
    }

    private func played(to t: Double) {
        // The trimmed part loops, the way the exported GIF will.
        if t >= range.end { seek(to: range.start); return }
        root.timeline.playhead = t
        root.setTime(t, range: range)
    }

    private func looped() {
        guard isPlaying || observer != nil else { return }
        seek(to: range.start)
        player.play()
    }

    private func seek(to t: Double) {
        player.seek(to: CMTime(seconds: t, preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero)
        root.timeline.playhead = t
        root.setTime(t, range: range)
    }

    /// I and O: the in or out point moves to the playhead.
    private func setPoint(start: Bool) {
        let t = root.timeline.playhead
        if start { range.setStart(t) } else { range.setEnd(t) }
        root.timeline.range = range
        root.setTime(t, range: range)
        refreshEstimate()
    }

    // MARK: Filmstrip and size

    private func loadFilmstrip() {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.appliesPreferredTrackTransform = true
        let n = TrimTimelineView.thumbnailCount, d = info.duration
        let times = (0..<n).map { CMTime(seconds: d * (Double($0) + 0.5) / Double(n), preferredTimescale: 90_000) }
        Task { [weak self] in
            var images: [CGImage?] = Array(repeating: nil, count: n)
            var i = 0
            for await result in generator.images(for: times) {
                if i < n, let image = try? result.image { images[i] = image }
                i += 1
            }
            self?.root.timeline.thumbnails = images
        }
    }

    private var gifOptions: GIFOptions {
        GIFOptions(fps: root.gifFPS, width: root.gifWidth, start: range.isWhole ? nil : range.start, end: range.isWhole ? nil : range.end)
    }

    /// The size label follows the trim and the options. An MP4 is copied, so its size is the
    /// original's share; a GIF's is measured from a few of its own frames (a moment later).
    private func refreshEstimate() {
        estimateTask?.cancel()
        let share = info.duration > 0 ? range.length / info.duration : 1
        switch root.format {
        case .mp4:
            root.setEstimate("About \(Self.size(Double(info.bytes) * share)) · \(info.width)×\(info.height)")
        case .gif:
            let options = gifOptions, video = video
            let size = GIFEncoder.outputSize(video: CGSize(width: info.width, height: info.height), width: options.width)
            root.setEstimate("Estimating size… · \(size.width)×\(size.height)", dim: true)
            estimateTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                let estimate = await Task.detached(priority: .userInitiated) { try? await GIFEncoder.estimate(video: video, options: options) }.value
                guard !Task.isCancelled, let self else { return }
                if let estimate {
                    root.setEstimate("About \(Self.size(Double(estimate.bytes))) · \(size.width)×\(size.height)")
                } else {
                    root.setEstimate("\(size.width)×\(size.height)")
                }
            }
        }
    }

    static func size(_ bytes: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(0, bytes)), countStyle: .file)
    }

    // MARK: Export

    private func chooseDestination() {
        pause()
        let format = root.format
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format == .gif ? UTType.gif : UTType.mpeg4Movie]
        panel.directoryURL = defaults.folder
        panel.nameFieldStringValue = defaults.name + (format == .gif ? ".gif" : ".mp4")
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let url = panel.url else { return }
                self?.export(to: url, format: format)
            }
        }
    }

    private func export(to out: URL, format: Format) {
        let video = video, range = range, mute = root.mute, options = gifOptions
        root.setExporting(true)
        root.setEstimate("Exporting…", dim: true)
        let report: @MainActor @Sendable (Double) -> Void = { [weak self] p in
            self?.root.setEstimate("Exporting… \(Int(p * 100)) %", dim: true)
        }
        exportTask = Task { [weak self] in
            let result: Result<Void, any Error> = await Task.detached(priority: .userInitiated) {
                do {
                    switch format {
                    case .mp4:
                        try await VideoExporter.export(video, to: out, start: range.isWhole ? nil : range.start,
                                                       end: range.isWhole ? nil : range.end, mute: mute)
                    case .gif:
                        _ = try await GIFEncoder.encode(video: video, to: out, options: options) { p in
                            Task { @MainActor in report(p) }
                        }
                    }
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            root.setExporting(false)
            switch result {
            case .success:
                onExported?(out, format)
                window.close()
            case .failure(let e):
                root.setEstimate("Couldn't export: \(e.localizedDescription)", error: true)
            }
        }
    }

    public func windowWillClose(_ notification: Notification) {
        pause()
        estimateTask?.cancel()
        exportTask?.cancel()
        if let endWatch { NotificationCenter.default.removeObserver(endWatch) }
        endWatch = nil
        player.replaceCurrentItem(with: nil)
        Self.open.removeAll { $0 === self }
    }

    #if SNAPLINE_SELFTEST
    public var windowForSelfTest: NSWindow { window }

    /// Self-test: trims to `start`…`end` and picks a format, as the handles and the choice would.
    public func setForSelfTest(start: Double, end: Double, format: Format, playhead: Double) {
        range = TrimRange(duration: info.duration, start: start, end: end)
        root.timeline.range = range
        root.selectFormat(format)
        seek(to: playhead)
        refreshEstimate()
    }
    #endif
}

/// The window's content: the preview, the filmstrip row and the options row.
final class TrimRootView: NSView {
    static let barHeight: CGFloat = 128
    static let side: CGFloat = 20

    let titleBar: SLTitleBar
    private let preview = PreviewView()
    private let bar = BarView()
    let timeline = TrimTimelineView()
    let playButton = RecordingButton(.glyph(.play), label: "Play", side: 28, iconSide: 16)
    private let timeLabel = SLLabel("0:00.0", style: .info)
    private let rangeLabel = SLLabel("", style: .small)
    let formatChoice = SLRadioGroup(options: ["MP4", "GIF"])
    private let fpsLabel = SLLabel("Frame rate", style: .body)
    let fpsChoice: SLDropdown
    private let widthLabel = SLLabel("Width", style: .body)
    let widthChoice: SLDropdown
    let muteBox = SLCheckbox(title: "Remove sound")
    private let estimate = SLLabel("", style: .small)
    let exportButton = SLButton(title: "Export…", style: .primary)
    private let videoSize: CGSize
    private let widths: [Int?]

    var onPlay: (() -> Void)?
    var onSetIn: (() -> Void)?
    var onSetOut: (() -> Void)?
    var onExport: (() -> Void)?
    var onOptionsChange: (() -> Void)?

    init(player: AVPlayer, name: String, hasAudio: Bool, defaults: RecordingTrimWindow.Defaults, videoSize: CGSize) {
        self.videoSize = videoSize
        let title = SLLabel(name, style: .title)
        title.color = SLTheme.info
        titleBar = SLTitleBar(leading: [], center: [title], trailing: [])
        fpsChoice = SLDropdown(options: GIFOptions.frameRates.map { "\($0) fps" },
                               selected: GIFOptions.frameRates.firstIndex(of: defaults.gifFPS) ?? 1)
        // Widths wider than the video aren't offered: a GIF is never scaled up.
        widths = GIFOptions.widths.filter { $0 == nil || CGFloat($0!) < videoSize.width }
        widthChoice = SLDropdown(options: widths.map { $0.map { "\($0) px" } ?? "Original (\(Int(videoSize.width)) px)" },
                                 selected: widths.firstIndex(of: defaults.gifWidth) ?? 0)
        super.init(frame: .zero)
        preview.playerLayer.player = player
        for v in [preview, bar, titleBar] as [NSView] { addSubview(v) }
        for v in [timeline, playButton, timeLabel, rangeLabel, formatChoice, fpsLabel, fpsChoice, widthLabel, widthChoice, muteBox, estimate,
                  exportButton] as [NSView] { bar.addSubview(v) }
        muteBox.isEnabled = hasAudio
        if !hasAudio { muteBox.toolTip = "This recording has no sound" }
        estimate.alignment = .right
        playButton.onPress = { [weak self] in self?.onPlay?() }
        exportButton.onPress = { [weak self] in self?.onExport?() }
        formatChoice.select(defaults.format.rawValue, fromUser: false)
        formatChoice.onChange = { [weak self] _ in self?.formatChanged() }
        fpsChoice.onChange = { [weak self] _ in self?.onOptionsChange?() }
        widthChoice.onChange = { [weak self] _ in self?.onOptionsChange?() }
        muteBox.onChange = { [weak self] _ in self?.onOptionsChange?() }
        timeLabel.alignment = .right
        formatChanged(notify: false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var format: RecordingTrimWindow.Format { RecordingTrimWindow.Format(rawValue: formatChoice.selectedIndex) ?? .mp4 }
    var gifFPS: Int { GIFOptions.frameRates[min(fpsChoice.selectedIndex, GIFOptions.frameRates.count - 1)] }
    var gifWidth: Int? { widths.indices.contains(widthChoice.selectedIndex) ? widths[widthChoice.selectedIndex] : nil }
    var mute: Bool { muteBox.isOn && muteBox.isEnabled }

    func selectFormat(_ f: RecordingTrimWindow.Format) {
        formatChoice.select(f.rawValue, fromUser: false)
        formatChanged()
    }

    /// MP4 shows Remove sound; GIF shows its frame rate and width.
    private func formatChanged(notify: Bool = true) {
        let gif = format == .gif
        for v in [fpsLabel, fpsChoice, widthLabel, widthChoice] as [NSView] { v.isHidden = !gif }
        muteBox.isHidden = gif
        needsLayout = true
        if notify { onOptionsChange?() }
    }

    func setPlaying(_ on: Bool) {
        playButton.icon = .glyph(on ? .pause : .play)
        playButton.toolTip = on ? "Pause" : "Play"
        playButton.setAccessibilityLabel(on ? "Pause" : "Play")
    }

    func setTime(_ t: Double, range: TrimRange) {
        timeLabel.text = Self.precise(t)
        let length = String(format: "%.1f s", range.length)
        rangeLabel.text = range.isWhole ? "Whole recording (\(length))" : "\(Self.precise(range.start)) to \(Self.precise(range.end)) (\(length))"
    }

    func setEstimate(_ text: String, dim: Bool = false, error: Bool = false) {
        estimate.text = text
        estimate.color = error ? SLTheme.statusError : SLTheme.info
        estimate.alphaValue = dim ? 0.75 : 1
        needsLayout = true
    }

    func setExporting(_ on: Bool) {
        exportButton.isEnabled = !on
        formatChoice.isEnabled = !on
        timeline.isEnabled = !on
    }

    /// "0:03.2": tenths, so a short clip's in and out points can be told apart.
    static func precise(_ t: Double) -> String {
        let tenths = Int((max(0, t) * 10).rounded())
        return RecordingTimeline.clock(Double(tenths / 10)) + ".\(tenths % 10)"
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return super.keyDown(with: event) }
        switch (event.keyCode, event.charactersIgnoringModifiers?.lowercased()) {
        case (49, _): onPlay?()
        case (_, "i"): onSetIn?()
        case (_, "o"): onSetOut?()
        default: super.keyDown(with: event)
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let top = SLTheme.titleBarHeight
        titleBar.frame = CGRect(x: 0, y: h - top, width: w, height: top)
        bar.frame = CGRect(x: 0, y: 0, width: w, height: Self.barHeight)
        preview.frame = CGRect(x: 0, y: Self.barHeight, width: w, height: max(0, h - top - Self.barHeight))
        let s = Self.side
        // Row 1: play, the filmstrip, the playhead's time.
        let stripY: CGFloat = 64, stripH = TrimTimelineView.height
        playButton.frame = CGRect(x: s - 4, y: stripY + (stripH - 28) / 2, width: 28, height: 28)
        let timeW: CGFloat = 56
        timeLabel.frame = CGRect(x: w - s - timeW, y: stripY + (stripH - 16) / 2, width: timeW, height: 16)
        timeline.frame = CGRect(x: playButton.frame.maxX + 10, y: stripY - TrimTimelineView.overhang,
                                width: timeLabel.frame.minX - 12 - playButton.frame.maxX - 10, height: stripH + 2 * TrimTimelineView.overhang)
        // Under the filmstrip: the range on the left, the file's size on the right, edge to edge with the strip.
        let infoY = stripY - 24, stripLeft = timeline.frame.minX + TrimTimelineView.handleWidth
        let stripRight = timeline.frame.maxX - TrimTimelineView.handleWidth
        rangeLabel.frame = CGRect(x: stripLeft, y: infoY, width: max(0, (stripRight - stripLeft) / 2), height: 14)
        estimate.frame = CGRect(x: rangeLabel.frame.maxX, y: infoY, width: max(0, stripRight - rangeLabel.frame.maxX), height: 14)
        // Row 2: the format and its options on the left; the size and Export on the right.
        let rowY: CGFloat = 14, rowH: CGFloat = 28
        func place(_ v: NSView, x: CGFloat) -> CGFloat {
            let size = v.intrinsicContentSize
            v.frame = CGRect(x: x, y: rowY + ((rowH - size.height) / 2).rounded(), width: size.width, height: size.height)
            return x + size.width
        }
        var x = place(formatChoice, x: s)
        x += 24
        if format == .gif {
            x = place(fpsLabel, x: x) + 8
            x = place(fpsChoice, x: x) + 16
            x = place(widthLabel, x: x) + 8
            _ = place(widthChoice, x: x)
        } else {
            _ = place(muteBox, x: x)
        }
        let button = exportButton.intrinsicContentSize
        exportButton.frame = CGRect(x: w - s - button.width, y: rowY, width: button.width, height: button.height)
    }

    /// The video on the canvas colour, fitted with a margin.
    private final class PreviewView: NSView {
        let playerLayer = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds.insetBy(dx: 24, dy: 20)
            CATransaction.commit()
        }
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { layer?.backgroundColor = SLTheme.canvasBackground.cgColor }
    }

    /// The controls' bar: the title bar's colour, a hairline along its top.
    private final class BarView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            SLTheme.barBackground.setFill()
            bounds.fill()
            SLTheme.separator.setFill()
            NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        }
        override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    }
}

/// The filmstrip with the trim handles and the playhead. Dragging a handle moves that end of the
/// range; pressing or dragging anywhere else scrubs. Outside the range the strip is dimmed.
final class TrimTimelineView: NSView {
    static let height: CGFloat = 44
    static let overhang: CGFloat = 4
    static let handleWidth: CGFloat = 11
    static let thumbnailCount = 16
    static let radius: CGFloat = 6

    var duration: Double = 0 { didSet { needsDisplay = true } }
    var range = TrimRange(duration: 0) { didSet { needsDisplay = true; updateAccessibility() } }
    var playhead: Double = 0 { didSet { if playhead != oldValue { needsDisplay = true } } }
    var thumbnails: [CGImage?] = [] { didSet { needsDisplay = true } }
    var isEnabled = true
    var onRangeChange: ((TrimRange, Bool) -> Void)?
    var onScrub: ((Double) -> Void)?
    private enum Drag { case start, end, scrub }
    private var drag: Drag?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The strip itself, between the handles' outer edges (so a handle at either end stays inside the view).
    var strip: CGRect {
        CGRect(x: Self.handleWidth, y: Self.overhang, width: max(1, bounds.width - 2 * Self.handleWidth), height: Self.height)
    }

    func x(for t: Double) -> CGFloat { strip.minX + TrimRange.x(forTime: t, width: strip.width, duration: duration) }
    func time(at x: CGFloat) -> Double { TrimRange.time(atX: x - strip.minX, width: strip.width, duration: duration) }

    private func updateAccessibility() {
        setAccessibilityLabel("Trim range from \(TrimRootView.precise(range.start)) to \(TrimRootView.precise(range.end))")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let s = strip
        let clip = NSBezierPath(roundedRect: s, xRadius: Self.radius, yRadius: Self.radius)
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.25).setFill()
        s.fill()
        // Thumbnails tiled at their own aspect, each slot showing the frame nearest its middle.
        if let first = thumbnails.compactMap({ $0 }).first {
            let slotW = max(12, s.height * CGFloat(first.width) / CGFloat(max(1, first.height)))
            var x = s.minX
            while x < s.maxX {
                let mid = (x + slotW / 2 - s.minX) / s.width
                let i = min(thumbnails.count - 1, max(0, Int(mid * CGFloat(thumbnails.count))))
                ctx.interpolationQuality = .medium
                ctx.draw(thumbnails[i] ?? first, in: CGRect(x: x, y: s.minY, width: slotW, height: s.height))
                x += slotW
            }
        }
        // Outside the range: dimmed.
        let a = x(for: range.start), b = x(for: range.end)
        NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55).setFill()
        CGRect(x: s.minX, y: s.minY, width: a - s.minX, height: s.height).fill()
        CGRect(x: b, y: s.minY, width: s.maxX - b, height: s.height).fill()
        NSGraphicsContext.restoreGraphicsState()

        // The range: an accent frame with a handle at each end, rounded on its outer side.
        let accent = isEnabled ? SLTheme.accent : SLTheme.info
        accent.setFill()
        let border: CGFloat = 2
        CGRect(x: a, y: s.maxY - border, width: b - a, height: border).fill()
        CGRect(x: a, y: s.minY, width: b - a, height: border).fill()
        for (edge, left) in [(a, true), (b, false)] {
            let r = CGRect(x: left ? edge - Self.handleWidth : edge, y: s.minY, width: Self.handleWidth, height: s.height)
            let path = NSBezierPath()
            let rad = Self.radius
            if left {
                path.move(to: CGPoint(x: r.maxX, y: r.minY))
                path.appendArc(from: CGPoint(x: r.minX, y: r.minY), to: CGPoint(x: r.minX, y: r.maxY), radius: rad)
                path.appendArc(from: CGPoint(x: r.minX, y: r.maxY), to: CGPoint(x: r.maxX, y: r.maxY), radius: rad)
                path.line(to: CGPoint(x: r.maxX, y: r.maxY))
            } else {
                path.move(to: CGPoint(x: r.minX, y: r.maxY))
                path.appendArc(from: CGPoint(x: r.maxX, y: r.maxY), to: CGPoint(x: r.maxX, y: r.minY), radius: rad)
                path.appendArc(from: CGPoint(x: r.maxX, y: r.minY), to: CGPoint(x: r.minX, y: r.minY), radius: rad)
                path.line(to: CGPoint(x: r.minX, y: r.minY))
            }
            path.close()
            path.fill()
            // A grip: a short light line down the handle's middle.
            SLTheme.onAccent.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: CGRect(x: r.midX - 0.75, y: r.midY - 7, width: 1.5, height: 14), xRadius: 0.75, yRadius: 0.75).fill()
            accent.setFill()
        }

        // The playhead: a light line edged in dark, reaching a little past the strip.
        let px = x(for: playhead).rounded() + 0.5
        let line = CGRect(x: px - 1, y: 0, width: 2, height: bounds.height)
        NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35).setFill()
        NSBezierPath(roundedRect: line.insetBy(dx: -0.75, dy: 0), xRadius: 1.5, yRadius: 1.5).fill()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: line, xRadius: 1, yRadius: 1).fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, duration > 0 else { return }
        let p = convert(event.locationInWindow, from: nil)
        let a = x(for: range.start), b = x(for: range.end)
        // The handle nearer the press wins when they're close together.
        if p.x >= a - Self.handleWidth - 2, p.x <= a + 4, abs(p.x - a) <= abs(p.x - b) { drag = .start }
        else if p.x >= b - 4, p.x <= b + Self.handleWidth + 2 { drag = .end }
        else { drag = .scrub }
        mouseDragged(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, isEnabled else { return }
        let p = convert(event.locationInWindow, from: nil)
        switch drag {
        case .start:
            var r = range
            r.setStart(time(at: p.x))
            range = r
            onRangeChange?(r, true)
        case .end:
            var r = range
            r.setEnd(time(at: p.x))
            range = r
            onRangeChange?(r, false)
        case .scrub:
            onScrub?(time(at: p.x))
        }
    }

    override func mouseUp(with event: NSEvent) { drag = nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
}
