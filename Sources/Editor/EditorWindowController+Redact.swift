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

    /// The base and each placed image are read at native resolution. A missing asset
    /// invalidates the check, even if the base was already known to be clean.
    private func imagePlacements() -> [RedactionState.Placement]? {
        var placements: [RedactionState.Placement] = []
        var below: [UUID] = []
        for a in editorDocument.annotations {
            if a.shape.isConceal { below.append(a.id) }
            guard case .image(let id, let rect) = a.shape else { continue }
            guard let image = assets[id] else { return nil }
            let canvas = editorDocument.canvasRect
            let visible = rect.integral.intersection(canvas).intersection(editorDocument.clips[a.id] ?? canvas)
            placements.append(.init(id: a.id, image: image, rect: rect, visible: visible, concealsBelow: below))
        }
        return placements
    }

    /// Only publish a complete scan if the document still contains those same pixels and
    /// placements. An edit during OCR must never slip into the following output unchecked.
    func scanSensitive(kinds: Set<SensitiveKind>) async throws(ScriptError) -> [RedactionState.Hit] {
        finishTextEditing()
        let base = baseImage, r = redaction
        guard let placements = imagePlacements() else { throw .failed("An inserted image couldn't be read") }
        r.keepReadings(of: Set(placements.map { ObjectIdentifier($0.image) }).union([ObjectIdentifier(base)]), kinds: kinds)
        let read = await r.read(base, kinds: kinds)
        if Task.isCancelled || hasClosed { throw .cancelled }
        guard let read else { throw .failed("The image couldn't be read") }
        var found = read.map { RedactionState.Hit(finding: $0, source: nil) }
        for p in placements {
            let items = await r.read(p.image, kinds: kinds)
            if Task.isCancelled || hasClosed { throw .cancelled }
            guard let items else { throw .failed("An inserted image couldn't be read") }
            let transform = CGAffineTransform(translationX: p.rect.minX, y: p.rect.minY)
                .scaledBy(x: p.rect.width / CGFloat(p.image.width), y: p.rect.height / CGFloat(p.image.height))
            for var item in items {
                item.box = item.box.applying(transform).integral.intersection(p.visible)
                if !item.box.isEmpty { found.append(.init(finding: item, source: p.id)) }
            }
        }
        guard baseImage === base, imagePlacements() == placements else { throw .failed("The image changed while it was being read") }
        r.scannedBase = base
        r.scannedKinds = kinds
        r.scannedAssets = placements
        r.scan = found
        r.offered = []
        return found
    }

    /// A paste can extend the canvas past the crop. Its boxes already account for its clip.
    func inCrop(_ indices: some Sequence<Int>) -> [Int] {
        let crop = editorDocument.shownRect, scan = redaction.scan
        return indices.filter { scan[$0].source != nil || scan[$0].finding.box.intersects(crop) }
    }

    private func isHidden(_ hit: RedactionState.Hit) -> Bool {
        isHidden(hit.finding.box, above: hit.source)
    }

    /// A pasted image needs full coverage above its own layer. A clipped conceal, or one
    /// underneath the paste, doesn't hide it.
    func isHidden(_ box: CGRect, above source: UUID? = nil) -> Bool {
        let area = box.width * box.height
        guard area > 0 else { return true }
        func covered(_ r: CGRect) -> CGFloat { let i = r.intersection(box); return i.isNull ? 0 : i.width * i.height }
        for a in editorDocument.annotations.reversed() {
            if a.id == source { break }
            guard case .conceal(let r, let mode, let regions) = a.shape else { continue }
            if let clip = editorDocument.clips[a.id], !clip.contains(box) { continue }
            if source != nil {
                if !mode.isTextOnly, r.contains(box) { return true }
            } else if (mode.isTextOnly ? regions.reduce(0) { $0 + covered($1) } : covered(r)) >= area * 0.9 {
                return true
            }
        }
        return false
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
        return AnnotationGeometry.clampedToImage(a, imageRect: imageBounds.union(editorDocument.canvasRect))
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
        let scan = try await scanSensitive(kinds: kinds)
        let found = inCrop(scan.indices).map { (scan[$0].finding, isHidden(scan[$0])) }
        let mode = redactionMode(style)
        var out: [RedactionFinding] = []
        var items: [RedactionState.Item] = []
        for (finding, hidden) in found {
            let a = dryRun || hidden ? nil : redactionAnnotation(finding, mode: mode)
            if let a { items.append(.init(finding: finding, annotation: a)) }
            out.append(RedactionFinding(finding: finding, annotation: a, alreadyHidden: hidden))
        }
        if !dryRun {
            // Offered now: an output later leaves what the user un-redacts alone.
            redaction.offered = Set(inCrop(redaction.scan.indices))
            applyRedaction(items)
        }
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
            do throws(ScriptError) {
                let all = try await scanSensitive(kinds: kinds)
                guard output == nil || preferences.redaction.kinds == kinds else { throw .failed("The redaction settings changed") }
                let shown = inCrop(all.indices)
                r.offered = Set(shown)
                found = shown.map { (all[$0].finding, isHidden(all[$0])) }
            } catch {
                // An output waiting on this doesn't go ahead unchecked.
                return error == .cancelled ? nil : say("Couldn't check the image for sensitive info", .error)
            }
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

    /// With "Redact before Copy or Save" on, starts reading the image in the background as the
    /// editor opens, so the first Copy or Save finds the work done instead of waiting for it. Runs a
    /// turn after `show`, so a reading the capture already started (`shareSensitiveReading`) is used.
    @discardableResult
    func prefetchSensitiveReading() -> Task<Void, Never>? {
        let kinds = preferences.redaction.kinds
        guard preferences.redaction.beforeOutput, !kinds.isEmpty, redactsBeforeOutput, !hasClosed else { return nil }
        let r = redaction, base = baseImage
        guard !r.hasReading(of: base, kinds: kinds) else { return nil }
        return Task.immediate { _ = await r.read(base, kinds: kinds) }
    }

    /// Uses a reading of this editor's image that's already under way elsewhere (the capture's
    /// automatic copy or save, or its card), instead of reading the image a second time.
    @discardableResult
    public func shareSensitiveReading(of image: CGImage, kinds: Set<SensitiveKind>,
                                      _ read: @escaping @MainActor () async -> [SensitiveFinding]?) -> Task<Void, Never>? {
        guard image === baseImage, kinds == preferences.redaction.kinds, !kinds.isEmpty else { return nil }
        let r = redaction
        guard !r.hasReading(of: image, kinds: kinds) else { return nil }
        return Task.immediate { _ = await r.read(image, kinds: kinds, using: read) }
    }

    /// Whether Copy or Save has to read the image first: Settings says so and this image hasn't
    /// been scanned for these kinds yet (what the user un-redacted after a scan stays as they left it).
    var redactsBeforeOutput: Bool {
        guard preferences.redaction.beforeOutput else { return false }
        guard let r = redactionStore else { return true }
        return r.scannedBase !== baseImage || r.scannedKinds != preferences.redaction.kinds || imagePlacements() != r.scannedAssets
    }

    /// Runs `output` after redacting, when Settings asks for that; at once otherwise. An image
    /// already scanned isn't read again, but what a since-widened crop now shows is hidden first.
    func redactingFirst(_ output: @escaping @MainActor () -> Void) {
        guard preferences.redaction.beforeOutput else { output(); return }
        guard !isRedacting else { return }
        guard !redactsBeforeOutput else {
            redactInteractively(kinds: preferences.redaction.kinds, then: output)
            return
        }
        redactNewlyShown()
        output()
    }

    /// For a drag-out, when Settings says to redact first: nil once the image has been read (what a
    /// since-widened crop shows is hidden now, so the drag's own image is safe); otherwise the
    /// image as exported after the redaction the drag starts, or nil from the task if it failed.
    func dragOutContent() -> Task<CGImage?, Never>? {
        // No kinds chosen: nothing to look for, so the drag goes as it is (as Copy does).
        guard preferences.redaction.beforeOutput, !preferences.redaction.kinds.isEmpty else { return nil }
        guard redactsBeforeOutput || isRedacting else {
            redactNewlyShown()
            return nil
        }
        let running = redactionStore?.task ?? redactInteractively(kinds: preferences.redaction.kinds, then: {})
        let base = baseImage, kinds = preferences.redaction.kinds
        return Task { [weak self] in
            _ = await running?.value
            // Read for these kinds by now, unless it failed (or was cancelled): then nothing is dropped.
            guard let self, !hasClosed, baseImage === base, let r = redactionStore, r.scannedBase === base,
                  r.scannedKinds == kinds, preferences.redaction.kinds == kinds, imagePlacements() == r.scannedAssets else { return nil }
            redactNewlyShown()
            return exportImage()
        }
    }

    /// Hides the scanned findings the crop shows now that no earlier redaction offered (the crop
    /// was widened since): one undo step, with the toast's Undo. Returns how many were hidden.
    @discardableResult
    func redactNewlyShown() -> Int {
        guard let r = redactionStore else { return 0 }
        let fresh = inCrop(r.scan.indices).filter { !r.offered.contains($0) }
        guard !fresh.isEmpty else { return 0 }
        r.offered.formUnion(fresh)
        let mode = redactionMode()
        let items = fresh.map { r.scan[$0] }.filter { !isHidden($0) }.map(\.finding)
            .compactMap { f in redactionAnnotation(f, mode: mode).map { RedactionState.Item(finding: f, annotation: $0) } }
        guard !items.isEmpty else { return 0 }
        applyRedaction(items)
        Toast.show(Self.redactedText(items.count), kind: .success,
                   action: Toast.Action("Undo", spokenHint: "Command-Z also undoes it") { [weak self] in self?.undoRedaction() })
        return items.count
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
