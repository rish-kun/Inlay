import AppKit
import Recognition
import SnaplineUI

/// The review after a redaction, in a popover: what was hidden, by kind, each with a checkbox.
/// Unchecking a kind or one item shows it again (one undo step); checking hides it again.
/// Items show only their masked previews ("sk-…9f2a"), so the list is safe on a shared screen.
@MainActor
final class RedactionReviewView: NSView {
    struct Entry: Equatable {
        var kind: SensitiveKind
        var preview: String
        var on: Bool
    }

    /// Items (indices into the entries) to hide (true) or show again (false).
    var onToggle: (([Int], Bool) -> Void)?

    private(set) var entries: [Entry]
    private(set) var kindBoxes: [(kind: SensitiveKind, box: SLCheckbox, count: SLLabel)] = []
    private(set) var itemBoxes: [Int: SLCheckbox] = [:]
    private let heading = SLLabel("", style: .title)
    /// A long list stops after this many items per kind; the rest follow their kind's checkbox.
    static let itemsPerKind = 6
    static let width: CGFloat = 236

    init(entries: [Entry]) {
        self.entries = entries
        super.init(frame: .zero)
        build()
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// The checkboxes follow `on` (the document changed: an undo, a redo, a toggle).
    func update(on: [Bool]) {
        guard on.count == entries.count else { return }
        for i in entries.indices { entries[i].on = on[i] }
        refresh()
    }

    private func build() {
        let note = SLLabel("Uncheck anything that can stay visible.", style: .small)
        note.color = SLTheme.info
        var rows: [NSView] = [heading, note, gap(4)]
        // In Settings ▸ Privacy's order, so the two lists read alike.
        let kinds = SensitiveKind.allCases.filter { k in entries.contains { $0.kind == k } }
        for (n, kind) in kinds.enumerated() {
            if n > 0 { rows.append(gap(6)) }
            let indices = entries.indices.filter { entries[$0].kind == kind }
            let box = SLCheckbox(title: kind.title)
            let count = SLLabel("\(indices.count)", style: .info)
            count.color = SLTheme.info
            box.onChange = { [weak self] on in self?.onToggle?(indices, on) }
            kindBoxes.append((kind, box, count))
            rows.append(row([box, count], indent: 0))
            for i in indices.prefix(Self.itemsPerKind) {
                let item = SLCheckbox(title: entries[i].preview)
                item.setAccessibilityHelp("\(kind.title): hidden while checked")
                item.onChange = { [weak self] on in self?.onToggle?([i], on) }
                itemBoxes[i] = item
                rows.append(row([item], indent: 22))
            }
            if indices.count > Self.itemsPerKind {
                let more = SLLabel("and \(indices.count - Self.itemsPerKind) more", style: .small)
                more.color = SLTheme.info
                rows.append(row([more], indent: 45))
            }
        }
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            widthAnchor.constraint(equalToConstant: Self.width),
        ])
    }

    /// A row as wide as the list, `indent` in; a kind's count sits at the trailing end.
    private func row(_ views: [NSView], indent: CGFloat) -> NSView {
        let r = NSStackView(views: views)
        r.orientation = .horizontal
        r.spacing = 8
        r.edgeInsets = NSEdgeInsets(top: 0, left: indent, bottom: 0, right: 0)
        r.distribution = views.count > 1 ? .equalSpacing : .fill
        r.widthAnchor.constraint(equalToConstant: Self.width - 16).isActive = true
        return r
    }

    private func gap(_ h: CGFloat) -> NSView {
        let v = NSView()
        v.heightAnchor.constraint(equalToConstant: h).isActive = true
        return v
    }

    private func refresh() {
        let hidden = entries.filter(\.on).count
        heading.text = hidden == entries.count ? Self.hiddenText(hidden) : "\(hidden) of \(entries.count) hidden"
        for (kind, box, _) in kindBoxes {
            // A kind reads as hidden while any of its items is.
            box.isOn = entries.contains { $0.kind == kind && $0.on }
        }
        for (i, box) in itemBoxes { box.isOn = entries[i].on }
    }

    static func hiddenText(_ n: Int) -> String { n == 1 ? "1 item hidden" : "\(n) items hidden" }
}
