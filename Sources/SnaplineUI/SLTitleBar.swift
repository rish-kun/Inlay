import AppKit

/// Snapline's own title bar: the system titlebar is made transparent (traffic lights kept,
/// re-centred vertically) and this view draws the bar and hosts kit controls.
public final class SLTitleBar: NSView {
    /// How far the traffic lights sit right of where AppKit puts them, as in Shottr.
    public nonisolated static let trafficLightsShift: CGFloat = 9
    /// Where the leading controls start: clear of the (shifted) traffic lights.
    public nonisolated static let trafficLightsInset: CGFloat = 84 + trafficLightsShift

    private let leading = NSStackView()
    /// The leading stack, for custom spacing between groups.
    public var leadingStack: NSStackView { leading }
    private let center = NSStackView()
    private let trailing = NSStackView()
    private let bottomLine = SLSeparator()
    private var observers: [NSObjectProtocol] = []
    /// Each traffic light's x before it was shifted, so repeated layouts don't move it further.
    private var trafficLightX: [NSWindow.ButtonType: CGFloat] = [:]

    public init(leading l: [NSView], center c: [NSView], trailing t: [NSView]) {
        super.init(frame: .zero)
        for (stack, views) in [(leading, l), (center, c), (trailing, t)] {
            views.forEach(stack.addArrangedSubview)
            stack.spacing = 8
            stack.orientation = .horizontal
            stack.alignment = .centerY
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
        }
        bottomLine.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomLine)
        // The centre group yields to a wide leading group rather than capping it at the midline.
        let centered = center.centerXAnchor.constraint(equalTo: centerXAnchor)
        centered.priority = .defaultLow
        // The gaps between groups never hold the window open (the host re-fits its items on resize instead).
        let gaps = [center.leadingAnchor.constraint(greaterThanOrEqualTo: leading.trailingAnchor, constant: 10),
                    trailing.leadingAnchor.constraint(greaterThanOrEqualTo: center.trailingAnchor, constant: 10)]
        for g in gaps { g.priority = .init(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 10) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: SLTheme.titleBarHeight),
            leading.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.trafficLightsInset),
            leading.centerYAnchor.constraint(equalTo: centerYAnchor),
            centered,
            center.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
            bottomLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomLine.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomLine.heightAnchor.constraint(equalToConstant: 1),
        ] + gaps)
    }

    public required init?(coder: NSCoder) { fatalError("not used") }

    public override var mouseDownCanMoveWindow: Bool { true }
    public override func viewDidChangeEffectiveAppearance() { needsDisplay = true }

    public override func draw(_ dirtyRect: NSRect) {
        SLTheme.barBackground.setFill()
        bounds.fill()
    }

    /// Double-clicking the bar zooms the window, like a native title bar.
    public override func mouseUp(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil) }
    }

    /// Configures `window` for a kit title bar and pins a new bar to the top of its content view.
    @discardableResult
    public static func install(in window: NSWindow, leading: [NSView], center: [NSView], trailing: [NSView]) -> SLTitleBar {
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbar = nil
        let bar = SLTitleBar(leading: leading, center: center, trailing: trailing)
        bar.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
        bar.watch(window)
        return bar
    }

    private func watch(_ window: NSWindow) {
        let nc = NotificationCenter.default
        for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(nc.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.centerTrafficLights() }
            })
        }
        centerTrafficLights()
    }

    public override func layout() {
        super.layout()
        centerTrafficLights()
    }

    /// Moves the close/minimise/zoom buttons to the vertical centre of the taller bar, and
    /// `trafficLightsShift` right.
    private func centerTrafficLights() {
        guard let window, !window.styleMask.contains(.fullScreen),
              let close = window.standardWindowButton(.closeButton),
              let container = close.superview?.superview else { return }
        let h = SLTheme.titleBarHeight
        var f = container.frame
        f.size.height = h
        f.origin.y = window.frame.height - h
        container.frame = f
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let b = window.standardWindowButton(kind) else { continue }
            let x = trafficLightX[kind] ?? b.frame.minX
            trafficLightX[kind] = x
            b.setFrameOrigin(NSPoint(x: x + Self.trafficLightsShift, y: (h - b.frame.height) / 2))
        }
    }
}
