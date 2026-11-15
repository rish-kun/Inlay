import AppKit
import Annotations
import Imaging
import SnaplineUI

/// The editor's top bar, laid out like Shottr's: wordmark · Copy | Save | Pin · drag-out
/// handle · tools … colour under the cursor, image size and zoom as two-line readouts.
/// Built from SnaplineUI controls and hosted in an `SLTitleBar`.
@MainActor
final class EditorToolbar {
    enum Action: Int { case copy, save, pin }

    var onAction: ((Action) -> Void)?
    var onTool: ((Tool) -> Void)?
    var onAddCapture: (() -> Void)?
    var onPasteImage: (() -> Void)?

    /// The tool strip, in Shottr's order (Select & Crop first).
    nonisolated static let entries: [ToolbarEntry] = [
        .tool(.crop), .tool(.arrow), .tool(.text), .tool(.ruler), .tool(.rectangle), .tool(.backdrop), .tool(.freehand),
        .tool(.magnifier), .addCapture, .tool(.blur), .tool(.highlighter), .tool(.spotlight), .tool(.counter),
        .tool(.oval), .tool(.line), .pasteImage,
    ]

    let wordmark = SLWordmark()
    let actions = SLSegmentedBar(items: [
        .init(icon: .copy, toolTip: "Copy (Esc or ⌘C)"),
        .init(icon: .save, toolTip: "Save (⌘S)"),
        .init(icon: .pin, toolTip: "Pin to Screen (⌘P)"),
    ], mode: .momentary, look: .toolbar)
    let tools = SLSegmentedBar(items: EditorToolbar.entries.map(\.item), mode: .selectOne, look: .toolbar)
    let dragHandle = DragHandleView()
    private let swatch = SLSwatch(color: .black, side: 22)
    let colorInfo = SLInfoItem(value: "#000000", caption: "Tab to copy")
    let sizeInfo = SLInfoItem(caption: "Image size")
    /// Contrast inside the selection box; shown only while there is one.
    let contrastInfo = SLInfoItem(caption: "WCAG contrast")
    let zoomInfo = SLInfoItem(caption: "Zoom")

    init() {
        actions.showsDividers = true
        actions.setEnabled(false, at: Action.pin.rawValue)   // pinning arrives in phase 2
        actions.onChange = { [weak self] i in if let a = Action(rawValue: i) { self?.onAction?(a) } }
        tools.onChange = { [weak self] i in
            guard let self else { return }
            switch Self.entries[i] {
            case .tool(let t): onTool?(t)
            case .addCapture: onAddCapture?()
            case .pasteImage: onPasteImage?()
            }
        }
        swatch.isEnabled = false
    }

    /// Installs the bar into `window` and returns it (for layout below it).
    func install(in window: NSWindow) -> SLTitleBar {
        contrastInfo.isHidden = true
        let info = NSStackView(views: [swatch, colorInfo, contrastInfo, sizeInfo, zoomInfo])
        info.spacing = 24
        info.setCustomSpacing(6, after: swatch)
        // As the window narrows, the readouts give way: zoom first, then size, then colour.
        info.detachesHiddenViews = true
        info.setVisibilityPriority(.init(300), for: zoomInfo)
        info.setVisibilityPriority(.init(400), for: sizeInfo)
        info.setVisibilityPriority(.init(500), for: colorInfo)
        info.setVisibilityPriority(.init(500), for: swatch)
        info.setClippingResistancePriority(.defaultLow, for: .horizontal)
        let bar = SLTitleBar.install(in: window, leading: [wordmark, actions, dragHandle, tools], center: [], trailing: [info])
        bar.leadingStack.setCustomSpacing(18, after: wordmark)
        bar.leadingStack.setCustomSpacing(10, after: actions)
        bar.leadingStack.setCustomSpacing(12, after: dragHandle)
        return bar
    }

    func select(_ tool: Tool) {
        tools.selectedIndex = Self.entries.firstIndex(of: .tool(tool)) ?? 0
    }

    func setEnabled(_ enabled: Bool, _ entry: ToolbarEntry) {
        if let i = Self.entries.firstIndex(of: entry) { tools.setEnabled(enabled, at: i) }
    }

    /// Shows `label` (e.g. "4.6:1") under the measure's name, or hides the readout.
    func setContrast(_ label: String?, mode: ContrastMode) {
        contrastInfo.isHidden = label == nil
        if let label {
            contrastInfo.value = label
            contrastInfo.caption = mode == .wcag ? "WCAG contrast" : "APCA contrast"
        }
    }

    /// Updates the readouts. A nil colour (cursor off the image) keeps the last one shown.
    func setInfo(color: RGBAColor?, hex: String?, size: CGSize, zoom: CGFloat) {
        if let color, let hex {
            swatch.color = NSColor(cgColor: color.cgColor) ?? .black
            colorInfo.value = hex
        }
        sizeInfo.value = "\(Int(size.width))×\(Int(size.height))px"
        zoomInfo.value = "\(Int((zoom * 100).rounded()))%"
    }
}

extension ToolbarEntry {
    var item: SLSegmentedBar.Item {
        switch self {
        case .tool(let t): .init(icon: t.icon, toolTip: t.toolTip)
        case .addCapture: .init(icon: .addCapture, toolTip: "Add Capture", momentary: true)
        case .pasteImage: .init(icon: .pasteImage, toolTip: "Paste Image", momentary: true)
        }
    }
}

extension Tool {
    var icon: SLIcon {
        switch self {
        case .crop: .select
        case .arrow: .arrow
        case .text: .text
        case .ruler: .ruler
        case .rectangle: .rectangle
        case .backdrop: .backdrop
        case .freehand: .freehand
        case .magnifier: .magnifier
        case .blur: .blur
        case .highlighter: .highlighter
        case .spotlight: .spotlight
        case .counter: .counter
        case .oval: .oval
        case .line: .line
        }
    }
}

/// The top bar's drag-out grip: a page between two dotted grips, as in Shottr.
@MainActor
final class DragHandleView: SLControl {
    var onDragStart: ((NSEvent) -> Void)?
    static let size = NSSize(width: 34, height: 28)

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        toolTip = "Drag the image into another app"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { Self.size }
    override func mouseDragged(with event: NSEvent) { onDragStart?(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func draw(_ dirtyRect: NSRect) {
        if let fill = stateFill() {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6.5, yRadius: 6.5).fill()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let page: CGFloat = 18
        SLIcon.document.draw(in: CGRect(x: bounds.midX - page / 2, y: bounds.midY - page / 2, width: page, height: page),
                             color: SLTheme.label, context: ctx)
        SLTheme.label.withAlphaComponent(0.55).setFill()
        for x in [3.5, 6.5, bounds.width - 6.5, bounds.width - 3.5] as [CGFloat] {
            for dy in [-4, 0, 4] as [CGFloat] {
                NSBezierPath(ovalIn: CGRect(x: x - 0.9, y: bounds.midY + dy - 0.9, width: 1.8, height: 1.8)).fill()
            }
        }
    }
}
