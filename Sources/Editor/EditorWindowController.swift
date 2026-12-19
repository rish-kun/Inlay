import AppKit
import Annotations
import Imaging
import Recognition
import SnaplineUI
import os

/// What the editor's Copy/Save/Save As/Pin buttons do; supplied by the app shell.
public struct EditorActions {
    /// Puts the image on the clipboard; it's composed and encoded off the main thread (see
    /// `exportSnapshot`). The returned task is true once it's ready to paste; nil: refused.
    public var copy: @MainActor (SharedPNG) -> Task<Bool, Never>?
    /// Save and Save As: the task is true once the file is written; nil when nothing was saved
    /// (Save As's panel dismissed, say).
    public var save: @MainActor (CGImage) -> Task<Bool, Never>?
    public var saveAs: @MainActor (CGImage) -> Task<Bool, Never>?
    public var pin: @MainActor (CGImage) -> Void
    /// Whether a Copy or Save of the image that worked closes the editor (Settings ▸ General),
    /// asked each time.
    public var closesAfterOutput: @MainActor () -> Bool
    /// File name (without extension) for drag-out, from the user's template.
    public var fileName: @MainActor () -> String
    /// Runs an area capture for Add Capture and hands back the image and its scale (nil if cancelled).
    public var addCapture: @MainActor (@escaping @MainActor ((CGImage, CGFloat)?) -> Void) -> Void
    /// Remembers a backdrop the user settled on, for the next editor.
    public var backdropChanged: @MainActor (Backdrop) -> Void
    /// Copies the text / QR code found in an image (Edit ▸ Copy Text).
    public var recognizeText: @MainActor (CGImage) -> Void
    /// File ▸ Previous / Next Capture (⌘[ / ⌘]) in this editor: `true` steps to the older one.
    public var stepHistory: @MainActor (EditorWindowController, Bool) -> Void

    public init(copy: @escaping @MainActor (SharedPNG) -> Task<Bool, Never>?, save: @escaping @MainActor (CGImage) -> Task<Bool, Never>?,
                saveAs: @escaping @MainActor (CGImage) -> Task<Bool, Never>?, pin: @escaping @MainActor (CGImage) -> Void,
                closesAfterOutput: @escaping @MainActor () -> Bool = { false },
                fileName: @escaping @MainActor () -> String = { "Inlay" },
                addCapture: @escaping @MainActor (@escaping @MainActor ((CGImage, CGFloat)?) -> Void) -> Void = { $0(nil) },
                backdropChanged: @escaping @MainActor (Backdrop) -> Void = { _ in },
                recognizeText: @escaping @MainActor (CGImage) -> Void = { _ in },
                stepHistory: @escaping @MainActor (EditorWindowController, Bool) -> Void = { _, _ in }) {
        self.copy = copy
        self.save = save
        self.saveAs = saveAs
        self.pin = pin
        self.closesAfterOutput = closesAfterOutput
        self.fileName = fileName
        self.addCapture = addCapture
        self.backdropChanged = backdropChanged
        self.recognizeText = recognizeText
        self.stepHistory = stepHistory
    }

    /// Save and Save As that don't say how they went (tests): the editor never closes after them.
    public init(copy: @escaping @MainActor (SharedPNG) -> Task<Bool, Never>?, save: @escaping @MainActor (CGImage) -> Void,
                saveAs: @escaping @MainActor (CGImage) -> Void, pin: @escaping @MainActor (CGImage) -> Void,
                fileName: @escaping @MainActor () -> String = { "Inlay" }) {
        self.init(copy: copy, save: { save($0); return nil }, saveAs: { saveAs($0); return nil }, pin: pin, fileName: fileName)
    }
}

/// The settings the editor follows, from the app's preferences.
public struct EditorPreferences: Sendable {
    /// Esc copies the image before closing.
    public var escCopies: Bool
    /// How Tab / Shift-Tab / C put colours on the clipboard.
    public var colorFormat: ColorFormat
    public var contrastMode: ContrastMode
    /// Colours are read in sRGB (else in the capture's own colour space).
    public var convertToSRGB: Bool
    /// The backdrop the Backdrop tool starts with (the last one used).
    public var lastBackdrop: Backdrop?
    /// What the canvas shows past the image, on screen and in every export.
    public var extendedCanvas: ExtendedCanvas
    /// What Redact Sensitive Info looks for and how it hides it (Settings ▸ Privacy).
    public var redaction: RedactionPreferences

    public init(escCopies: Bool = true, colorFormat: ColorFormat = .hex, contrastMode: ContrastMode = .wcag, convertToSRGB: Bool = true,
                lastBackdrop: Backdrop? = nil, extendedCanvas: ExtendedCanvas = .imageBackground, redaction: RedactionPreferences = RedactionPreferences()) {
        self.redaction = redaction
        self.escCopies = escCopies
        self.colorFormat = colorFormat
        self.contrastMode = contrastMode
        self.convertToSRGB = convertToSRGB
        self.lastBackdrop = lastBackdrop
        self.extendedCanvas = extendedCanvas
    }
}

/// Shottr-style editor: toolbar on top, canvas, the tool's options floating over the canvas's top right.
@MainActor
public final class EditorWindowController: NSWindowController, NSWindowDelegate {
    public internal(set) var editorDocument: EditorDocument
    public var currentTool: Tool = .crop { didSet { toolChanged() } }
    /// The options shown: the current tool's (`style(for:)`), or the selected annotation's. Changing
    /// it restyles the selection and becomes the user's choice for that kind of annotation.
    public var currentStyle: AnnotationStyle = ToolStyleMemory.shared?.choices.style ?? .default { didSet { styleChosen() } }
    public var onClose: (() -> Void)?
    /// The app the capture came from (per-app styles: `EditorWindowController+Style`); nil for a file or the clipboard.
    public var sourceApp: SourceApp?
    /// The document left the editor as a finished picture (copied, saved, pinned, dragged out):
    /// the app shell learns its style from it.
    public var onFinish: (() -> Void)?
    /// `show` has sized and placed the window once.
    public private(set) var hasBeenShown = false
    /// The window has closed (`windowWillClose` ran).
    private(set) var hasClosed = false
    /// The highlighter keeps its own colour, from its own palette.
    public var highlighterColor: RGBAColor {
        get { chosen.highlighterColor }
        set { chosen.highlighterColor = newValue }
    }
    /// Where the options the user chose are kept for every editor (`ToolStyleMemory`); without one,
    /// this editor keeps its own.
    var styleMemory = ToolStyleMemory.shared
    private var localChoices = ToolStyleMemory.Choices()
    private var chosen: ToolStyleMemory.Choices {
        get { styleMemory?.choices ?? localChoices }
        set {
            localChoices = newValue
            styleMemory?.choices = newValue
        }
    }

    public private(set) var baseImage: CGImage
    /// Rotate or Rasterize replaced the image the editor opened with.
    public private(set) var baseImageChanged = false
    /// Where the base image is busy, for placing callout lenses (built on the first callout; see `calloutMap`).
    var calloutMapCache: (image: ObjectIdentifier, map: DetailMap)?
    /// The ⌥-scroll zooming a magnifier: which, when its last event came, and whether it has made
    /// its undo step yet (later events fold into that step).
    var calloutZoomGesture: (id: UUID, last: TimeInterval, stepped: Bool)?
    let scale: CGFloat
    /// Pasted images and added captures, for this editor's lifetime.
    let assets = ImageAssets()
    /// Settable from the editor module (the CLI sets a document's extended-canvas fill).
    var preferences: EditorPreferences
    var escCopies: Bool { preferences.escCopies }
    let actions: EditorActions
    let canvas: CanvasView
    let scrollView = NSScrollView()
    /// The options panel and its two kinds of options are built the first time they're needed
    /// (most editors never show the backdrop's, and Select & Crop, the starting tool, shows
    /// none); until then they count as hidden.
    private(set) var builtOptionsPanel: OptionsPanel?
    private(set) var builtOptionsBar: OptionsBar?
    private var builtBackdropBar: BackdropBar?
    /// The Effects tool's options and the renderer behind the canvas's effected picture
    /// (`EditorWindowController+Effects`), built the first time there are effects to show.
    var builtEffectsBar: EffectsBar?
    var builtEffectsPipeline: EffectsPipeline?
    /// Redact Sensitive Info's state (`EditorWindowController+Redact`), made on first use.
    var redactionStore: RedactionState?
    /// Whether the options panel is folded: one choice for every editor, for the app's session
    /// (each editor takes it up when it becomes key or changes tool).
    static var optionsPanelCollapsed = false
    /// The ruler's and spotlight's keys were shown in a toast this session (once each).
    static var toolHintsShown: Set<Tool> = []
    /// The top reserve to set once the gesture in progress ends (it never changes during one).
    private var pendingTopReserve: CGFloat?
    /// The user sized the window by hand: it no longer follows the document's size (a canvas
    /// growing or shrinking, a crop, a backdrop) until View ▸ Fit or 100% (⌘1, ⌘0).
    var userResized = false
    /// The user zoomed (⌘+, ⌘−, a pinch): a re-fitted window keeps their zoom.
    var userZoomed = false
    /// The canvas size (points at 100%) the window was last fitted to; the document's size
    /// changing from it re-fits the window (`fitWindowToDocument`).
    var fittedCanvasSize = CGSize.zero
    /// While a re-fit animates: where on screen the canvas's top-left corner stays.
    var fitAnchor: CGPoint?
    /// Where image pixel (0, 0) was on screen when the change under way began (a drag, text, an
    /// edit): the re-fit puts it back there, though the canvas, outgrowing the window mid-drag,
    /// had to shift.
    var imageAnchor: CGPoint?
    /// Counts re-fits, so an animation's end that a newer re-fit overtook does nothing.
    var fitGeneration = 0
    /// A re-fit's frame animation is under way.
    var fitInFlight = false
    /// The pill over the canvas, once built (`EditorWindowController+HUD`).
    var builtHUD: CanvasHUD?
    /// The picture fill (`EditorWindowController+Backdrop`) the canvas has loaded, and the one loading.
    var pictureShown: String?
    var pictureLoad: PictureLoad?
    /// Pictures that couldn't be read: not tried again.
    var picturesUnavailable: Set<String> = []
    /// The background the shown picture is of, and a slider step waiting for the load under way.
    var pictureShownFill: Backdrop.Fill?
    var pendingPicturePreview: Backdrop?
    /// The Unsplash sheet while it's open.
    var unsplashBrowser: AnyObject?
    /// What Auto-balance's margins were last measured from.
    var balanceKey: BalanceKey?
    let topBar = EditorToolbar()
    var hoverColor: RGBA8?
    /// The last image point under the pointer (for Shift-Tab's darkest-colour pick).
    var hoverPoint: CGPoint?
    // Ruler state (see EditorWindowController+Ruler.swift).
    var rulerAxis: RulerAxis = .horizontal
    /// The probed pixel: follows the pointer, nudged by the arrow keys.
    var rulerProbe: CGPoint?
    /// Shown by holding 1 or 2 with another tool.
    var rulerTemporary = false
    var rulerInPoints = false
    let rulerID = UUID()
    private(set) var gesture: ToolController?
    /// A drag is under way.
    var hasGesture: Bool { gesture != nil }
    var selectedID: UUID?
    var pendingCrop: CGRect?
    private(set) var textEditor: TextEditingController?
    private var suppressRestyle = false
    /// Whether a crop was pending when the current click began (a click then just clears it).
    private var hadPendingCrop = false
    /// A Text-tool press on a text annotation: dragged, it moves; released where it was pressed, it's edited.
    private var textToEditOnClick: Annotation?
    /// A single click that landed on text, and the annotations there were before it: a double-click
    /// there edits the text, taking back what the first click placed over it.
    private var firstClickOnText: (text: UUID, before: Set<UUID>)?
    /// Text committed by a click or Esc stays selected (drag it, resize it, delete it); a tool change doesn't select it.
    private var selectsFinishedText = true
    /// Edges snap within 6 pt.
    private var snapRadius: Int { Int((6 * scale).rounded()) }

    /// The pending crop's edges within 5 screen points of image point `p`, at the current zoom.
    func cropEdges(of r: CGRect, at p: CGPoint) -> CropEdges {
        CropEdges.hit(r, at: p, tolerance: 5 * scale / max(scrollView.magnification, 0.01))
    }

    /// A release that moved edges onto edges in the image: one haptic tap as they land (`SnapRelease`
    /// tells a real snap from the snapper rounding to whole pixels).
    private func tapIfSnapped(_ drawn: CGRect, _ snapped: CGRect) {
        if SnapRelease.moved(drawn: drawn, snapped: snapped) { SLHaptics.snap() }
    }

    /// Shapes whose box snaps to edges in the image when drawn.
    static func snappingShapes(_ s: Shape) -> Bool {
        switch s {
        case .rect, .oval, .highlight, .spotlight, .conceal: true
        default: false
        }
    }
    /// What each blur's current patch was computed from (annotation + stack below).
    private var concealKeys: [UUID: Int] = [:]
    private static let concealQueue = DispatchQueue(label: "dev.snapline.conceal", qos: .userInitiated)
    private let openedAt = ContinuousClock.now
    private static let perfLog = Logger(subsystem: "dev.snapline.Snapline", category: "perf")
    /// Editors on screen; the app is a regular (Dock) app while there are any.
    private static var openCount = 0
    /// This editor counts in `openCount`: it was shown and hasn't closed or been hidden by the CLI
    /// since. A hidden CLI document never counts, so closing one can't take the Dock icon from
    /// an editor the human has open.
    private var countedOpen = false
    /// The pinch-zoom observer's token, removed when the window closes.
    private var magnifyObserver: NSObjectProtocol?
    /// Where ⌘C puts a selected annotation and ⌘V looks for one (a private one in tests).
    var annotationPasteboard = NSPasteboard.general
    /// The copy last pasted and how many times: each paste of one copy lands further on.
    var pasteRun: (copy: UUID?, count: Int) = (nil, 0)

    public convenience init(image: CGImage, scale: CGFloat, escCopies: Bool, actions: EditorActions) {
        self.init(image: image, scale: scale, preferences: EditorPreferences(escCopies: escCopies), actions: actions)
    }

    public init(image: CGImage, scale: CGFloat, preferences: EditorPreferences, actions: EditorActions) {
        baseImage = image
        self.scale = scale
        self.preferences = preferences
        self.actions = actions
        editorDocument = EditorDocument(imageSize: CGSize(width: image.width, height: image.height), scale: scale)
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("  init: stored properties (toolbar, bars) built")
        #endif
        canvas = CanvasView(image: image, scale: scale, assets: assets)
        canvas.extended = preferences.extendedCanvas
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("  init: canvas built")
        #endif

        // Created with the kit title bar's style (see `SLTitleBar.install`) rather than changed to it
        // afterwards: changing a built window's style mask rebuilds its frame view (~11 ms). Deferred:
        // the window server's window is made once, at its real size, when the editor is shown.
        // Made at the minimum size, which its content's constraints allow, so a layout pass before
        // `show()` never moves it.
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: EditorWindowSizing.minSize), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        // No zoom-in animation: the editor should be there the moment the selection ends.
        window.animationBehavior = .none
        super.init(window: window)
        window.delegate = self
        // As narrow as the toolbar's core tools, "…" and size and zoom readout allow (it moves the
        // rest into its overflow); fixed, so the window never resizes itself as the zoom changes.
        window.minSize = CGSize(width: max(EditorWindowSizing.minSize.width, topBar.minimumWidth), height: EditorWindowSizing.minSize.height)
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("  init: window built")
        #endif
        buildLayout(in: window)
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("  init: layout built")
        #endif
        wire()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Layout

    private func buildLayout(in window: NSWindow) {
        let clip = CenteringClipView()
        clip.documentCursor = .crosshair   // the empty canvas around the image takes drawing too
        scrollView.contentView = clip
        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.allowsMagnification = true
        scrollView.minMagnification = 0.1
        scrollView.maxMagnification = 16
        scrollView.backgroundColor = SLTheme.canvasBackground
        scrollView.drawsBackground = true

        let content = EditorContentView()
        content.onLayout = { [weak self] in self?.placeOptionsPanel() }
        window.contentView = content
        let bar = topBar.install(in: window)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        topBar.select(currentTool)
        updateOptionsBarVisibility()
    }

    /// The floating options panel, built (hidden) on first use, over the canvas.
    var optionsPanel: OptionsPanel {
        if let p = builtOptionsPanel { return p }
        let p = OptionsPanel()
        p.isHidden = true
        p.syncFolded(Self.optionsPanelCollapsed)
        p.onToggle = { [weak self] folded in
            Self.optionsPanelCollapsed = folded
            self?.placeOptionsPanel()
        }
        p.scrollTarget = scrollView
        window?.contentView?.addSubview(p, positioned: .above, relativeTo: scrollView)
        builtOptionsPanel = p
        return p
    }

    /// The options, built (hidden, set up for the current tool) on first use.
    var optionsBar: OptionsBar {
        if let b = builtOptionsBar { return b }
        let b = OptionsBar()
        b.isHidden = true
        b.onStyleChange = { [weak self] style in self?.optionsChanged(style) }
        b.onRulerUnits = { [weak self] points in self?.setRulerUnits(points: points) }
        b.onRedact = { [weak self] in self?.redactSensitiveInfo(nil) }
        b.onResize = { [weak self] in self?.placeOptionsPanel() }
        b.configure(tool: currentTool, style: style(for: currentTool))
        b.rulerUnits.selectedIndex = rulerInPoints ? 1 : 0
        builtOptionsBar = b
        return b
    }

    /// The Backdrop tool's options, built (hidden, showing the current backdrop) on first use.
    var backdropBar: BackdropBar {
        if let b = builtBackdropBar { return b }
        let b = BackdropBar()
        b.isHidden = true
        b.onChange = { [weak self] backdrop, final in self?.backdropEdited(backdrop, final: final) }
        b.onRemove = { [weak self] in self?.removeBackdrop() }
        b.onHeightChange = { [weak self] in self?.placeOptionsPanel() }
        b.onChooseImage = { [weak self] in self?.chooseBackdropImage() }
        b.onChooseUnsplash = { [weak self] in self?.openUnsplash() }
        b.onDropImage = { [weak self] url in self?.useBackdropPhoto(at: url) }
        if let backdrop = editorDocument.backdrop { b.configure(backdrop) }
        builtBackdropBar = b
        return b
    }

    /// Shottr shows the options only for drawing tools or while a shape is selected; the
    /// Backdrop tool shows its own while there is a backdrop.
    private func updateOptionsBarVisibility() {
        // Text being edited shows its options even under Backdrop or Effects.
        let backdropMode = textEditor == nil && currentTool == .backdrop && editorDocument.backdrop != nil
        let effectsMode = textEditor == nil && currentTool == .effects
        // A selection shows its options, if it has any (a pasted image has none); so does text being edited.
        let selectionHasOptions = selected.map { Tool(drawing: $0.shape) != .crop } ?? false
        let show = !backdropMode && !effectsMode && (currentTool.showsOptions || selectionHasOptions || textEditor != nil)
        let content: OptionsPanelContent? = backdropMode ? backdropBar : effectsMode ? effectsBar : show ? optionsBar : nil
        if let content {
            optionsPanel.syncFolded(Self.optionsPanelCollapsed)
            optionsPanel.show(content, icon: backdropMode ? Tool.backdrop.icon : effectsMode ? Tool.effects.icon : optionsBar.tool.icon)
            optionsPanel.isHidden = false
            placeOptionsPanel()
        } else {
            builtOptionsBar?.isHidden = true
            builtBackdropBar?.isHidden = true
            builtEffectsBar?.isHidden = true
            builtOptionsPanel?.isHidden = true
            setTopReserve(0)
        }
    }

    var clipView: CenteringClipView? { scrollView.contentView as? CenteringClipView }

    /// Pins the showing options panel to the canvas's top right, laid out for its width. Only the
    /// Backdrop's (open) panel keeps the image below it, when there is room: the drawing tools'
    /// float over the image, which so never moves when a shape is selected or the tool changes.
    func placeOptionsPanel() {
        guard let p = builtOptionsPanel, !p.isHidden else { return }
        let canvas = scrollView.frame
        // The Effects' panel keeps the image clear too: the point of it is watching the picture change.
        let backdrop = p.content === builtBackdropBar || (p.content != nil && p.content === builtEffectsBar)
        p.place(in: canvas, imageHeight: min(self.canvas.bounds.height * scrollView.magnification, canvas.height), floats: !backdrop)
        setTopReserve(backdrop && !p.collapsed && canvas.height > 0 ? canvas.maxY - p.frame.minY + OptionsPanel.inset : 0)
    }

    /// Sets the room the image keeps clear of at the canvas's top, once no gesture is in progress.
    private func setTopReserve(_ reserve: CGFloat) {
        guard gesture == nil else { pendingTopReserve = reserve; return }
        pendingTopReserve = nil
        clipView?.topReserve = reserve
    }

    /// A gesture ended: the reserve it held back applies now.
    private func gestureEnded() {
        imageAnchor = nil
        if let r = pendingTopReserve { setTopReserve(r) }
    }

    /// Folds or opens the options panel (View ▸ Hide/Show Tool Options, ⌥⌘O), as its "‹" and tab do.
    @objc func toggleToolOptions(_ sender: Any?) {
        guard let p = builtOptionsPanel, !p.isHidden else { return }
        p.toggleFromUser()
    }

    /// The ruler's and spotlight's keys, once a session, the first time either tool is chosen
    /// (they're in the panel's tooltips too).
    private func showToolHintOnce() {
        let hint: String? = switch currentTool {
        case .ruler: "Ruler: 1, 2 turn it · arrows move it · click imprints"
        case .spotlight: "Spotlight: 1–9 set the darkness"
        default: nil
        }
        guard let hint, window?.isVisible == true, !Self.toolHintsShown.contains(currentTool) else { return }
        Self.toolHintsShown.insert(currentTool)
        Toast.show(hint, kind: .info)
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
        topBar.onAddCapture = { [weak self] in self?.addCaptureFromScreen() }
        topBar.onPasteImage = { [weak self] in self?.pasteImage(nil) }
        canvas.onHover = { [weak self] p in self?.hover(p) }
        canvas.onKey = { [weak self] e in self?.handleKey(e) ?? false }
        canvas.onKeyUp = { [weak self] e in self?.handleKeyUp(e) }
        canvas.onMouse = { [weak self] m in self?.handleMouse(m) }
        canvas.onOptionScroll = { [weak self] e in
            self?.zoomSelectedMagnifier(delta: e.scrollingDeltaY, precise: e.hasPreciseScrollingDeltas, phase: e.phase,
                                        momentum: e.momentumPhase, time: e.timestamp) ?? false
        }
        canvas.autoscrollsDrag = { [weak self] in self?.gesture?.cropping == true }
        topBar.dragHandle.onDragStart = { [weak self] event in
            guard let self, pictureReadyForExport() else { return }
            // Redacting first (Settings ▸ Privacy): an image already read only has what a widened
            // crop now shows hidden; one not read yet drops once it has been, and nothing if it can't be.
            let content = dragOutContent()
            guard let img = exportImage() else { return }
            onFinish?()
            DragOutSession.begin(image: img, fileName: actions.fileName(), from: topBar.dragHandle, event: event, content: content)
        }
        magnifyObserver = NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: scrollView,
                                                                 queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.userZoomed = true   // a pinch: a re-fitted window keeps it
                self?.magnificationChanged()
                self?.showZoomHUD()
            }
        }
    }

    /// Notification observers currently installed (for tests).
    var installedObservers: Int { magnifyObserver == nil ? 0 : 1 }

    /// Removes the pinch observer; the window is closing (or the editor going away unshown).
    private func removeObservers() {
        if let magnifyObserver { NotificationCenter.default.removeObserver(magnifyObserver) }
        magnifyObserver = nil
    }

    isolated deinit { removeObservers() }

    /// Opens the window hugging the image at 100% (scaled to fit when it doesn't), centred on
    /// the screen under the cursor; see `EditorWindowSizing`. A restored capture passes the frame
    /// its window last had, used while it still lies on a screen.
    public func show(restoringFrame saved: CGRect? = nil) {
        guard let window else { return }
        hasBeenShown = true
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let chrome = SLTheme.titleBarHeight
        updateInfo()
        // At least as wide as the toolbar needs to show this image's size beside the zoom.
        let minSize = CGSize(width: max(window.minSize.width, topBar.compactWidth), height: window.minSize.height)
        var layout = EditorWindowSizing.layout(imageSize: canvas.bounds.size, chromeHeight: chrome, visibleFrame: visible, minSize: minSize)
        if let frame = saved.flatMap({ EditorWindowSizing.restored($0, minSize: minSize, visibleFrames: NSScreen.screens.map(\.visibleFrame)) }) {
            userResized = frame.size != layout.frame.size
            layout = .init(frame: frame, magnification: EditorWindowSizing.zoomToShow(canvas.bounds.size, width: frame.width,
                                                                                      maxHeight: frame.height, chromeHeight: chrome))
        }
        window.setFrame(layout.frame, display: false)
        topBar.fit(width: layout.frame.width)
        scrollView.magnification = layout.magnification
        magnificationChanged()
        fittedCanvasSize = canvas.bounds.size

        countOpen()
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("editor sized")
        #endif
        NSApp.setActivationPolicy(.regular)
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("activation policy set")
        #endif
        showWindow(nil)
        #if SNAPLINE_SELFTEST
        FlowTrace.mark("showWindow returned")
        #endif
        window.makeFirstResponder(canvas)
        Task { @MainActor [weak self] in self?.prefetchSensitiveReading() }
        // A tall image (a scrolling capture) opens fitted to its width, at its top.
        if let clip = clipView, canvas.frame.height > clip.bounds.height { scrollToTop() }
        NSApp.activate()
        let opened = openedAt
        DispatchQueue.main.async {
            let d = ContinuousClock.now - opened
            let ms = Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
            Self.perfLog.notice("editor-open-ms=\(ms, format: .fixed(precision: 1), privacy: .public)")
        }
    }

    public func windowDidResize(_ notification: Notification) {
        guard let window else { return }
        topBar.fit(width: window.frame.width)
        // A re-fit under way keeps the canvas where it was on screen, frame by frame.
        if fitAnchor != nil { pinCanvasToFitAnchor(); return }
        // The image kept its place while the canvas grew; with nothing past the crop any more, a
        // resize centres it again.
        if canvas.canvasRect == editorDocument.cropRect.integral { clipView?.releaseHold() }
    }

    /// The user sized the window: it's theirs now, so a backdrop going on or off keeps its height.
    public func windowWillStartLiveResize(_ notification: Notification) {
        // An animated re-fit counts as a live resize too; only the user's own sizing is theirs.
        guard !fitInFlight else { return }
        userResized = true
    }

    #if SNAPLINE_SELFTEST
    /// Zoom, toolbar and options panel state, for the UX report.
    public var uxSummary: String {
        let v = visibleImageRect
        var panel = "none"
        if let p = builtOptionsPanel, !p.isHidden {
            let canvas = scrollView.frame
            let f = p.frame
            panel = String(format: "%.0fx%.0f right-gap=%.0f top-gap=%.0f covers=%.0f%%%@", f.width, f.height, canvas.maxX - f.maxX,
                           canvas.maxY - f.maxY, 100 * f.width * f.height / max(1, canvas.width * canvas.height),
                           p.autoFolded ? " auto-folded" : p.collapsed ? " folded" : "")
            panel += String(format: " reserve=%.0f", clipView?.topReserve ?? 0)
            if !canvas.insetBy(dx: -0.5, dy: -0.5).contains(f) { panel += " OUTSIDE-canvas" }
            if !p.collapsed, let b = builtBackdropBar, !b.isHidden {
                panel += String(format: " backdrop rows=%d sliders=%@ values=%@ clips=%@", b.rows, b.collapsed ? "picker" : "all",
                                b.valueLabels.filter { !$0.isHidden }.map(\.text).joined(separator: ","), b.clipsControls ? "YES" : "no")
            } else if !p.collapsed, let b = builtOptionsBar, !b.isHidden {
                panel += String(format: " options rows=%d clips=%@", b.rows, b.clipsControls ? "YES" : "no")
                if !b.concealMode.isHidden { panel += " blur-modes=\(b.concealMode.showsTitles ? "words" : "icons")" }
            }
        }
        return String(format: "zoom=%.3f tools-inline=%d tools-overflow=%d readouts=%@ pitch=%.0f min=%.0fx%.0f visible-image=(%.0f,%.0f %.0fx%.0f) panel=%@",
                      scrollView.magnification, topBar.inlineCount, topBar.overflowCount, topBar.readoutSummary, topBar.metrics.pitch,
                      window?.minSize.width ?? 0, window?.minSize.height ?? 0, v.minX, v.minY, v.width, v.height, panel)
    }

    /// The showing options panel's frame in the window (nil: none), for the UX snapshots.
    public var optionsPanelFrameForSelfTest: CGRect? {
        guard let p = builtOptionsPanel, !p.isHidden else { return nil }
        window?.contentView?.layoutSubtreeIfNeeded()
        return p.frame
    }

    /// Folds or opens the options panel, as its "‹" and tab do, for the UX snapshots.
    public func foldOptionsForSelfTest(_ fold: Bool) { optionsPanel.setCollapsed(fold) }

    /// Presses Blur's "…" segment (its pixelate menu opens), for the UX snapshots.
    public func pressConcealMoreForSelfTest() { optionsBar.concealMode.press(at: OptionsBar.concealModes.count) }

    /// Selects the topmost annotation at image point `p` as a click with Select & Crop would, for the UX report.
    public func clickForSelfTest(at p: CGPoint) {
        canvas.onMouse?(.down(p, shift: false, clicks: 1))
        canvas.onMouse?(.up(p, command: true))
    }

    /// The backdrop bar's rows (0 before it's built), for the UX report.
    public var backdropRowsForSelfTest: Int { builtBackdropBar?.rows ?? 0 }

    /// Zooms as ⌘+ does, to `m`, for the UX snapshots.
    public func zoomForSelfTest(_ m: CGFloat) { userZoomed = true; setZoom(m) }

    /// Presses the toolbar's "…" button, for the UX snapshots.
    public func pressToolOverflow() { topBar.tools.press(at: topBar.inlineCount) }

    /// Selects `a` (its handles show), for the UX snapshots.
    public func selectForSelfTest(_ a: Annotation) { select(a) }

    /// Selects `r` in Select & Crop and presses Delete (object removal), for the UX snapshots.
    public func removeAreaForSelfTest(_ r: CGRect) {
        currentTool = .crop
        setPendingCrop(r)
        delete(nil)
    }

    /// Selects `a`, copies it and pastes it `times` times, through a private pasteboard (never
    /// the user's clipboard), for the UX snapshots.
    public func copyPasteForSelfTest(_ a: Annotation, times: Int) async {
        let pb = NSPasteboard(name: NSPasteboard.Name("dev.snapline.uxshots.\(UUID().uuidString)"))
        annotationPasteboard = pb
        select(a)
        let written = copyAnnotation(a)
        for _ in 0..<times { paste(nil) }
        await written?.value
        pb.releaseGlobally()
    }

    /// Image ▸ Rotate, for the UX snapshots.
    public func rotateForSelfTest(clockwise: Bool) { rotate(clockwise: clockwise) }

    /// Drags with `tool` from `a` to `b` (image pixels; past the image too) through the canvas's
    /// mouse input, as the pointer would, without snapping, for the UX snapshots.
    public func dragForSelfTest(tool: Tool, from a: CGPoint, to b: CGPoint) {
        currentTool = tool
        canvas.onMouse?(.down(a, shift: false, clicks: 1))
        canvas.onMouse?(.dragged(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), shift: false))
        canvas.onMouse?(.dragged(b, shift: false))
        canvas.onMouse?(.up(b, command: true))
    }

    /// Clicks with the Text tool at `p` (image pixels; past the image too) and types `text`, leaving
    /// the entry open, for the UX snapshots.
    public func typeTextForSelfTest(at p: CGPoint, _ text: String) {
        currentTool = .text
        canvas.onMouse?(.down(p, shift: false, clicks: 1))
        textEditor?.textView.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// Whether text is being typed, for the UX report.
    public var isTypingTextForSelfTest: Bool { textEditor != nil }

    /// The canvas as shown (live while text is typed), for the UX report.
    public var canvasRectForSelfTest: CGRect { canvas.canvasRect }

    /// Image ▸ Rasterize, for the UX snapshots.
    public func rasterizeForSelfTest() { rasterize(nil) }

    /// The checkerboard's square on screen (points) and its offset from the image's corner in squares, for the UX report.
    public var checkerSummaryForSelfTest: String {
        guard let g = canvas.checkerGrid else { return "checker=none" }
        let o = canvas.viewPoint(fromImage: .zero)
        return String(format: "checker-square=%.2fpt-on-screen anchor-offset=(%.2f,%.2f)squares", g.side * scrollView.magnification,
                      (o.x - g.corner.x) / g.side, (o.y - g.corner.y) / g.side)
    }

    /// Switches what the canvas shows past the image (on screen and in exports), for the UX snapshots.
    public func setExtendedCanvasForSelfTest(_ e: ExtendedCanvas) {
        preferences.extendedCanvas = e
        canvas.extended = e
    }

    /// What fills the extended canvas, region by region, for the UX report.
    public var fillSummaryForSelfTest: String {
        let regions = canvas.fillRegions
        guard !regions.isEmpty else { return "fill=none checker=\(canvas.showsChecker ? "shown" : "hidden")" }
        return "fill=" + regions.map { r in
            String(format: "%.0fx%.0f@(%.0f,%.0f)#%02X%02X%02X", r.rect.width, r.rect.height, r.rect.minX, r.rect.minY, r.color.r, r.color.g, r.color.b)
        }.joined(separator: ",") + " checker=\(canvas.showsChecker ? "shown" : "hidden")"
    }

    /// Image pixel (0, 0)'s place in the window, for the UX report (it stays put as the canvas grows).
    public var imageOriginInWindowForSelfTest: CGPoint { canvas.convert(canvas.viewPoint(fromImage: .zero), to: nil) }

    /// Moves the open overflow menu's highlight as the ↓ key does, for the UX snapshots.
    public func highlightNextOverflowRow() { topBar.overflowMenu?.moveHighlight(1) }

    /// The canvas's visible rect in image points (top-left origin), for the UX report.
    public var visibleImageRect: CGRect {
        let v = scrollView.contentView.bounds.intersection(canvas.bounds)
        return CGRect(x: v.minX, y: canvas.bounds.maxY - v.maxY, width: v.width, height: v.height).integral
    }
    #endif

    /// Another editor may have folded or opened the options: this one follows.
    public func windowDidBecomeKey(_ notification: Notification) {
        // Another editor may have changed the remembered options meanwhile: show (and start from) them.
        if selectedID == nil, textEditor == nil, currentStyle != toolStyle(currentTool) {
            suppressRestyle = true
            currentStyle = toolStyle(currentTool)
            suppressRestyle = false
            builtOptionsBar?.configure(tool: currentTool, style: style(for: currentTool))
        }
        guard let p = builtOptionsPanel, p.folded != Self.optionsPanelCollapsed else { return }
        p.syncFolded(Self.optionsPanelCollapsed)
        placeOptionsPanel()
    }

    public func windowDidResignKey(_ notification: Notification) {
        // A key-up can be lost while another window is key; don't leave a ruler stuck on.
        if rulerTemporary { rulerTemporary = false; updateRuler() }
    }

    /// The editor is on screen: counts towards keeping the app a regular app.
    func countOpen() {
        guard !countedOpen else { return }
        countedOpen = true
        Self.openCount += 1
    }

    /// The editor left the screen (closed, or hidden by the CLI): the last one makes the app an
    /// accessory app again.
    func uncountOpen() {
        guard countedOpen else { return }
        countedOpen = false
        Self.openCount -= 1
        if Self.openCount <= 0 {
            Self.openCount = 0
            NSApp.setActivationPolicy(.accessory)
        }
    }

    public func windowWillClose(_ notification: Notification) {
        hasClosed = true
        redactionStore?.cancelReading()
        uncountOpen()
        onClose?()
        removeObservers()
        // Closing an editor frees tens of MB; hand the now-empty malloc pages back to
        // the system so the idle footprint actually returns to idle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    // MARK: - Document

    public func apply(_ op: EditOp) {
        if case .rotate(let clockwise) = op, !turnPixels(clockwise: clockwise) { return }
        editorDocument.apply(op)
        documentChanged(refit: !op.isRotate)
        if case .rotate = op { fitWindowToTurnedImage() }
    }

    /// The document changed: the canvas, options and readouts follow, and the window re-fits to a
    /// new size (`refit`; a turn re-fits about the window's centre instead).
    func documentChanged(refit: Bool = true) {
        if imageAnchor == nil { imageAnchor = imageOriginOnScreen() }
        defer { imageAnchor = nil }
        refreshBackdropBalance()
        keepingImagePlace { canvas.sync(with: editorDocument) }
        refreshEffects()
        if let b = editorDocument.backdrop {
            builtBackdropBar?.configure(b)
            loadPictureIfNeeded(for: b)
        }
        updateOptionsBarVisibility()
        refreshPatches()
        if let id = selectedID, !editorDocument.annotations.contains(where: { $0.id == id }) { select(nil) }
        refreshSelection()
        updateInfo()
        refreshRedactionReview()
        if refit { fitWindowToDocument() }
    }

    /// Brings back a document kept with a capture (Restore Previous Capture), with the images
    /// its annotations show; before `show()`. A document for another image size is ignored.
    public func restore(_ snapshot: EditorDocument.Snapshot, images: [UUID: CGImage]) {
        guard snapshot.imageSize == editorDocument.imageSize, snapshot.scale == scale else { return }
        for (id, image) in images { assets.insert(image, id: id) }
        editorDocument = EditorDocument(restoring: snapshot)
        documentChanged()
    }

    /// What Restore Previous Capture keeps of this editor: the document (text being typed
    /// included) and the images its annotations show.
    public func historyState() -> (document: EditorDocument.Snapshot, images: [UUID: CGImage]) {
        finishTextEditing()
        var images: [UUID: CGImage] = [:]
        for a in editorDocument.annotations {
            if case .image(let id, _) = a.shape, let img = assets[id] { images[id] = img }
        }
        return (editorDocument.snapshot, images)
    }

    @objc func previousCapture(_ sender: Any?) { actions.stepHistory(self, true) }
    @objc func nextCapture(_ sender: Any?) { actions.stepHistory(self, false) }

    /// The final image: crop plus annotations, at native pixels. The one export boundary (Copy,
    /// Save, Save As, Pin, Copy Text, Esc-copy, drag-out): text still being typed is committed
    /// first, so the image holds what the user sees.
    /// A picture backdrop still loading is waited for (briefly): nil, with a toast, if it isn't ready.
    public func exportImage() -> CGImage? {
        finishTextEditing()
        guard pictureReadyForExport(), case .ready(let wallpaper) = exportPicture() else { return nil }
        return Exporter.render(base: baseImage, document: editorDocument, scale: scale, assets: assets, wallpaper: wallpaper,
                               extended: preferences.extendedCanvas, edges: edgeFill, effected: effectsPicture)
    }

    /// The image background past the crop, as the canvas shows it (nil when transparent).
    var edgeFill: EdgeFill? {
        preferences.extendedCanvas == .imageBackground ? canvas.edgeFill(for: editorDocument.shownRect) : nil
    }

    private func toolChanged() {
        selectsFinishedText = false
        finishTextEditing()
        selectsFinishedText = true
        if currentTool == .backdrop, editorDocument.backdrop == nil {
            apply(.backdrop(old: nil, new: preferences.lastBackdrop ?? .default))
            showWholeImage()
        }
        if currentTool != .crop { setPendingCrop(nil) }
        topBar.select(currentTool)
        // A drawing tool starts from its own options, so a selection of another kind is let go
        // (Select & Crop keeps it, to move or resize).
        if let a = selected, currentTool == .crop || Tool(drawing: a.shape) == currentTool {
            select(a)
        } else {
            select(nil)
        }
        builtOptionsBar?.rulerUnits.selectedIndex = rulerInPoints ? 1 : 0
        updateOptionsBarVisibility()
        updateRuler()
        showToolHintOnce()
    }

    /// The style a new annotation from `tool` gets: the options last chosen, with the tool's own size
    /// (an arrow's thickness and a text's size are kept apart) and the highlighter's own colour.
    func style(for tool: Tool) -> AnnotationStyle {
        var s = toolStyle(tool)
        if tool == .highlighter { s.color = highlighterColor }
        return s
    }

    /// `style(for:)` without the highlighter's colour (the shared options, as `currentStyle` holds them).
    private func toolStyle(_ tool: Tool) -> AnnotationStyle {
        let c = chosen
        var s = c.style
        s.sizeStep = c.sizes[tool.memoryKey] ?? AnnotationStyle.default.sizeStep
        return s
    }

    /// `currentStyle` changed (not by a selection showing its style): it restyles the selection and
    /// is remembered as the choice for the selection's kind of annotation, or the current tool's.
    private func styleChosen() {
        guard !suppressRestyle else { return }
        let tool = selected.map { Tool(drawing: $0.shape) } ?? (textEditor != nil ? .text : currentTool)
        var c = chosen
        if tool == .highlighter {
            c.highlighterColor = currentStyle.color
            let shared = c.style.color
            c.style = currentStyle
            c.style.color = shared
        } else {
            c.style = currentStyle
        }
        c.sizes[tool.memoryKey] = currentStyle.sizeStep
        chosen = c
        restyleSelection()
    }

    /// The options changed: highlights keep their own colour; everything else is the shared style.
    private func optionsChanged(_ s: AnnotationStyle) {
        let editingHighlight: Bool = {
            if let a = selected, case .highlight = a.shape { return true }
            return selected == nil && currentTool == .highlighter
        }()
        // Text being typed takes the options at once (and they're the Text tool's choice, whatever the tool).
        if let textEditor {
            textEditor.restyle(s)
            currentStyle = s
            return
        }
        guard editingHighlight else { currentStyle = s; return }
        highlighterColor = s.color
        if let a = selected, a.style != s {
            var b = a
            b.style = s
            apply(.update(old: a, new: b))
        }
    }

    // MARK: - Gestures

    var selected: Annotation? {
        selectedID.flatMap { id in editorDocument.annotations.first { $0.id == id } }
    }

    /// How near a press must be to an annotation to take it: 4 pt on screen, at any zoom.
    var hitTolerance: CGFloat { 4 * canvas.pixelsPerScreenPoint }

    /// Whether a press with `tool` on `a` (not selected) places or draws a new annotation instead of
    /// moving `a`. Text and Counter label anything but their own kind; drawing tools draw over
    /// highlights, blurs and pasted images (they cover areas, so presses often land on one), except
    /// the tool that made them. Select & Crop always moves.
    static func drawsOver(_ a: Annotation, with tool: Tool) -> Bool {
        switch tool {
        case .crop, .ruler, .backdrop, .effects: return false
        case .text, .counter: return Tool(drawing: a.shape) != tool
        default:
            switch a.shape {
            case .highlight, .conceal, .image: return Tool(drawing: a.shape) != tool
            default: return false
            }
        }
    }

    private func handleMouse(_ m: CanvasMouse) {
        switch m {
        case .down(let p, let shift, let clicks, let option):
            let typing = textEditor != nil
            finishTextEditing()
            textToEditOnClick = nil
            let under = editorDocument.annotation(at: p, tolerance: hitTolerance)
            // What the press takes hold of; a tool that places or draws over this kind of annotation takes none.
            let hit = under.flatMap { $0.id == selectedID || !Self.drawsOver($0, with: currentTool) ? $0 : nil }
            // Pressing a shape while typing (another text, say) goes on to move it; elsewhere it only ends the typing.
            if typing, hit == nil { return }
            // Double-clicking a text annotation (any tool) edits it; whatever the first click placed over
            // it (a counter, a ruler) goes again. With the Text tool, a press on text drags it like the
            // Select tool does, and a click without a drag edits it (see `.up`).
            let textUnder = under.flatMap { a -> Annotation? in if case .text = a.shape { a } else { nil } }
            let firstClick = firstClickOnText
            firstClickOnText = clicks == 1 ? textUnder.map { ($0.id, Set(editorDocument.annotations.map(\.id))) } : nil
            if clicks > 1, let id = textUnder?.id ?? firstClick?.text {
                if textUnder == nil, let before = firstClick?.before {
                    while case .add(let a)? = editorDocument.nextUndo, !before.contains(a.id) { editorUndo(nil) }
                }
                if let text = editorDocument.annotations.first(where: { $0.id == id }), case .text(let origin, _) = text.shape {
                    beginText(at: origin, existing: text)
                    return
                }
            }
            if currentTool == .ruler {
                rulerProbe = p
                imprintRuler()
                return
            }
            if currentTool == .text, let hit, case .text = hit.shape, handle(of: hit, at: p) == nil { textToEditOnClick = hit }
            if currentTool == .text, hit == nil {
                beginText(at: p, existing: nil)
                return
            }
            // An edge of the pending crop moves just that edge (trimming a long capture end by end).
            if currentTool == .crop, let r = pendingCrop, case let edges = cropEdges(of: r, at: p), !edges.isEmpty {
                let g = ToolController(tool: .crop, style: style(for: .crop))
                g.beginCropAdjust(r, edges: edges, at: p)
                gesture = g
                imageAnchor = imageOriginOnScreen()
                return
            }
            // A handle of the current selection wins over everything under it.
            if let sel = selected, let h = handle(of: sel, at: p) {
                let g = ToolController(tool: currentTool, style: style(for: currentTool))
                _ = g.mouseDown(p, shift: shift, hit: sel, handle: (sel, h))
                gesture = g
                imageAnchor = imageOriginOnScreen()
                return
            }
            // A click that lets go of a selection or an area only does that (no new area under it).
            hadPendingCrop = pendingCrop != nil || selectedID != nil
            select(hit)
            if currentTool == .crop { setPendingCrop(nil) }
            let g = ToolController(tool: currentTool, style: style(for: currentTool), counterNumber: editorDocument.nextCounterNumber, scale: scale)
            g.placementBounds = editorDocument.canvasRect
            if currentTool == .magnifier { g.placementMap = calloutMap }
            // ⌥-dragging an annotation drags out a copy of it.
            _ = g.mouseDown(p, shift: shift, hit: hit, duplicate: option)
            gesture = g
            imageAnchor = imageOriginOnScreen()
        case .dragged(let p, let shift, let time):
            guard let g = gesture else { return }
            switch g.mouseDragged(p, shift: shift, time: time) {
            case .preview(let a):
                canvas.setPreview(a)
                keepingImagePlace { canvas.setCanvasRect(editorDocument.canvasRect(including: a)) }
                showCanvasSizeHUD(canvas.canvasRect)
                if a.shape.isSpotlight { canvas.setSpotlights(editorDocument.annotations + [a], darkness: editorDocument.spotlightDarkness) }
            case .moving(let a):
                // Moved, it counts whole again (a crop no longer cuts it once dropped).
                canvas.layer(for: a.id)?.update(a)
                canvas.layer(for: a.id)?.setClip(nil)
                keepingImagePlace { canvas.setCanvasRect(editorDocument.canvasRect(including: a)) }
                showCanvasSizeHUD(canvas.canvasRect)
                if a.shape.isSpotlight {
                    canvas.setSpotlights(editorDocument.annotations.map { $0.id == a.id ? a : $0 }, darkness: editorDocument.spotlightDarkness)
                }
                canvas.setSelection(AnnotationGeometry.bounds(a, scale: scale))
                canvas.setHandles(Self.shownHandles(a))
            case .cropPreview(let r): canvas.setCropOverlay(r.intersection(editorDocument.canvasRect))
            case .none: break
            }
        case .up(let p, let command, let time):
            guard let g = gesture else { return }
            gesture = nil
            defer { gestureEnded() }
            // Moved edges stay where they were dropped: snapping could shift the ones left alone.
            let adjusted = g.adjustsCrop
            var op = g.mouseUp(p, time: time)
            canvas.setPreview(nil)
            let snaps = !command && !g.usedShift
            if currentTool == .crop {
                if let r = g.pendingCrop {
                    let crop = snaps && !adjusted ? EdgeSnapper.snap(r, in: baseImage, radius: snapRadius) : r
                    tapIfSnapped(r, crop)
                    setPendingCrop(crop)
                } else if op == nil, !hadPendingCrop, selectedID == nil {
                    // A plain click on empty space selects the uniform region under it.
                    setPendingCrop(EdgeSnapper.floodBounds(at: p, in: baseImage))
                }
            }
            if g.duplicating, case .add(let a)? = op { addAndSelect(a); return }
            if let text = textToEditOnClick {
                textToEditOnClick = nil
                if op == nil, let now = editorDocument.annotations.first(where: { $0.id == text.id }), case .text(let origin, _) = now.shape {
                    keepingImagePlace { canvas.sync(with: editorDocument) }
                    beginText(at: origin, existing: now)
                    return
                }
            }
            if snaps, case .add(var a)? = op, let box = a.shape.box, Self.snappingShapes(a.shape) {
                let snapped = EdgeSnapper.snap(box, in: baseImage, radius: snapRadius)
                tapIfSnapped(box, snapped)
                a.shape = a.shape.withBox(snapped)
                op = .add(a)
            }
            // A lift raises a card: its detail snaps to the card's edges, as a rectangle would, and the
            // lifted card keeps the card's own corners.
            if case .add(var a)? = op, case .magnifier(_, let r, let z, let k?) = a.shape, k.look == .lift {
                let drawn = k.sourceRect(radius: r, zoom: z)
                let detail = snaps ? EdgeSnapper.snap(drawn, in: baseImage, radius: snapRadius) : drawn
                tapIfSnapped(drawn, detail)
                a.shape = MagnifierCallout.shape(detail: detail, zoom: z, lens: k.lens, connector: .none, look: .lift, smooth: k.smooth,
                                                 canvas: editorDocument.canvasRect, scale: scale, base: baseImage)
                op = .add(a)
            }
            // Blurs and highlights show the image's pixels: kept to the image (none past it).
            if case .add(let a)? = op { op = AnnotationGeometry.clampedToImage(a, imageRect: imageBounds).map { .add($0) } }
            if let op { commit(op) } else { keepingImagePlace { canvas.sync(with: editorDocument) }; refreshSelection() }
        }
    }

    /// Selecting shows the annotation's options (without making them the user's choice); letting go
    /// shows the current tool's again.
    func select(_ a: Annotation?) {
        selectedID = a?.id
        if let a {
            let tool = Tool(drawing: a.shape)
            if tool != .highlighter {
                suppressRestyle = true
                currentStyle = a.style
                // A magnifier's kind lives in its shape: the options show what it is.
                currentStyle.magnifier = a.style.magnifier.matching(a.shape)
                suppressRestyle = false
            }
            optionsBar.configure(tool: tool, style: tool == .highlighter ? a.style : currentStyle)
        } else {
            suppressRestyle = true
            currentStyle = toolStyle(currentTool)
            suppressRestyle = false
            builtOptionsBar?.configure(tool: currentTool, style: style(for: currentTool))
        }
        refreshSelection()
    }

    /// The selection's handle within 6 pt of `p`, if any.
    func handle(of a: Annotation, at p: CGPoint) -> Handle? {
        let tolerance = 6 * canvas.pixelsPerScreenPoint
        return AnnotationEditing.handles(for: a)
            .map { ($0.0, hypot($0.1.x - p.x, $0.1.y - p.y)) }
            .filter { $0.1 <= tolerance }
            .min { $0.1 < $1.1 }?.0 ?? calloutDetail(of: a, at: p)
    }

    /// `.source` when `p` is inside the selected callout's detail (not under its lens): a drag
    /// there moves what the lens shows.
    private func calloutDetail(of a: Annotation, at p: CGPoint) -> Handle? {
        guard case .magnifier(let c, let r, let z, let k?) = a.shape, k.look != .lift,
              k.sourceRect(radius: r, zoom: z).contains(p),
              !MagnifierCallout.lensRect(center: c, radius: r, callout: k).contains(p) else { return nil }
        return .source
    }

    /// The selection's handle dots: a callout's detail moves by a drag inside it and has none of its own.
    static func shownHandles(_ a: Annotation) -> [CGPoint] {
        AnnotationEditing.handles(for: a).filter { $0.0 != .source }.map(\.1)
    }

    private func refreshSelection() {
        canvas.setSelection(selected.map { AnnotationGeometry.bounds($0, scale: scale) })
        canvas.setHandles(selected.map(Self.shownHandles) ?? [])
        updateOptionsBarVisibility()
    }

    private func restyleSelection() {
        guard !suppressRestyle, let a = selected, a.style != currentStyle else { return }
        var b = a
        b.style = currentStyle
        // A blur's mode lives in its shape too; switching to a text mode re-detects words.
        if case .conceal(let r, let mode, let regions) = a.shape, mode != currentStyle.conceal {
            b.shape = .conceal(r, mode: currentStyle.conceal, regions: mode.isTextOnly == currentStyle.conceal.isTextOnly ? regions : [])
        }
        // So does a magnifier's kind, lens and zoom.
        if case .magnifier = a.shape {
            b.shape = Self.restyledMagnifier(a.shape, from: a.style, to: currentStyle, canvas: editorDocument.canvasRect, scale: scale, map: calloutMap,
                                             base: baseImage)
        }
        commit(.update(old: a, new: b))
    }

    /// Applies `op`, first finding the words under a text-only blur/erase (the user waits
    /// for detection; the shape shows as a dashed outline meanwhile).
    func commit(_ op: EditOp) {
        let target: Annotation?
        switch op {
        case .add(let a): target = a
        case .update(_, let n): target = n
        default: target = nil
        }
        guard let a = target, case .conceal(let r, let mode, let regions) = a.shape, mode.isTextOnly, regions.isEmpty else {
            apply(op)
            return
        }
        if case .add = op { canvas.setPreview(a) }
        let base = baseImage
        Task { [weak self] in
            let boxes = await OCRProcess.wordBoxes(base, in: r)
            // The image turned meanwhile: the rect no longer covers those words.
            guard let self, baseImage === base else { return }
            var b = a
            b.shape = .conceal(r, mode: mode, regions: boxes)
            switch op {
            case .add:
                canvas.setPreview(nil)
                guard !boxes.isEmpty else { Toast.show("No text found in the selection"); return }
                apply(.add(b))
                select(b)
            case .update(let old, _):
                // Only if nobody changed (or deleted) it while the words were being found.
                guard editorDocument.annotations.first(where: { $0.id == old.id }) == old else { return }
                apply(.update(old: old, new: b))
            default:
                break
            }
        }
    }

    /// Blurs, highlights and magnifiers show pixels that depend on everything below them;
    /// recompute any whose annotation or underlying stack changed.
    private func refreshPatches() {
        let annotations = editorDocument.annotations
        let context = canvas.renderContext, scale = scale
        var alive = Set<UUID>()
        let clips = editorDocument.clips
        let cache = ConcealCache(clips: clips)
        for (i, a) in annotations.enumerated() where a.shape.isConceal || a.shape.usesPatch {
            alive.insert(a.id)
            var h = Hasher()
            h.combine(a)
            h.combine(clips)
            h.combine(annotations[..<i].filter { !$0.shape.isSpotlight })
            let key = h.finalize()
            guard concealKeys[a.id] != key else { continue }
            concealKeys[a.id] = key
            let below = Array(annotations[..<i])
            // Typical blurs render right here, at mouse-up: measured, background threads left
            // 10-25 MB of fragmented malloc pages behind after the editor closed. Only very
            // large areas go to a serial background queue so the UI never stalls.
            let area = (a.shape.box?.width ?? 0) * (a.shape.box?.height ?? 0)
            if area <= 4_000_000 {
                let patch = AnnotationRenderer.patch(for: a, below: below, context: context, scale: scale, cache: cache)
                canvas.layer(for: a.id)?.setPatch(patch?.image, rect: patch?.rect ?? .zero)
                continue
            }
            Self.concealQueue.async { [weak self] in
                let patch = AnnotationRenderer.patch(for: a, below: below, context: context, scale: scale, cache: ConcealCache(clips: clips))
                Task { @MainActor in
                    guard let self, self.concealKeys[a.id] == key else { return }
                    self.canvas.layer(for: a.id)?.setPatch(patch?.image, rect: patch?.rect ?? .zero)
                }
            }
        }
        concealKeys = concealKeys.filter { alive.contains($0.key) }
    }

    /// The image's own pixels, in image pixels.
    var imageBounds: CGRect { CGRect(origin: .zero, size: editorDocument.imageSize) }

    /// A selection anywhere on the canvas, past the image too: cropping there keeps an extended area.
    func setPendingCrop(_ r: CGRect?) {
        let clamped = r?.intersection(editorDocument.canvasRect)
        pendingCrop = (clamped?.isNull ?? true) ? nil : clamped?.integral
        canvas.setCropOverlay(pendingCrop)
        updateContrast()
    }

    /// Shottr's contrast readout: the selection box's text/background pair.
    private func updateContrast() {
        guard let r = pendingCrop,
              let pair = ColorTools.dominantPair(baseImage, in: r, convertToSRGB: preferences.convertToSRGB) else {
            topBar.setContrast(nil, mode: preferences.contrastMode)
            return
        }
        topBar.setContrast(Contrast.label(text: pair.foreground, background: pair.background, mode: preferences.contrastMode),
                           mode: preferences.contrastMode)
    }

    /// Crops to the pending selection: the window re-fits to what's left (a window the user sized
    /// zooms to show it instead).
    func commitCrop() {
        guard let r = pendingCrop else { return }
        setPendingCrop(nil)
        if r != editorDocument.cropRect { apply(.crop(old: editorDocument.cropRect, new: r)) }
        if !autoFits { zoomToFit(nil) }
    }

    private func beginText(at origin: CGPoint, existing: Annotation?) {
        finishTextEditing()
        select(nil)
        let editor = TextEditingController(canvas: canvas, origin: origin, style: style(for: .text), existing: existing)
        editor.onFinish = { [weak self] op in
            guard let self else { return }
            textEditor = nil
            if let op { apply(op) } else { keepingImagePlace { canvas.sync(with: editorDocument) } }
            // The text stays selected (a tool change lets it go); the options show what's selected, or the tool's.
            let finished: Annotation? = switch op {
            case .add(let a)?, .update(_, let a)?: a
            case nil: existing
            default: nil
            }
            select(selectsFinishedText ? finished : nil)
            imageAnchor = nil
            window?.makeFirstResponder(canvas)
        }
        editor.onPreview = { [weak self] live in self?.canvas.setPreview(live) }
        // Typed past the image, the canvas grows to the text as it's typed, so it shows.
        editor.onChange = { [weak self] live, box in
            guard let self else { return }
            keepingImagePlace { canvas.setCanvasRect(editorDocument.canvasRect(including: live, reaching: box)) }
        }
        textEditor = editor
        imageAnchor = imageOriginOnScreen()
        editor.refit()
        // The options show the text's own, and changing them restyles it as it's typed.
        suppressRestyle = true
        currentStyle = editor.style
        suppressRestyle = false
        optionsBar.configure(tool: .text, style: editor.style)
        updateOptionsBarVisibility()
    }

    func finishTextEditing() {
        textEditor?.finish()
    }

    /// The in-place text entry, while one is open (for tests).
    var textEditorForTests: TextEditingController? { textEditor }

    private func hover(_ p: CGPoint) {
        if let sel = selected, handle(of: sel, at: p) == nil,
           AnnotationGeometry.hitTest(sel, p, tolerance: hitTolerance, scale: scale) {
            canvas.hoverCursor = .openHand
        } else if let sel = selected, calloutDetail(of: sel, at: p) != nil {
            canvas.hoverCursor = .openHand
        } else if currentTool == .crop, let r = pendingCrop, case let edges = cropEdges(of: r, at: p), !edges.isEmpty {
            canvas.hoverCursor = edges.cursor
        } else if currentTool == .text, textEditor == nil, let a = editorDocument.annotation(at: p, tolerance: hitTolerance),
                  !Self.drawsOver(a, with: .text) {
            // The Text tool drags text (and a click on it edits it).
            canvas.hoverCursor = .openHand
        } else {
            canvas.hoverCursor = nil
        }
        hoverPoint = p
        rulerProbe = p
        updateRuler()
        hoverColor = PixelReader.sample(baseImage, pixelRect: CGRect(x: p.x.rounded(.down), y: p.y.rounded(.down), width: 1, height: 1),
                                        convertToSRGB: preferences.convertToSRGB).first
        updateInfo()
    }

    private func updateInfo() {
        let c = hoverColor.map { RGBAColor(r: Double($0.r) / 255, g: Double($0.g) / 255, b: Double($0.b) / 255, a: 1) }
        topBar.setInfo(color: c, hex: hoverColor.map { ColorFormat.hex.string($0) },
                       size: editorDocument.outputSize, zoom: scrollView.magnification)
    }

    func magnificationChanged() {
        canvas.setMagnification(scrollView.magnification, backingScale: window?.backingScaleFactor ?? 2)
        updateInfo()
        placeOptionsPanel()   // the image's height on screen decides whether the panel folds itself
    }

    /// Delete removes the selected annotation; in Select & Crop with an area selected, it erases
    /// that area into its surroundings (Shottr's object removal), as an undoable Erase.
    @objc func delete(_ sender: Any?) {
        cancelGesture()
        if let a = selected { apply(.remove(a)); return }
        guard currentTool == .crop, let r = pendingCrop else { return }
        var s = style(for: .blur)
        s.conceal = .erase
        setPendingCrop(nil)
        let erase = Annotation(id: UUID(), shape: .conceal(r, mode: .erase, regions: []), style: s)
        if let a = AnnotationGeometry.clampedToImage(erase, imageRect: imageBounds) { apply(.add(a)) }
    }

    // MARK: - Menu actions

    /// Copy Image: on the clipboard at once, composed off the main thread from a snapshot of the
    /// editor as it is now; "Copied" once a paste would get it.
    /// With Settings ▸ Privacy's "Redact before Copy or Save" on, sensitive info is hidden first.
    @objc func copyImage(_ sender: Any?) { redactingFirst { [weak self] in self?.copyImageThenClose() } }

    /// Copy Image; once the image is on the clipboard, the editor closes if Settings says so (see
    /// `outputFinished`). The task is for tests to await.
    @discardableResult
    func copyImageThenClose() -> Task<Void, Never>? {
        // Checked first: a copy that is going to fail never clears the clipboard.
        guard fitsOutputLimit() else { return nil }
        guard let written = actions.copy(exportSnapshot()) else { Self.announceCopy(false); return nil }
        onFinish?()
        return Task { [weak self] in
            let copied = await written.value
            Self.announceCopy(copied)
            self?.outputFinished(copied)
        }
    }

    /// After a Copy or Save of the image: one that worked closes the editor when Settings ▸
    /// General says to (as Shottr does), the way ⌘W does, so the capture is kept for Restore
    /// Previous and the app shell hears of it. The toast stays (it isn't the window's), and so does
    /// the clipboard's image (it never depended on the editor). Not again once the window has
    /// closed (Esc copies, then closes at once).
    func outputFinished(_ succeeded: Bool) {
        guard Self.closesAfterOutput(succeeded: succeeded, enabled: actions.closesAfterOutput(), alreadyClosed: hasClosed) else { return }
        window?.performClose(nil)
    }

    nonisolated static func closesAfterOutput(succeeded: Bool, enabled: Bool, alreadyClosed: Bool) -> Bool {
        succeeded && enabled && !alreadyClosed
    }

    /// Whether the export fits the output cap (text being typed included); if not, says so.
    private func fitsOutputLimit() -> Bool {
        finishTextEditing()
        guard !editorDocument.fitsOutputLimit else { return true }
        Self.showError("The image is too large to export — choose a smaller size")
        return false
    }

    /// Edit ▸ Copy Text (OCR): the selection's pixels if there is one, else the whole result.
    @objc func recognizeTextInImage(_ sender: Any?) {
        if let r = pendingCrop, let region = baseImage.cropping(to: r) {
            actions.recognizeText(region)
        } else {
            exported(actions.recognizeText, finishes: false)   // reading its text isn't finishing the picture
        }
    }
    @objc func saveImage(_ sender: Any?) { redactingFirst { [weak self] in guard let self else { return }; saveThenClose(actions.save) } }
    @objc func saveImageAs(_ sender: Any?) { redactingFirst { [weak self] in guard let self else { return }; saveThenClose(actions.saveAs) } }
    @objc func pinImage(_ sender: Any?) { exported(actions.pin) }

    /// Save or Save As; once the file is written, the editor closes if Settings says so (not when
    /// the save failed or Save As's panel was dismissed). The task is for tests to await.
    @discardableResult
    func saveThenClose(_ save: @MainActor (CGImage) -> Task<Bool, Never>?) -> Task<Void, Never>? {
        var saving: Task<Bool, Never>?
        exported { saving = save($0) }
        guard let saving else { return nil }
        return Task { [weak self] in self?.outputFinished(await saving.value) }
    }

    private func exported(_ action: @MainActor (CGImage) -> Void, finishes: Bool = true) {
        // The backdrop's picture first: one still loading says so itself, rather than "couldn't export".
        guard fitsOutputLimit(), pictureReadyForExport() else { return }
        guard let img = exportImage() else { Self.showError("Couldn't export the image"); return }
        action(img)
        if finishes { onFinish?() }
    }

    /// ⌘C copies the selected annotation, else the image (text views handle their own ⌘C first).
    @objc func copy(_ sender: Any?) {
        guard let a = selected else { copyImage(sender); return }
        // The private annotation payload would include the original, unredacted PNG.
        if case .image = a.shape, preferences.redaction.beforeOutput, !preferences.redaction.kinds.isEmpty {
            copyImage(sender)
        } else {
            redactingFirst { [weak self] in self?.copyAnnotation(a) }
        }
    }

    @objc func editorUndo(_ sender: Any?) {
        if let tv = textEditor?.textView { tv.undoManager?.undo(); return }
        cancelGesture()
        if case .rotate(let clockwise)? = editorDocument.nextUndo, !turnPixels(clockwise: !clockwise) { return }
        let op = editorDocument.undo()
        documentChanged(refit: op?.isRotate != true)
        reshowSelectionOptions()
        if case .rotate? = op { fitWindowToTurnedImage() }
    }

    @objc func editorRedo(_ sender: Any?) {
        if let tv = textEditor?.textView { tv.undoManager?.redo(); return }
        cancelGesture()
        if case .rotate(let clockwise)? = editorDocument.nextRedo, !turnPixels(clockwise: clockwise) { return }
        let op = editorDocument.redo()
        documentChanged(refit: op?.isRotate != true)
        reshowSelectionOptions()
        if case .rotate? = op { fitWindowToTurnedImage() }
    }

    /// Drops a drag in progress (keyboard undo, redo or rotate mid-drag): it holds annotations and
    /// points from before the change, so its mouse-up must not commit them. The rest of the drag is ignored.
    /// After an undo or redo the selection may look as it did before: the options show that, so the
    /// next change starts from it (not from the style the undo took away).
    private func reshowSelectionOptions() {
        if let a = selected { select(a) }
    }

    func cancelGesture() {
        guard gesture != nil else { return }
        gesture = nil
        imageAnchor = nil
        defer { gestureEnded() }
        canvas.setPreview(nil)
        canvas.setCropOverlay(pendingCrop)
        keepingImagePlace { canvas.sync(with: editorDocument) }
        refreshSelection()
    }

    /// Image ▸ Rotate Clockwise / Counterclockwise: the image, its crop and every annotation
    /// turn a quarter turn (undoable: the turn is lossless, so undo just turns back).
    @objc func rotateClockwise(_ sender: Any?) { rotate(clockwise: true) }
    @objc func rotateCounterclockwise(_ sender: Any?) { rotate(clockwise: false) }

    func rotate(clockwise: Bool) {
        finishTextEditing()
        cancelGesture()
        apply(.rotate(clockwise: clockwise))
    }

    /// Turns what lives outside the document, the base image and pasted images, ahead of a
    /// rotate op (or its undo or redo), and drops a pending crop, which was in the old
    /// orientation. False, with nothing changed, if the image couldn't be turned.
    private func turnPixels(clockwise: Bool) -> Bool {
        guard let turned = ImageCopy.rotated(baseImage, clockwise: clockwise) else {
            Self.showError("Couldn't rotate the image")
            return false
        }
        setPendingCrop(nil)
        rulerProbe = nil
        concealKeys = [:]
        canvas.removeAnnotationLayers()   // built on the old base; rebuilt by the next sync
        baseImage = turned
        baseImageChanged = true
        canvas.replaceImage(turned)
        assets.rotateAll(clockwise: clockwise)
        return true
    }

    /// After a turn the window hugs the turned image, as when the editor opened, staying
    /// centred where it was; see `EditorWindowSizing.layout`.
    private func fitWindowToTurnedImage() {
        updateRuler()
        guard let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
        userResized = false
        userZoomed = false
        fitWindowToDocument(anchored: false)
    }

    /// Image ▸ Resize ▸ n%: the export's scale (undoable). The menu item's tag is the percent.
    @objc func resizeImage(_ sender: Any?) {
        guard let percent = (sender as? NSMenuItem)?.tag, percent > 0 else { return }
        let k = percent == 33 ? 1.0 / 3 : CGFloat(percent) / 100
        guard k != editorDocument.outputScale else { return }
        guard editorDocument.allowsOutputScale(k) else { Toast.show("That size is too large to export"); return }
        apply(.resize(old: editorDocument.outputScale, new: k))
    }

    /// Image ▸ Rasterize: bakes the annotations into the image so effects like Blur can act
    /// on them. Not undoable: undo stores edits, never whole images.
    @objc func rasterize(_ sender: Any?) {
        finishTextEditing()
        guard !editorDocument.annotations.isEmpty else { return }
        guard rasterizeDocument() else { Self.showError("Couldn't rasterize the image"); return }
        Toast.show("Rasterized — undo history cleared")
    }

    /// Rasterize's work, without its messages (the CLI reports in its reply). False if there was
    /// nothing to bake or it couldn't be done.
    func rasterizeDocument() -> Bool {
        finishTextEditing()
        guard !editorDocument.annotations.isEmpty else { return false }
        // Everything on the canvas is kept, as it shows: past the image and the crop, the new image
        // has the image background (or is transparent). The backdrop and output scale stay settings, not pixels.
        guard let flat = Exporter.rasterize(base: baseImage, document: editorDocument, scale: scale, assets: assets,
                                            extended: preferences.extendedCanvas, edges: edgeFill, effected: effectsPicture) else { return false }
        select(nil)
        editorDocument = editorDocument.rasterized()
        concealKeys = [:]
        canvas.sync(with: editorDocument)   // drops the old layers before the base changes
        baseImage = flat
        baseImageChanged = true
        canvas.replaceImage(flat)
        assets.purge(keeping: [])
        documentChanged()
        return true
    }

    @objc func resetCrop(_ sender: Any?) {
        let full = CGRect(origin: .zero, size: editorDocument.imageSize)
        if editorDocument.cropRect != full { apply(.crop(old: editorDocument.cropRect, new: full)) }
    }

    /// Runs `change`, which may grow or shrink the canvas around the image, keeping the image
    /// where it is on screen: the window and zoom stay, and only an explicit zoom re-centres.
    func keepingImagePlace(_ change: () -> Void) {
        let size = canvas.frame.size, before = canvas.viewPoint(fromImage: .zero)
        let origin = scrollView.contentView.bounds.origin
        change()
        guard canvas.frame.size != size, let clipView else { return }
        let after = canvas.viewPoint(fromImage: .zero)
        clipView.hold(at: CGPoint(x: origin.x + after.x - before.x, y: origin.y + after.y - before.y))
    }

    @objc func zoomIn(_ sender: Any?) { userZoomed = true; setZoom(scrollView.magnification * 1.25); showZoomHUD() }
    @objc func zoomOut(_ sender: Any?) { userZoomed = true; setZoom(scrollView.magnification / 1.25); showZoomHUD() }
    /// View ▸ 100% (⌘0): also hands the window back to the document, to re-fit as it changes.
    @objc func zoomToActualSize(_ sender: Any?) {
        resumeAutoFit()
        setZoom(1)
        showZoomHUD()
    }

    /// Zooms to show the whole image at up to 100% in the window's width and as tall as the
    /// screen allows (the window's height, if the user sized it), then fits the window's height
    /// to it (unless the user sized it): for a change of the image's size, such as a backdrop
    /// going on or off. The image is fitted below the options showing then (the Backdrop tool's).
    func showWholeImage() {
        guard let window else { return }
        // A window following the document was re-fitted as the backdrop went on or off.
        if autoFits { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let visible = window.screen?.visibleFrame ?? window.frame
        let maxHeight = visible.height - 2 * EditorWindowSizing.screenInset
        let chrome = SLTheme.titleBarHeight + (clipView?.topReserve ?? 0)
        setZoom(EditorWindowSizing.zoomToShow(canvas.bounds.size, width: window.frame.width, maxHeight: userResized ? window.frame.height : maxHeight,
                                              chromeHeight: chrome))
        guard !userResized, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
        let height = EditorWindowSizing.documentHeight(imageHeight: canvas.bounds.height * scrollView.magnification,
                                                       chromeHeight: chrome, maxHeight: maxHeight)
        guard height != window.frame.height else { return }
        window.setFrame(EditorWindowSizing.resized(window.frame, toHeight: height, in: visible.insetBy(dx: 0, dy: EditorWindowSizing.screenInset)),
                        display: true)
    }

    /// View ▸ Fit (⌘1): also hands the window back to the document, to re-fit as it changes. The
    /// menu's Fit shows the whole image; a fit of the editor's own (after a crop in a window the
    /// user sized) fits a tall image's width instead, at its top, as the editor opens it.
    @objc func zoomToFit(_ sender: Any?) {
        if sender != nil { resumeAutoFit() }
        // Measured after layout. The image keeps the canvas margin on every side, as when the editor opened.
        window?.contentView?.layoutSubtreeIfNeeded()
        let m = 2 * EditorWindowSizing.margin, visible = scrollView.contentSize, img = canvas.bounds.size
        let width = (visible.width - m) / img.width, whole = min(width, (visible.height - m) / img.height)
        let tall = sender == nil && EditorWindowSizing.isTall(img, whole: whole, width: width)
        setZoom(tall ? width : whole)
        if tall { scrollToTop() }
        if sender != nil { showZoomHUD() }
    }

    /// Fits the given image-pixel rect (selection or pending crop); no-op without one.
    func zoom(toImageRect r: CGRect?) {
        guard let r, r.width > 0, r.height > 0 else { return }
        let viewRect = canvas.viewRect(fromImage: r)
        clipView?.holdsPlacement = false
        scrollView.magnify(toFit: viewRect)
        magnificationChanged()
    }

    @objc func zoomToSelection(_ sender: Any?) { zoom(toImageRect: selectionRect()) }

    /// The selected annotation's bounds, or the pending crop.
    func selectionRect() -> CGRect? {
        selected.map { AnnotationGeometry.bounds($0, scale: scale) } ?? pendingCrop
    }

    func setZoom(_ m: CGFloat) {
        clipView?.holdsPlacement = false
        let clamped = min(max(m, scrollView.minMagnification), scrollView.maxMagnification)
        scrollView.setMagnification(clamped, centeredAt: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
        magnificationChanged()
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(editorUndo(_:)): textEditor != nil || editorDocument.canUndo
        case #selector(editorRedo(_:)): textEditor != nil || editorDocument.canRedo
        case #selector(delete(_:)): selectedID != nil || (currentTool == .crop && pendingCrop != nil)
        case #selector(toggleToolOptions(_:)):
            {
                let p = builtOptionsPanel.flatMap { $0.isHidden ? nil : $0 }
                item.title = p?.collapsed == true ? "Show Tool Options" : "Hide Tool Options"
                return p != nil
            }()
        case #selector(rasterize(_:)): !editorDocument.annotations.isEmpty
        case #selector(clearEffects(_:)): !editorDocument.effects.isEmpty
        case #selector(resizeImage(_:)):
            {
                let k = item.tag == 33 ? 1.0 / 3 : CGFloat(item.tag) / 100
                item.state = abs(k - editorDocument.outputScale) < 0.001 ? .on : .off
                return true
            }()
        default: true
        }
    }
}

/// Keeps a document smaller than the viewport centred, and keeps the visible top-left corner
/// of a larger one in place when the viewport resizes (a narrower or shorter window); a plain
/// clip view would hold the bottom-left and push the top out of view.
/// A larger document scrolls the canvas margin (8 screen points) past each edge, so the margin
/// stays around the image in a window narrower than the image.
/// The editor's content view: it tells the editor when it has laid out (the options panel
/// floating over the canvas follows the canvas's frame).
final class EditorContentView: NSView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }
}

final class CenteringClipView: NSClipView {
    /// How far down from the viewport's top the options panel reaches (with a gap): an image
    /// shorter than the viewport keeps below it when there is room.
    var topReserve: CGFloat = 0 {
        didSet {
            guard topReserve != oldValue, documentView != nil else { return }
            // A held place ignores the reserve: the Backdrop's panel coming or going places it afresh.
            holdsPlacement = false
            let origin = constrainBoundsRect(bounds).origin
            guard origin != bounds.origin else { return }
            scroll(to: origin)
            (superview as? NSScrollView)?.reflectScrolledClipView(self)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let old = bounds
        super.setFrameSize(newSize)
        guard old.width > 0, old.height > 0, documentView != nil else { return }
        var r = bounds
        r.origin = CGPoint(x: old.minX, y: old.maxY - r.height)
        let origin = constrainBoundsRect(r).origin
        guard origin != bounds.origin else { return }
        scroll(to: origin)
        (superview as? NSScrollView)?.reflectScrolledClipView(self)
    }

    override func constrainBoundsRect(_ proposed: NSRect) -> NSRect {
        var r = super.constrainBoundsRect(proposed)
        guard let doc = documentView else { return r }
        // The margin in bounds units: the bounds are scaled by the scroll view's magnification.
        let k = r.width / max(frame.width, 1), m = EditorWindowSizing.margin * k
        r.origin.x = Self.origin(proposed.origin.x, length: r.width, document: doc.frame.width, margin: m, holding: holdsPlacement)
        r.origin.y = Self.origin(proposed.origin.y, length: r.height, document: doc.frame.height, margin: m, reserve: topReserve * k,
                                 holding: holdsPlacement)
        return r
    }

    /// While set, a document smaller than the viewport stays where it is instead of centring: the
    /// canvas grew or shrank around the image, which keeps its place. The next zoom clears it.
    var holdsPlacement = false

    /// Holds the document with the viewport's origin at `origin` (see `holdsPlacement`).
    func hold(at origin: CGPoint) {
        holdsPlacement = true
        let o = constrainBoundsRect(CGRect(origin: origin, size: bounds.size)).origin
        guard o != bounds.origin else { return }
        scroll(to: o)
        (superview as? NSScrollView)?.reflectScrolledClipView(self)
    }

    /// Lets go of a held place, centring a smaller document again.
    func releaseHold() {
        guard holdsPlacement else { return }
        holdsPlacement = false
        let o = constrainBoundsRect(bounds).origin
        guard o != bounds.origin else { return }
        scroll(to: o)
        (superview as? NSScrollView)?.reflectScrolledClipView(self)
    }

    /// The empty canvas around a zoomed-out image takes the pointer too: annotations drawn or
    /// moved there extend the canvas to them.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? documentView : hit
    }

    /// A viewport `length` long over a document: centred on a shorter document, else kept
    /// within `margin` of the document's ends. A shorter document keeps out of `reserve` at the
    /// viewport's far end (its top: the canvas isn't flipped) when there's room, centred in what
    /// is left; with less room it moves as far from that end as the margin allows.
    nonisolated static func origin(_ proposed: CGFloat, length: CGFloat, document: CGFloat, margin: CGFloat, reserve: CGFloat = 0,
                                   holding: Bool = false) -> CGFloat {
        if length > document {
            // Held: where it is, kept on screen (to within the margin).
            if holding { return min(max(proposed, document - length - margin), margin) }
            let centred = (document - length) / 2
            return reserve > 0 ? max(centred, min((document - length + reserve) / 2, -margin)) : centred
        }
        return min(max(proposed, -margin), document - length + margin)
    }
}

extension EditorWindowController: ToastAnchoring {
    /// Messages show low over the canvas, clear of the toolbar and the options panel.
    var toastAnchorView: NSView? { scrollView }
}
