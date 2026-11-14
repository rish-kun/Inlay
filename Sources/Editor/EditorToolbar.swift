import AppKit
import Annotations
import SnaplineUI

/// The editor's top bar, left to right: Copy/Save/Pin · drag-out handle · tools … info.
/// Built from SnaplineUI controls and hosted in an `SLTitleBar`.
@MainActor
final class EditorToolbar {
    enum Action: Int { case copy, save, pin }

    var onAction: ((Action) -> Void)?
    var onTool: ((Tool) -> Void)?

    let actions = SLSegmentedBar(items: [
        .init(icon: .copy, toolTip: "Copy (Esc or ⌘C)"),
        .init(icon: .save, toolTip: "Save (⌘S)"),
        .init(icon: .pin, toolTip: "Pin to Screen (⌘P)"),
    ], mode: .momentary)
    let tools = SLSegmentedBar(items: Tool.allCases.map { .init(icon: $0.icon, toolTip: "\($0.title) (\($0.key))") }, mode: .selectOne)
    let dragHandle = DragHandleView()
    private let swatch = SLSwatch(color: .clear, side: 14)
    private let hexLabel = SLLabel("", style: .info)
    private let sizeLabel = SLLabel("", style: .info)
    private let zoomLabel = SLLabel("", style: .info)

    init() {
        actions.setEnabled(false, at: Action.pin.rawValue)   // pinning arrives in phase 2
        actions.onChange = { [weak self] i in if let a = Action(rawValue: i) { self?.onAction?(a) } }
        tools.onChange = { [weak self] i in self?.onTool?(Tool.allCases[i]) }
        swatch.isEnabled = false
    }

    /// Installs the bar into `window` and returns it (for layout below it).
    func install(in window: NSWindow) -> SLTitleBar {
        let info = NSStackView(views: [swatch, hexLabel, sizeLabel, zoomLabel])
        info.spacing = 8
        info.setCustomSpacing(4, after: swatch)
        return SLTitleBar.install(in: window, leading: [actions, dragHandle, tools], center: [], trailing: [info])
    }

    func select(_ tool: Tool) {
        tools.selectedIndex = Tool.allCases.firstIndex(of: tool) ?? 0
    }

    func setInfo(color: RGBAColor?, hex: String?, size: CGSize, zoom: CGFloat) {
        swatch.color = color.flatMap { NSColor(cgColor: $0.cgColor) } ?? .clear
        swatch.isHidden = color == nil
        hexLabel.text = hex.map { "\($0)  Tab to copy" } ?? ""
        sizeLabel.text = "\(Int(size.width))×\(Int(size.height))px"
        zoomLabel.text = "\(Int((zoom * 100).rounded()))%"
    }
}

extension Tool {
    var icon: SLIcon {
        switch self {
        case .arrow: .arrow
        case .text: .text
        case .rectangle: .rectangle
        case .freehand: .freehand
        case .oval: .oval
        case .line: .line
        case .crop: .crop
        }
    }
}

/// The top bar's drag-out grip. Task 12 makes it a drag source.
@MainActor
final class DragHandleView: SLControl {
    var onDragStart: ((NSEvent) -> Void)?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: SLTheme.controlHeight, height: SLTheme.controlHeight))
        toolTip = "Drag the image into another app"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: SLTheme.controlHeight, height: SLTheme.controlHeight) }
    override func mouseDragged(with event: NSEvent) { onDragStart?(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func draw(_ dirtyRect: NSRect) {
        if let fill = stateFill() {
            fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: SLTheme.cornerRadius, yRadius: SLTheme.cornerRadius).fill()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let inset = (bounds.width - SLTheme.iconSize) / 2
        SLIcon.drag.draw(in: bounds.insetBy(dx: inset, dy: inset), color: SLTheme.label, context: ctx)
    }
}
