import AppKit
import SnaplineUI

/// What the options panel shows: the current tool's options, laid out on demand.
@MainActor
protocol OptionsPanelContent: NSView {
    /// Lays the controls out at most `maxWidth` wide (wrapping onto rows as needed) and returns
    /// the size they take.
    func fit(maxWidth: CGFloat) -> CGSize
    /// The panel's padding above and below the controls.
    var panelPadding: CGFloat { get }
}

extension OptionsPanelContent {
    var panelPadding: CGFloat { OptionsPanel.verticalPadding }
}

/// Shottr's floating options panel: the current tool's options in a small rounded panel over the
/// canvas's top right corner, under the toolbar. A "‹" at its leading end folds it into a tab
/// showing the tool's icon; clicking the tab opens it again (⌥⌘O does either). It wraps its
/// options onto more rows in a narrow window rather than ever reaching past the canvas, and folds
/// itself over a canvas too short for it (`autoFolds`) until it's opened there. ⌥Tab moves the
/// keyboard into it (`beginKeyboard`): see "Keyboard" below.
@MainActor
final class OptionsPanel: NSView {
    /// From the canvas's edges.
    nonisolated static let inset: CGFloat = 8
    nonisolated static let verticalPadding: CGFloat = 6
    nonisolated static let leadingPadding: CGFloat = 4
    nonisolated static let trailingPadding: CGFloat = 8
    nonisolated static let buttonSide: CGFloat = 22
    /// Between the "‹" and the options.
    nonisolated static let buttonGap: CGFloat = 4
    nonisolated static let cornerRadius: CGFloat = 10
    /// The folded tab's padding around its button (a 28 pt square, as tall as the options' panel).
    nonisolated static let tabPadding: CGFloat = 3
    /// The least image a canvas keeps visible under the open panel; with less, it folds.
    nonisolated static let minImageBelow: CGFloat = 60
    /// The fold key, as the tooltips show it.
    static let foldKey = "⌥⌘O"
    /// The key that moves the keyboard into the panel and back, as the tooltips show it.
    static let keyboardKey = "⌥⇥"

    /// The "‹" that folds the panel; its tooltip says how the keyboard gets in and gets about.
    let collapseButton = SLIconButton(icon: .chevronLeft, toolTip: "Hide Options (\(foldKey)) · Keyboard: \(keyboardKey), then ⇥ to move, arrows to change",
                                      side: buttonSide, iconSide: 14)
    /// The folded panel: the tool's icon.
    let expandButton = SLIconButton(icon: .advanced, toolTip: "Show Options (\(foldKey))", side: buttonSide)
    /// The user folded (true) or opened the panel.
    var onToggle: ((Bool) -> Void)?
    /// Where scrolling over the panel goes (the canvas's scroll view).
    weak var scrollTarget: NSView?

    /// Whether the panel shows as its tab: the user folded it, or it folded itself.
    var collapsed: Bool { folded || autoFolded }
    /// The user's fold: one choice for the session (the editor sets it from there).
    private(set) var folded = false
    /// The canvas is too short for the open panel (`autoFolds`), and the user hasn't opened it here.
    private(set) var autoFolded = false
    /// The user opened the panel in this editor while it had folded itself: it stays open here.
    private var keepsOpen = false
    private(set) var content: OptionsPanelContent?
    private var contentFrame = CGRect.zero
    private var padding: CGFloat { collapsed ? Self.tabPadding : content?.panelPadding ?? Self.verticalPadding }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = false
        addSubview(surfaceView)
        collapseButton.onPress = { [weak self] in self?.toggleFromUser() }
        expandButton.onPress = { [weak self] in self?.toggleFromUser() }
        for b in [collapseButton, expandButton] { addSubview(b) }
        ring.isHidden = true
        addSubview(ring)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Tool Options")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows `content` (the panel's other content views are hidden), the tab showing `icon`.
    func show(_ content: OptionsPanelContent, icon: SLIcon) {
        if content.superview !== self { addSubview(content, positioned: .below, relativeTo: collapseButton) }
        for v in subviews where v is OptionsPanelContent { v.isHidden = v !== content || collapsed }
        self.content = content
        expandButton.icon = icon
        needsLayout = true
    }

    /// Folds the open panel or opens the folded one, as its "‹" and tab do (and ⌥⌘O).
    func toggleFromUser() { setCollapsed(!collapsed) }

    /// Folds or opens the panel as the user does: the choice goes to `onToggle` (the session's).
    /// Opening a panel that folded itself keeps it open in this editor.
    func setCollapsed(_ fold: Bool) {
        guard fold != collapsed else { return }
        if !fold, autoFolded { keepsOpen = true; autoFolded = false }
        folded = fold
        content?.isHidden = collapsed
        onToggle?(fold)
    }

    /// Takes the session's fold (another editor changed it); no `onToggle`.
    func syncFolded(_ fold: Bool) {
        guard fold != folded else { return }
        folded = fold
        content?.isHidden = collapsed
    }

    /// Whether the open panel, `panelHeight` tall, folds itself over a canvas `canvasHeight` tall
    /// showing `imageHeight` points of image: the canvas can't hold it (with its insets) above
    /// `minImageBelow` of image, or, floating over the image (`floats`: not the Backdrop's, which
    /// the image keeps clear of), the image shows shorter than three of it.
    nonisolated static func autoFolds(panelHeight: CGFloat, canvasHeight: CGFloat, imageHeight: CGFloat, floats: Bool) -> Bool {
        canvasHeight < panelHeight + 2 * inset + minImageBelow || (floats && imageHeight < 3 * panelHeight)
    }

    /// The panel's size for content `size` (or folded), its padding and "‹" included.
    nonisolated static func size(content: CGSize, collapsed: Bool, padding: CGFloat = verticalPadding) -> CGSize {
        let tab = buttonSide + 2 * tabPadding
        if collapsed { return CGSize(width: tab, height: tab) }
        return CGSize(width: leadingPadding + buttonSide + buttonGap + content.width + trailingPadding,
                      height: max(tab, content.height + 2 * padding))
    }

    /// The widest the options may be in a canvas `width` wide.
    nonisolated static func contentRoom(canvasWidth width: CGFloat) -> CGFloat {
        width - 2 * inset - leadingPadding - buttonSide - buttonGap - trailingPadding
    }

    /// A panel of `size` pinned `inset` inside the top right corner of `canvas` (y up).
    nonisolated static func frame(size: CGSize, in canvas: CGRect) -> CGRect {
        CGRect(x: canvas.maxX - inset - size.width, y: canvas.maxY - inset - size.height, width: size.width, height: size.height)
    }

    /// Lays the panel and its options out for `canvas`, the canvas's frame in the panel's
    /// superview, over `imageHeight` points of image (at most the canvas's height); it folds itself
    /// when that is too short for it.
    func place(in canvas: CGRect, imageHeight: CGFloat, floats: Bool) {
        guard canvas.width > 0, canvas.height > 0, let content else { return }
        let used = content.fit(maxWidth: max(1, Self.contentRoom(canvasWidth: canvas.width)))
        let open = Self.size(content: used, collapsed: false, padding: content.panelPadding)
        autoFolded = !keepsOpen && Self.autoFolds(panelHeight: open.height, canvasHeight: canvas.height, imageHeight: imageHeight, floats: floats)
        content.isHidden = collapsed
        contentFrame = CGRect(x: Self.leadingPadding + Self.buttonSide + Self.buttonGap, y: padding, width: used.width, height: used.height)
        let f = Self.frame(size: collapsed ? Self.size(content: used, collapsed: true) : open, in: canvas).integral
        if f != frame {
            // A shown panel changing size (another tool's options, folding) morphs into its new shape.
            if !isHidden, window != nil, frame.width > 0, morphFrom == nil { morphFrom = frame }
            frame = f
        }
        needsLayout = true
    }

    /// The panel's frame before a change of size, for the surface's morph.
    private var morphFrom: CGRect?
    /// The surface behind the controls: the toast's.
    let surfaceView = PanelSurfaceView()

    /// Shown again (a tool with options picked): the panel fades in, rising a little.
    override func viewDidUnhide() {
        super.viewDidUnhide()
        guard window != nil, let layer else { return }
        SLFloatingSurface.animate(layer, "opacity", from: 0, SLFloatingSurface.fadeInDuration)
        if !SLFloatingSurface.reduceMotion() {
            SLFloatingSurface.animate(layer, "transform", from: CATransform3DMakeTranslation(0, 6, 0), SLFloatingSurface.appearDuration)
        }
    }

    override func layout() {
        super.layout()
        // The buttons sit level with the first row of options.
        let firstRow = collapsed ? bounds.height / 2 : contentFrame.maxY - min(contentFrame.height, SLTheme.controlHeight + 4) / 2
        let y = (firstRow - Self.buttonSide / 2).rounded()
        collapseButton.isHidden = collapsed
        expandButton.isHidden = !collapsed
        collapseButton.frame = CGRect(x: Self.leadingPadding, y: y, width: Self.buttonSide, height: Self.buttonSide)
        expandButton.frame = CGRect(x: Self.tabPadding, y: y, width: Self.buttonSide, height: Self.buttonSide)
        if !collapsed { content?.frame = contentFrame }
        surfaceView.frame = bounds
        let from = morphFrom.map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        morphFrom = nil
        surfaceView.place(bounds, morphingFrom: SLFloatingSurface.reduceMotion() ? nil : from)
        ring.frame = bounds
        showKeyStop()
    }

    // MARK: Keyboard

    /// One place the keyboard can be: a control, or one segment of a segmented bar.
    struct KeyStop: Equatable {
        let control: SLControl
        let segment: Int?
    }

    /// The stop with the keyboard, an index into `keyStops`; nil while the canvas has it.
    private(set) var keyStop: Int?
    /// Keys the panel doesn't take while it has the keyboard (the canvas's: tool letters, Tab's
    /// colour copy).
    var onOtherKey: ((NSEvent) -> Bool)?
    /// Takes the keyboard back when the panel gives it up (the canvas).
    weak var keyboardReturn: NSView?
    let ring = KeyRingView()

    var hasKeyboard: Bool { keyStop != nil && window?.firstResponder === self }

    /// The controls the arrows step through, a row at a time from the top, left to right in a row
    /// (a segmented bar's segments one by one): the "‹" and the options, or the folded tab.
    func keyStops() -> [KeyStop] {
        if collapsed { return [KeyStop(control: expandButton, segment: nil)] }
        var controls: [SLControl] = []
        func collect(_ v: NSView) {
            for sub in v.subviews where !sub.isHidden {
                if let c = sub as? SLControl { if c.isEnabled { controls.append(c) } } else { collect(sub) }
            }
        }
        if let content { collect(content) }
        let frames = controls.map { convert($0.bounds, from: $0) }
        let order = controls.indices.sorted { a, b in
            abs(frames[a].midY - frames[b].midY) > 8 ? frames[a].midY > frames[b].midY : frames[a].minX < frames[b].minX
        }
        return [KeyStop(control: collapseButton, segment: nil)] + order.flatMap { i -> [KeyStop] in
            guard let bar = controls[i] as? SLSegmentedBar else { return [KeyStop(control: controls[i], segment: nil)] }
            return bar.items.indices.map { KeyStop(control: bar, segment: $0) }
        }
    }

    /// Moves the keyboard into the panel, onto the first option (the tab when folded).
    func beginKeyboard() {
        keyStop = collapsed ? 0 : min(1, keyStops().count - 1)
        if window?.makeFirstResponder(self) != true { keyStop = nil }
        showKeyStop()
    }

    /// Gives the keyboard back to `keyboardReturn`.
    func endKeyboard() {
        keyStop = nil
        showKeyStop()
        if window?.firstResponder === self { window?.makeFirstResponder(keyboardReturn) }
    }

    override var acceptsFirstResponder: Bool { keyStop != nil }

    /// Hidden (a tool without options) with the keyboard: it goes back first.
    override var isHidden: Bool {
        willSet { if newValue, !isHidden, hasKeyboard { endKeyboard() } }
    }

    override func resignFirstResponder() -> Bool {
        keyStop = nil
        showKeyStop()
        return true
    }

    override func keyDown(with event: NSEvent) {
        if !handleKeyboard(event), onOtherKey?(event) != true { super.keyDown(with: event) }
    }

    /// The keyboard model, as on a macOS window: Tab and ⇧Tab step to the next and previous stop;
    /// the arrows change a slider (→ ↑ up, ← ↓ down) and elsewhere step too (→ ↓ on, ← ↑ back);
    /// Return or Space presses the stop; Esc or ⌥Tab give the keyboard back. False for any other key.
    func handleKeyboard(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let stops = keyStops()
        guard let i = keyStop, !stops.isEmpty else { return false }
        let current = stops[min(i, stops.count - 1)]
        if event.keyCode == 48 {
            switch mods {
            case .option: endKeyboard()
            case []: move(1, in: stops)
            case .shift: move(-1, in: stops)
            default: return false
            }
            return true
        }
        guard mods.isEmpty else { return false }
        switch event.keyCode {
        case 53: endKeyboard()
        case 123, 124, 125, 126:
            let forward = event.keyCode == 124 || event.keyCode == 125
            if current.control is SLSlider || current.control is SLStepSlider {
                let up = event.keyCode == 124 || event.keyCode == 126
                _ = up ? current.control.accessibilityPerformIncrement() : current.control.accessibilityPerformDecrement()
            } else {
                move(forward ? 1 : -1, in: stops)
            }
        case 36, 76, 49:
            if let segment = current.segment, let bar = current.control as? SLSegmentedBar { bar.press(at: segment) } else { current.control.performPress() }
            // A fold or a new tool changes the stops: keep the keyboard on one that's there.
            keyStop = min(i, keyStops().count - 1)
            showKeyStop()
        default:
            return false
        }
        return true
    }

    /// A click on a control while the panel has the keyboard: the ring goes to it (the segment
    /// under `point`, in the superview, for a segmented bar).
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if keyStop != nil, let hit, NSApp?.currentEvent?.type == .leftMouseDown { ringFollowsClick(on: hit, at: point) }
        return hit
    }

    func ringFollowsClick(on view: NSView, at point: NSPoint) {
        guard keyStop != nil else { return }
        let stops = keyStops()
        guard let control = stops.map(\.control).first(where: { view.isDescendant(of: $0) }) else { return }
        let segment = (control as? SLSegmentedBar)?.index(at: control.convert(point, from: superview))
        guard let i = stops.firstIndex(where: { $0.control === control && ($0.segment == nil || $0.segment == segment) }) else { return }
        keyStop = i
        showKeyStop()
    }

    private func move(_ step: Int, in stops: [KeyStop]) {
        guard let i = keyStop else { return }
        keyStop = min(max(i + step, 0), stops.count - 1)
        showKeyStop()
    }

    /// Rings the stop with the keyboard (none while the canvas has it).
    private func showKeyStop() {
        let stops = keyStop == nil ? [] : keyStops()
        guard let i = keyStop, !stops.isEmpty else { ring.isHidden = true; return }
        let stop = stops[min(i, stops.count - 1)]
        let local = stop.segment.flatMap { (stop.control as? SLSegmentedBar)?.rect(forItem: $0) } ?? stop.control.bounds
        ring.ringRect = convert(local, from: stop.control)
        ring.inside = stop.segment != nil
        ring.isHidden = false
    }

    // MARK: Surface (the toast's and menus')

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        surfaceView.surface.applyColors(for: self)
    }

    override func viewDidChangeEffectiveAppearance() { needsDisplay = true }
    override func viewDidChangeBackingProperties() { needsDisplay = true }

    // MARK: Pointer

    /// The panel takes its own clicks: none fall through to the canvas under it.
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func scrollWheel(with event: NSEvent) { scrollTarget?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { scrollTarget?.magnify(with: event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// The options panel's surface, the toast's (`SLFloatingSurface`): its fill, hairline and two
/// shadows, behind the controls; it morphs with the panel's size. Clicks go to the panel.
@MainActor
final class PanelSurfaceView: NSView {
    let surface = SLFloatingSurface(cornerRadius: OptionsPanel.cornerRadius)
    private var placed = CGRect.null

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(surface.stage)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The surface filling `rect` (this view's bounds), changing shape from `old` when given.
    func place(_ rect: CGRect, morphingFrom old: CGRect?) {
        guard rect != placed else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.setFrame(rect, in: bounds, morphingFrom: placed.isNull ? nil : old)
        CATransaction.commit()
        placed = rect
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { surface.applyColors(for: self) }
    override func viewDidChangeEffectiveAppearance() { surface.applyColors(for: self) }
}

/// The focus ring over the stop with the keyboard; clicks pass through it. Around a control it
/// sits just outside; on a segment it sits just inside, clear of the segments beside it.
final class KeyRingView: NSView {
    var ringRect = CGRect.zero { didSet { if ringRect != oldValue { needsDisplay = true } } }
    var inside = false { didSet { if inside != oldValue { needsDisplay = true } } }
    /// The ring's stroke, centred on this path (2.5 pt wide).
    var path: NSBezierPath {
        let d: CGFloat = inside ? 1.25 : -1.5
        return NSBezierPath(roundedRect: ringRect.insetBy(dx: d, dy: d), xRadius: inside ? 4 : 5, yRadius: inside ? 4 : 5)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let path = path
        path.lineWidth = 2.5
        SLTheme.focusRing.setStroke()
        path.stroke()
    }
}

/// Rows for a run of items: which row each lands on when laid out left to right.
enum RowFlow {
    /// Greedy left-to-right flow: the row each of `widths` lands on, `spacing` apart, in
    /// `available` points (an item wider than that gets a row to itself).
    static func greedy(_ widths: [CGFloat], spacing: CGFloat, available: CGFloat) -> [Int] {
        var rows: [Int] = [], row = 0, x: CGFloat = 0
        for w in widths {
            if x > 0, x + spacing + w > available { row += 1; x = 0 }
            x += (x > 0 ? spacing : 0) + w
            rows.append(row)
        }
        return rows
    }

    /// `greedy` with its rows evened out: as few rows as filling each greedily, but filled to the
    /// narrowest width that still allows that, so no row is left holding one stray item.
    static func balanced(_ widths: [CGFloat], spacing: CGFloat, available: CGFloat) -> [Int] {
        let first = greedy(widths, spacing: spacing, available: available)
        let lastRow = first.last ?? 0
        // `hi` always fits in `lastRow + 1` rows; search whole points down to the widest item.
        var lo = (widths.max() ?? 0).rounded(.up) - 1, hi = available
        guard lastRow > 0, lo < hi else { return first }
        while hi - lo > 1 {
            let mid = ((lo + hi) / 2).rounded(.down)
            if (greedy(widths, spacing: spacing, available: mid).last ?? 0) <= lastRow { hi = mid } else { lo = mid }
        }
        return greedy(widths, spacing: spacing, available: hi)
    }
}
