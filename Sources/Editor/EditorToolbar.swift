import AppKit
import Annotations

extension NSColor {
    /// Shottr's toolbar text colours.
    static let toolbarLabel = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0xD0 / 255, green: 0xD0 / 255, blue: 0xD0 / 255, alpha: 1)
        : NSColor(srgbRed: 0x28 / 255, green: 0x28 / 255, blue: 0x28 / 255, alpha: 1) }
    static let toolbarInfo = NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0xA2 / 255, green: 0xA2 / 255, blue: 0xA2 / 255, alpha: 1)
        : NSColor(srgbRed: 0x74 / 255, green: 0x74 / 255, blue: 0x74 / 255, alpha: 1) }
}

/// The editor's top bar, left to right: Copy/Save/Pin · drag-out handle · tools · info.
@MainActor
final class EditorToolbar: NSObject, NSToolbarDelegate {
    enum Action: Int { case copy, save, pin }

    var onAction: ((Action) -> Void)?
    var onTool: ((Tool) -> Void)?

    let actions = NSSegmentedControl()
    let tools = NSSegmentedControl()
    let dragHandle = DragHandleView()
    private let swatch = NSView()
    private let hexLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let zoomLabel = NSTextField(labelWithString: "")
    private lazy var infoStack = NSStackView(views: [swatch, hexLabel, sizeLabel, zoomLabel])

    private static let actionsID = NSToolbarItem.Identifier("actions")
    private static let dragID = NSToolbarItem.Identifier("drag")
    private static let toolsID = NSToolbarItem.Identifier("tools")
    private static let infoID = NSToolbarItem.Identifier("info")

    override init() {
        super.init()
        actions.segmentCount = 3
        actions.trackingMode = .momentary
        for (i, (symbol, tip)) in [("doc.on.doc", "Copy (Esc or ⌘C)"), ("square.and.arrow.down", "Save (⌘S)"), ("pin", "Pin to Screen (⌘P)")].enumerated() {
            actions.setImage(NSImage(systemSymbolName: symbol, accessibilityDescription: tip), forSegment: i)
            actions.setToolTip(tip, forSegment: i)
            actions.setWidth(30, forSegment: i)
        }
        actions.setEnabled(false, forSegment: Action.pin.rawValue)   // pinning arrives in phase 2
        actions.target = self
        actions.action = #selector(actionClicked)

        tools.segmentCount = Tool.allCases.count
        tools.trackingMode = .selectOne
        for (i, t) in Tool.allCases.enumerated() {
            tools.setImage(NSImage(systemSymbolName: t.symbolName, accessibilityDescription: t.title), forSegment: i)
            tools.setToolTip("\(t.title) (\(t.key))", forSegment: i)
            tools.setWidth(30, forSegment: i)
        }
        tools.selectedSegment = 0
        tools.target = self
        tools.action = #selector(toolClicked)

        swatch.wantsLayer = true
        swatch.layer?.cornerRadius = 3
        swatch.layer?.borderWidth = 0.5
        swatch.layer?.borderColor = NSColor.separatorColor.cgColor
        swatch.widthAnchor.constraint(equalToConstant: 12).isActive = true
        swatch.heightAnchor.constraint(equalToConstant: 12).isActive = true
        for l in [hexLabel, sizeLabel, zoomLabel] {
            l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            l.textColor = .toolbarInfo
        }
        infoStack.spacing = 8
        infoStack.setCustomSpacing(4, after: swatch)
    }

    func select(_ tool: Tool) {
        tools.selectedSegment = Tool.allCases.firstIndex(of: tool) ?? 0
    }

    func setInfo(color: RGBAColor?, hex: String?, size: CGSize, zoom: CGFloat) {
        swatch.layer?.backgroundColor = color?.cgColor
        swatch.isHidden = color == nil
        hexLabel.stringValue = hex.map { "\($0)  Tab to copy" } ?? ""
        sizeLabel.stringValue = "\(Int(size.width))×\(Int(size.height))px"
        zoomLabel.stringValue = "\(Int((zoom * 100).rounded()))%"
    }

    @objc private func actionClicked() {
        if let a = Action(rawValue: actions.selectedSegment) { onAction?(a) }
    }

    @objc private func toolClicked() {
        onTool?(Tool.allCases[tools.selectedSegment])
    }

    // MARK: NSToolbarDelegate

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.actionsID, Self.dragID, Self.toolsID, .flexibleSpace, Self.infoID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case Self.actionsID: item.view = actions
        case Self.dragID:
            item.view = dragHandle
            item.toolTip = "Drag the image into another app"
        case Self.toolsID: item.view = tools
        case Self.infoID: item.view = infoStack
        default: return nil
        }
        return item
    }
}

/// The toolbar's drag-out grip. Task 12 makes it a drag source.
@MainActor
final class DragHandleView: NSView {
    var onDragStart: ((NSEvent) -> Void)?
    private let icon = NSImageView(image: NSImage(systemSymbolName: "hand.draw", accessibilityDescription: "Drag out")!)

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 22))
        icon.contentTintColor = .toolbarLabel
        icon.frame = bounds.insetBy(dx: 3, dy: 2)
        addSubview(icon)
        widthAnchor.constraint(equalToConstant: 26).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) { onDragStart?(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}
