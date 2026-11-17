import AppKit
import Annotations

/// In-place text entry for the Text tool. The text view is AppKit's text engine, styled to
/// look exactly like the finished annotation; when editing ends it becomes an `EditOp`.
@MainActor
final class TextEditingController: NSObject, NSTextViewDelegate {
    let textView = AnnotationTextView()
    let existing: Annotation?
    private let origin: CGPoint
    private let style: AnnotationStyle
    private weak var canvas: CanvasView?
    private var topLeft: CGPoint = .zero
    var onFinish: ((EditOp?) -> Void)?
    /// The text as it is being typed, as an annotation and as the entry box covers it (image
    /// pixels, caret included): the canvas grows to take both in.
    var onChange: ((Annotation, CGRect) -> Void)?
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
        textView.font = font
        textView.textColor = NSColor(cgColor: self.style.color.cgColor)
        textView.insertionPointColor = NSColor(cgColor: self.style.color.cgColor) ?? .labelColor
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
        let text = textView.string
        textView.removeFromSuperview()
        if let existing { canvas?.layer(for: existing.id)?.container.isHidden = false }
        let op: EditOp?
        if let existing {
            if text.isEmpty {
                op = .remove(existing)
            } else if case .text(_, let old) = existing.shape, old == text {
                op = nil
            } else {
                var updated = existing
                updated.shape = .text(origin: origin, string: text)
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
