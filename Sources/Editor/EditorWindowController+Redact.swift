import AppKit
import Annotations
import Recognition
import SnaplineUI

/// Image ▸ Redact Sensitive Info (and the Blur tool's Redact button): reads the screenshot on
/// device (the OCR helper; nothing leaves the Mac), finds emails, keys, card numbers and the
/// rest (`SensitiveText`), and covers each with a conceal in the redaction style, all as one undo
/// step. A toast says how many, with Undo; a popover lists them by kind to show any again.
extension EditorWindowController {
    var redaction: RedactionState {
        if let r = redactionStore { return r }
        let r = RedactionState()
        redactionStore = r
        return r
    }

    /// Whether a scan is running (a second Redact, or an output waiting on one, is ignored meanwhile).
    var isRedacting: Bool { redactionStore?.task != nil }

    // MARK: Finding

    /// What `kinds` finds in the image, inside the crop, each marked if a conceal already hides it.
    func findSensitive(kinds: Set<SensitiveKind>) async throws(ScriptError) -> [(finding: SensitiveFinding, hidden: Bool)] {
        finishTextEditing()
        let base = baseImage
        // Cancelling the task stops the helper.
        let read = await OCRProcess.sensitiveFindings(base, kinds: kinds)
        if Task.isCancelled { throw .cancelled }
        guard let found = read else { throw .failed("The image couldn't be read") }
        guard baseImage === base else { throw .failed("The image changed while it was being read") }
        let crop = editorDocument.cropRect
        return found.filter { $0.box.intersects(crop) }.map { ($0, isHidden($0.box)) }
    }

    /// Mostly (90%) under one blur, pixelate or erase already, or under a text-only one's words.
    func isHidden(_ box: CGRect) -> Bool {
        let area = box.width * box.height
        guard area > 0 else { return true }
        func covered(_ r: CGRect) -> CGFloat { let i = r.intersection(box); return i.isNull ? 0 : i.width * i.height }
        return editorDocument.annotations.contains { a in
            guard case .conceal(let r, let mode, let regions) = a.shape else { return false }
            let c = mode.isTextOnly ? regions.reduce(0) { $0 + covered($1) } : covered(r)
            return c >= area * 0.9
        }
    }

    /// The conceal mode a redaction draws: `style`, else Settings', else the Blur tool's.
    func redactionMode(_ style: RedactionStyle? = nil) -> ConcealMode {
        (style ?? preferences.redaction.style ?? RedactionStyle(currentStyle.conceal)).mode
    }

    /// A conceal over `finding`, in `mode`, at least medium strength: a light blur over small text
    /// can still be read.
    func redactionAnnotation(_ finding: SensitiveFinding, mode: ConcealMode) -> Annotation? {
        var s = currentStyle
        s.conceal = mode
        s.sizeStep = max(s.sizeStep, 3)
        let a = Annotation(id: UUID(), shape: .conceal(finding.box, mode: mode, regions: []), style: s)
        return AnnotationGeometry.clampedToImage(a, imageRect: imageBounds)
    }

    /// Adds `annotations` as one undo step and remembers them for the review and the toast's Undo.
    func applyRedaction(_ items: [RedactionState.Item]) {
        guard !items.isEmpty else { return }
        closeRedactionReview()
        editorDocument.apply(group: items.map { .add($0.annotation) })
        let r = redaction
        r.items = items
        r.depthAfter = editorDocument.undoDepth
        documentChanged()
    }

    // MARK: Scripting

    /// Finds sensitive text of `kinds` and, unless `dryRun`, hides each finding not already hidden
    /// with a conceal in `style` (nil: Settings', else the Blur tool's), all as one undo step.
    /// Quiet, as every scripted edit is: no toast, no popover.
    public func scriptRedact(kinds: Set<SensitiveKind>, style: RedactionStyle?, dryRun: Bool) async throws(ScriptError) -> [RedactionFinding] {
        let found = try await findSensitive(kinds: kinds)
        let mode = redactionMode(style)
        var out: [RedactionFinding] = []
        var items: [RedactionState.Item] = []
        for (finding, hidden) in found {
            let a = dryRun || hidden ? nil : redactionAnnotation(finding, mode: mode)
            if let a { items.append(.init(finding: finding, annotation: a)) }
            out.append(RedactionFinding(finding: finding, annotation: a, alreadyHidden: hidden))
        }
        if !dryRun { applyRedaction(items) }
        return out
    }

    // MARK: The menu item and the button

    /// Image ▸ Redact Sensitive Info (⇧⌘B).
    @objc func redactSensitiveInfo(_ sender: Any?) {
        redactInteractively(kinds: preferences.redaction.kinds)
    }

    /// Looks, hides, then says so: a toast with Undo and the review popover. The task gives the
    /// last message shown (tests read it there: the toast's observer is shared by every test).
    @discardableResult
    func redactInteractively(kinds: Set<SensitiveKind>, then output: (@MainActor () -> Void)? = nil) -> Task<String?, Never>? {
        guard !isRedacting else { return nil }
        guard !kinds.isEmpty else {
            Toast.show("Choose what to look for in Settings ▸ Privacy", kind: .info)
            output?()
            return nil
        }
        Toast.show("Looking for sensitive info…", kind: .progress)
        let r = redaction
        let task = Task { [weak self] () -> String? in
            defer { r.task = nil }
            guard let self else { return nil }
            @MainActor func say(_ text: String, _ kind: Toast.Kind, action: Toast.Action? = nil) -> String {
                Toast.show(text, kind: kind, action: action)
                return text
            }
            let found: [(finding: SensitiveFinding, hidden: Bool)]
            do throws(ScriptError) { found = try await findSensitive(kinds: kinds) } catch {
                // An output waiting on this doesn't go ahead unchecked.
                return error == .cancelled ? nil : say("Couldn't check the image for sensitive info", .error)
            }
            r.scannedBase = baseImage
            let mode = redactionMode()
            let items = found.filter { !$0.hidden }.compactMap { f in redactionAnnotation(f.finding, mode: mode).map { RedactionState.Item(finding: f.finding, annotation: $0) } }
            guard !items.isEmpty else {
                let text = say(found.isEmpty ? "Nothing sensitive found" : "Nothing new to redact", .info)
                output?()
                return text
            }
            applyRedaction(items)
            let text = say(Self.redactedText(items.count), .success,
                           action: Toast.Action("Undo", spokenHint: "Command-Z also undoes it") { [weak self] in self?.undoRedaction() })
            // An output goes on at once (its own toast follows); otherwise the review opens.
            if let output { output() } else { showRedactionReview() }
            return text
        }
        r.task = task
        return task
    }

    static func redactedText(_ n: Int) -> String { n == 1 ? "Redacted 1 item" : "Redacted \(n) items" }

    /// The toast's Undo: the redaction's own step when it is still the last change, else (the user
    /// went on editing) just its conceals that remain, as a step of its own, so later edits stay.
    func undoRedaction() {
        guard let r = redactionStore, !r.items.isEmpty else { return }
        closeRedactionReview()
        let ids = Set(r.items.map(\.annotation.id))
        if editorDocument.undoDepth == r.depthAfter, case .add(let a)? = editorDocument.nextUndo, ids.contains(a.id) {
            editorUndo(nil)
        } else {
            let present = editorDocument.annotations.filter { ids.contains($0.id) }
            guard !present.isEmpty else { return }
            editorDocument.apply(group: present.map { .remove($0) })
            documentChanged()
        }
    }

    // MARK: Review

    /// Which of the last redaction's conceals are in the document now.
    var redactionItemsOn: [Bool] {
        guard let r = redactionStore else { return [] }
        let present = Set(editorDocument.annotations.map(\.id))
        return r.items.map { present.contains($0.annotation.id) }
    }

    /// The review popover, under the Blur tool's Redact button when it shows, else at the canvas's top right.
    func showRedactionReview() {
        guard let r = redactionStore, !r.items.isEmpty, window?.isVisible == true else { return }
        let on = redactionItemsOn
        let view = RedactionReviewView(entries: r.items.indices.map { .init(kind: r.items[$0].finding.kind, preview: r.items[$0].finding.preview, on: on[$0]) })
        view.onToggle = { [weak self] indices, hide in self?.setRedacted(indices, hide) }
        r.reviewView = view
        if let bar = builtOptionsBar, !bar.isHidden, !bar.redact.isHidden, bar.redact.window != nil {
            r.review.show(content: view, relativeTo: bar.redact, edge: .below)
        } else {
            let b = scrollView.bounds
            r.review.show(content: view, relativeTo: scrollView, rect: CGRect(x: b.maxX - 16, y: b.maxY - 12, width: 1, height: 1), edge: .below)
        }
    }

    func closeRedactionReview() {
        redactionStore?.review.close()
    }

    /// Hides (re-adds) or shows (removes) the last redaction's items at `indices`: one undo step.
    func setRedacted(_ indices: [Int], _ hide: Bool) {
        guard let r = redactionStore else { return }
        finishTextEditing()
        let present = Dictionary(editorDocument.annotations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var ops: [EditOp] = []
        for i in indices where r.items.indices.contains(i) {
            let a = r.items[i].annotation
            if hide, present[a.id] == nil { ops.append(.add(a)) }
            if !hide, let now = present[a.id] { ops.append(.remove(now)) }
        }
        guard !ops.isEmpty else { refreshRedactionReview(); return }
        editorDocument.apply(group: ops)
        documentChanged()
    }

    /// The open review follows the document (a toggle, an undo, a redo).
    func refreshRedactionReview() {
        guard let r = redactionStore, r.review.isShown, let view = r.reviewView else { return }
        view.update(on: redactionItemsOn)
    }

    // MARK: Before an output

    /// Whether Copy or Save should look for sensitive info first: Settings says so and this image
    /// hasn't been scanned yet (what the user un-redacted after a scan stays as they left it).
    var redactsBeforeOutput: Bool {
        preferences.redaction.beforeOutput && redactionStore?.scannedBase !== baseImage
    }

    /// Runs `output` after redacting, when Settings asks for that; at once otherwise.
    func redactingFirst(_ output: @escaping @MainActor () -> Void) {
        guard redactsBeforeOutput else { output(); return }
        guard !isRedacting else { return }
        redactInteractively(kinds: preferences.redaction.kinds, then: output)
    }
}

#if SNAPLINE_SELFTEST
extension EditorWindowController {
    /// Self-test: Redact as the menu item runs it, with the toast and the review; its last message.
    public func redactForSelfTest(kinds: Set<SensitiveKind>) async -> String? {
        await redactInteractively(kinds: kinds)?.value
    }
}
#endif
