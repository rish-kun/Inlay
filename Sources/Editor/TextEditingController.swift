import AppKit
import Annotations

/// In-place text entry for the Text tool. The text view is AppKit's text engine, styled to
/// look exactly like the finished annotation; when editing ends it becomes an `EditOp`.
@MainActor
final class TextEditingController: NSObject, NSTextViewDelegate {
    let textView = AnnotationTextView()
    let existing: Annotation?
    private let origin: CGPoint
    /// The text's style; the options panel can change it while it's typed (`restyle`).
    private(set) var style: AnnotationStyle
    private weak var canvas: CanvasView?
    private var topLeft: CGPoint = .zero
    var onFinish: ((EditOp?) -> Void)?
    /// The text as it is being typed, as an annotation and as the entry box covers it (image
    /// pixels, caret included): the canvas grows to take both in.
    var onChange: ((Annotation, CGRect) -> Void)?
    /// The text as it will look, drawn by the canvas under the entry while a background or outline
    /// style is typed (the entry's own glyphs are clear then: it shows the caret and selection); nil to hide it.
    var onPreview: ((Annotation?) -> Void)?
    private var finished = false
    /// The live annotation's id: the edited one's, so it stands in for it.
    private let liveID: UUID

    /// `origin` is the text box's top-left in image pixels.
    init(canvas: CanvasView, origin: CGPoint, style: AnnotationStyle, existing: Annotation?) {
        self.canvas = canvas
        self.origin = origin
        self.style = existing?.style ?? style
        self.existing = existing
        liveID = existing?.id ?? UUID()
        super.init()
        let font = NSFont.systemFont(ofSize: self.style.fontSize)
        applyStyle()
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        // Free to grow with the text (the default maximum is the first frame's 20 pt).
        textView.maxSize = NSSize(width: 100_000, height: 100_000)
        textView.focusRingType = .none
        textView.delegate = self
        if case .text(_, let string)? = existing?.shape { textView.string = string }
        textView.onCommit = { [weak self] in self?.finish() }

        topLeft = canvas.viewPoint(fromImage: origin)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        textView.frame = NSRect(x: topLeft.x, y: topLeft.y - lineHeight, width: max(20, font.pointSize), height: lineHeight)
        canvas.addSubview(textView)
        textView.sizeToFit()
        keepTopLeft()
        if let existing { canvas.layer(for: existing.id)?.container.isHidden = true }
        canvas.window?.makeFirstResponder(textView)
    }

    private func applyStyle() {
        textView.font = NSFont.systemFont(ofSize: style.fontSize)
        let color = NSColor(cgColor: style.color.cgColor) ?? .labelColor
        let ink: NSColor = style.color.prefersDarkText ? .black : .white
        textView.textColor = style.text == .plain ? color : .clear
        textView.insertionPointColor = style.text == .background ? ink : color
    }

    /// The options changed while the text is typed: it takes them at once.
    func restyle(_ s: AnnotationStyle) {
        guard s != style, !finished else { return }
        style = s
        applyStyle()
        textView.sizeToFit()
        refit()
    }

    func textDidChange(_ notification: Notification) {
        textView.sizeToFit()
        refit()
    }

    /// Reports the text so far (`onChange`), then keeps the box's top-left on its image point,
    /// which moves in the view when the canvas grows left or up.
    func refit() {
        // Empty, it still takes a line: the caret's.
        let string = textView.string.isEmpty ? "W" : textView.string
        if let canvas {
            let box = CGRect(origin: origin, size: CGSize(width: (textView.frame.width + 2) * canvas.scale, height: textView.frame.height * canvas.scale))
            onChange?(Annotation(id: liveID, shape: .text(origin: origin, string: string), style: style), box)
            topLeft = canvas.viewPoint(fromImage: origin)
        }
        let shown = style.text != .plain && !textView.string.isEmpty
        onPreview?(shown ? Annotation(id: liveID, shape: .text(origin: origin, string: textView.string), style: style) : nil)
        keepTopLeft()
    }

    private func keepTopLeft() {
        var f = textView.frame
        f.size.width = max(f.width, 20)
        f.origin = CGPoint(x: topLeft.x, y: topLeft.y - f.height)
        textView.frame = f
    }

    /// Ends editing and reports the resulting op (nil when nothing changed).
    func finish() {
        guard !finished else { return }
        finished = true
        // Only spaces and new lines is no text: nothing to see, but it could still be clicked.
        let typed = textView.string
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : typed
        textView.removeFromSuperview()
        onPreview?(nil)
        if let existing { canvas?.layer(for: existing.id)?.container.isHidden = false }
        let op: EditOp?
        if let existing {
            if text.isEmpty {
                op = .remove(existing)
            } else if case .text(_, let old) = existing.shape, old == text, existing.style == style {
                op = nil
            } else {
                var updated = existing
                updated.shape = .text(origin: origin, string: text)
                updated.style = style
                op = .update(old: existing, new: updated)
            }
        } else {
            op = text.isEmpty ? nil : .add(Annotation(id: UUID(), shape: .text(origin: origin, string: text), style: style))
        }
        onFinish?(op)
    }
}

/// Esc and ⌘Return finish editing; Return inserts a new line.
final class AnnotationTextView: NSTextView {
    var onCommit: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let returnKey = event.keyCode == 36 || event.keyCode == 76
        if event.keyCode == 53 || (returnKey && event.modifierFlags.contains(.command)) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { DispatchQueue.main.async { [weak self] in self?.onCommit?() } }
        return ok
    }
}
